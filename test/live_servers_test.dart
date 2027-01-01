// Runs against real SFTP and FTP servers, described by environment variables:
//   CUMULUS_TEST_SERVERS="sftp;host=127.0.0.1;port=2222;username=u;privateKeyPath=C:/key|ftp;host=...;ftpSecurity=plain"
// Each server needs an empty, writable login folder or remotePath. Skipped when the variable is not set.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cumulus_desktop/servers/protocol_info.dart';
import 'package:cumulus_desktop/servers/server_config.dart';
import 'package:cumulus_desktop/state/file_operations.dart';
import 'package:cumulus_desktop/storage/sftp_client.dart';
import 'package:cumulus_desktop/storage/storage_client.dart';
import 'package:cumulus_desktop/storage/storage_client_factory.dart';
import 'package:cumulus_desktop/storage/tree_storage_client.dart';
import 'package:cumulus_desktop/storage/trusted_hosts.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

ServerConfig _config(String spec, [Map<String, String> override = const {}]) {
  final parts = spec.split(';');
  return ServerConfig(
    id: 'x',
    name: 'x',
    protocol: StorageProtocol.fromId(parts.first),
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    fields: {
      for (final part in parts.skip(1)) part.substring(0, part.indexOf('=')): part.substring(part.indexOf('=') + 1),
      ...override,
    },
  );
}

