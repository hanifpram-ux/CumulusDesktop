import 'dart:io';

import 'package:cumulus_desktop/servers/protocol_info.dart';
import 'package:cumulus_desktop/servers/server_config.dart';
import 'package:cumulus_desktop/state/clipboard_state.dart';
import 'package:cumulus_desktop/state/file_manager_state.dart';
import 'package:cumulus_desktop/storage/webdav_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Just enough of a WebDAV server, backed by a real folder.
Future<HttpServer> _serve(Directory root) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  String local(String path) => '${root.path}${Uri.decodeFull(path).replaceAll(RegExp(r'/+$'), '')}';
  server.listen((request) async {
    final path = local(request.uri.path);
    final response = request.response;
    final isDir = await FileSystemEntity.isDirectory(path);
    final exists = isDir || await File(path).exists();
    switch (request.method) {
      case 'PROPFIND' when isDir:
        final base = request.uri.path.replaceAll(RegExp(r'/+$'), '');
        response.statusCode = 207;
        response.write('<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">');
        for (final e in [null, ...Directory(path).listSync()]) {
          final type = e is File ? '' : '<d:collection/>';
          final name = e == null ? '/' : '/${Uri.encodeComponent(e.uri.pathSegments.lastWhere((s) => s.isNotEmpty))}';
          response.write('<d:response><d:href>$base$name</d:href><d:propstat><d:prop>'
              '<d:resourcetype>$type</d:resourcetype></d:prop></d:propstat></d:response>');
        }
        response.write('</d:multistatus>');
      case 'MOVE' when exists:
        final dest = local(Uri.parse(request.headers.value('destination')!).path);
        if (await FileSystemEntity.type(dest) != FileSystemEntityType.notFound) {
          response.statusCode = 412;
        } else {
          isDir ? await Directory(path).rename(dest) : await File(path).rename(dest);
          response.statusCode = 201;
        }
      case 'DELETE' when exists:
        isDir ? await Directory(path).delete(recursive: true) : await File(path).delete();
        response.statusCode = 204;
      default:
        response.statusCode = 404;
    }
    await response.close();
  });
  return server;
}

void main() {
  late Directory root;
  late HttpServer server;
  late WebDavClient client;

  setUp(() async {
    HttpOverrides.global = null;
    root = await Directory.systemTemp.createTemp('cumulus_dav_');
    server = await _serve(root);
    client = WebDavClient(ServerConfig(
      id: 'x',
      name: 'x',
      protocol: StorageProtocol.webdav,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      fields: {'serverUrl': 'http://127.0.0.1:${server.port}'},
    ));
    await File('${root.path}/src/deep/er/b.txt').create(recursive: true);
    await File('${root.path}/src/a.txt').create();
    await Directory('${root.path}/dest').create();
  });

  tearDown(() async {
    await server.close(force: true);
    await root.delete(recursive: true);
  });

  test('a listing without delimiter includes nested files', () async {
    final result = await client.listObjects(prefix: 'src/', delimiter: '');
    expect(result.files.map((f) => f.key).toSet(), {'src/a.txt', 'src/deep/er/b.txt'});
  });

  test('cutting and pasting a folder keeps its nested files', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final clipboard = container.read(clipboardProvider.notifier);
    clipboard.setFromSelection(
      mode: ClipboardMode.cut,
      selectedKeys: {'src/'},
      currentPrefix: '',
      knownFolderKeys: {'src/'},
    );
    final result = await clipboard.paste(
      client: client,
      currentFolder: FileManagerData.initial().copyWith(currentPrefix: 'dest/'),
      resolveConflict: (_, _) async => null,
      log: (_) {},
    );
    expect(result.failed, 0);
    expect(File('${root.path}/dest/src/deep/er/b.txt').existsSync(), isTrue);
    expect(File('${root.path}/dest/src/a.txt').existsSync(), isTrue);
    expect(Directory('${root.path}/src').existsSync(), isFalse);
  });
}