void main() {
  final specs = (Platform.environment['CUMULUS_TEST_SERVERS'] ?? '').split('|').where((s) => s.isNotEmpty).toList();
  if (specs.isEmpty) {
    test('live servers', () {}, skip: 'CUMULUS_TEST_SERVERS is not set');
    return;
  }

  for (final spec in specs) {
    final label = spec.split(';').where((p) => !p.startsWith('pass') && !p.startsWith('privateKey')).join(' ');
    group(label, () {
      late TreeStorageClient client;
      late Directory temp;
      final big = Uint8List.fromList(List.generate(6 * 1024 * 1024 + 123, (_) => Random(1).nextInt(256) ^ 7));
      for (var i = 0; i < big.length; i++) {
        big[i] = (i * 31 + i ~/ 977) & 0xff;
      }

      Future<File> local(String name, List<int> bytes) => File('${temp.path}/$name').writeAsBytes(bytes);
      Future<Set<String>> tree(String prefix) async =>
          (await client.listObjects(prefix: prefix, delimiter: '')).files.map((f) => f.key).toSet();
      Future<String> read(String key) async => String.fromCharCodes(await client.downloadBytes(key));
      Future<void> put(String key, String text) async => client.uploadFile(key, await local('put', text.codeUnits), '');

      Future<TreeStorageClient> connect() async {
        final c = createStorageClient(_config(spec)) as TreeStorageClient;
        try {
          await c.testConnection();
        } on HostTrustException catch (e) {
          await const TrustedHosts().trust(e);
          await c.testConnection();
        }
        return c;
      }

      setUp(() async {
        SharedPreferences.setMockInitialValues({});
        temp = await Directory.systemTemp.createTemp('cumulus_live_');
        client = await connect();
      });

      tearDown(() async {
        final root = await client.listObjects();
        for (final f in root.folders) {
          await client.deleteFolderTree(f);
        }
        for (final f in root.files) {
          await client.deleteObject(f.key);
        }
        await client.close();
        await temp.delete(recursive: true);
      });

      test('asks before trusting an unknown or changed server', () async {
        SharedPreferences.setMockInitialValues({});
        final first = createStorageClient(_config(spec));
        HostTrustException? seen;
        try {
          await first.testConnection();
        } on HostTrustException catch (e) {
          seen = e;
        }
        if (spec.contains('ftpSecurity=plain')) {
          expect(seen, isNull);
        } else {
          expect(seen!.changed, isFalse);
          expect(seen.fingerprint, startsWith('SHA256:'));
          await const TrustedHosts().trust(HostTrustException(
            kind: seen.kind,
            host: seen.host,
            port: seen.port,
            fingerprint: 'SHA256:other',
            changed: false,
          ));
          await expectLater(
            createStorageClient(_config(spec)).testConnection(),
            throwsA(isA<HostTrustException>().having((e) => e.changed, 'changed', isTrue)),
          );
        }
        await first.close();
      });

      test('reports wrong credentials clearly', () async {
        final bad = createStorageClient(_config(spec, {'username': 'nobody-here', 'password': 'wrong'}));
        await expectLater(
          bad.testConnection(),
          throwsA(isA<StorageOperationException>().having((e) => e.statusCode, 'code', 401)),
        );
        await bad.close();
      });

      test('uploads, lists and downloads, creating folders as needed', () async {
        await put('photos/2026 trip/naïve ☀ [1].txt', 'hello');
        await client.uploadFile('photos/big.bin', await local('big', big), '');
        final listing = await client.listObjects(prefix: 'photos/');
        expect(listing.folders, ['photos/2026 trip/']);
        expect(listing.files.single.size, big.length);
        expect(DateTime.parse(listing.files.single.lastModified).difference(DateTime.now()).inMinutes.abs(), lessThan(3));
        expect(await tree('photos/'), {'photos/big.bin', 'photos/2026 trip/naïve ☀ [1].txt'});
        expect(await read('photos/2026 trip/naïve ☀ [1].txt'), 'hello');
        expect(sha1.convert(await client.downloadBytes('photos/big.bin')), sha1.convert(big));
        expect((await client.headObject('photos/big.bin')).contentLength, big.length);
        await expectLater(client.headObject('photos/none'), throwsA(isA<StorageOperationException>()));
        await put('photos/empty', '');
        expect(await client.downloadBytes('photos/empty'), isEmpty);
        await client.createFolder('nothing/');
        expect((await client.listObjects(prefix: 'nothing/')).files, isEmpty);
      });

      test('a cancelled download resumes to an identical file', () async {
        await client.uploadFile('big.bin', await local('big', big), '');
        final dest = File('${temp.path}/out/big.bin');
        final token = CancelToken();
        var reported = 0;
        await expectLater(
          client.downloadFile('big.bin', dest, cancelToken: token, onProgress: (loaded, _) {
            reported = loaded;
            if (loaded > 300000 && !token.isCancelled) token.cancel();
          }),
          throwsA(isA<TransferCancelledException>()),
        );
        expect(reported, lessThan(big.length));
        expect(await dest.length(), reported);
        await client.downloadFile('big.bin', dest, resumeFromByte: reported);
        expect(sha1.convert(await dest.readAsBytes()), sha1.convert(big));
      });

      test('a cancelled upload stops and can be repeated', () async {
        final source = await local('big', big);
        final token = CancelToken();
        await expectLater(
          client.uploadFile('up.bin', source, '', cancelToken: token, onProgress: (loaded, _) {
            if (loaded > 200000 && !token.isCancelled) token.cancel();
          }),
          throwsA(isA<TransferCancelledException>()),
        );
        await client.uploadFile('up.bin', source, '');
        expect(sha1.convert(await client.downloadBytes('up.bin')), sha1.convert(big));
      });

      test('uploading again replaces the file, also at the same size', () async {
        await put('same.txt', 'old!');
        await put('same.txt', 'new!');
        expect(await read('same.txt'), 'new!');
        await put('same.txt', 'x');
        expect(await read('same.txt'), 'x');
      });

      test('renames and moves without overwriting', () async {
        await put('a/one.txt', '1');
        await put('a/sub/two.txt', '2');
        await client.createFolder('a/empty/');
        await put('other.txt', 'other');
        await client.renameObject('a/one.txt', 'new/place/uno.txt');
        expect(await read('new/place/uno.txt'), '1');
        await expectLater(client.renameObject('other.txt', 'a/sub/two.txt'), throwsA(isA<StorageOperationException>()));
        expect(await read('a/sub/two.txt'), '2');
        await FileOperations(client).renameFolderRecursive('a/', 'b/');
        expect((await client.listObjects(prefix: 'b/')).folders, ['b/empty/', 'b/sub/']);
        expect((await client.listObjects()).folders, ['b/', 'new/']);
      });

      test('copies without overwriting', () async {
        await put('x.txt', 'x');
        await client.copyObject('x.txt', 'c/y.txt');
        expect(await read('c/y.txt'), 'x');
        await put('z.txt', 'z');
        await expectLater(client.copyObject('x.txt', 'z.txt'), throwsA(isA<StorageOperationException>()));
        expect(await read('z.txt'), 'z');
      });

      test('removing a folder after a move keeps files that stayed', () async {
        await put('d/sub/keep.txt', 'keep');
        await expectLater(client.deleteObject('d/'), throwsA(isA<StorageOperationException>()));
        expect(await read('d/sub/keep.txt'), 'keep');
        await client.deleteObject('d/sub/keep.txt');
        await client.deleteObject('d/');
        expect((await client.listObjects()).folders, isEmpty);
      });

      test('handles many parallel uploads into one new folder', () async {
        await Future.wait([
          for (var i = 0; i < 25; i++) client.uploadFile('many/n/$i.txt', await local('f$i', '$i'.codeUnits), ''),
        ]);
        expect(await tree('many/'), hasLength(25));
        expect(await read('many/n/17.txt'), '17');
        expect(await FileOperations(client).deleteFolderRecursive('many/'), 27);
      });

      test('reconnects after the connection was closed', () async {
        await put('r.txt', 'r');
        await client.close();
        expect(await read('r.txt'), 'r');
      });

      if (spec.startsWith('sftp')) {
        test('deleting a folder does not follow links', () async {
          await put('target/precious.txt', 'precious');
          await client.createFolder('box/');
          await (client as SftpStorageClient).createLinkForTest('box/link', 'target');
          expect((await client.listObjects(prefix: 'box/')).folders, ['box/link/']);
          expect(await tree('box/'), isEmpty);
          await client.deleteFolderTree('box/');
          expect(await read('target/precious.txt'), 'precious');
        });
      }
    });
  }
}
