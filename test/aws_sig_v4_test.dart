import 'dart:io';

import 'package:cumulus_desktop/storage/aws_sig_v4.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AwsSigV4', () {
    test('produces a well-formed Authorization header', () {
      final sig = AwsSigV4(
        accessKeyId: 'AKIAIOSFODNN7EXAMPLE',
        secretAccessKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
        region: 'us-east-1',
      );

      final result = sig.sign(
        method: 'GET',
        endpoint: 'https://s3.us-east-1.amazonaws.com',
        path: '/my-bucket',
        queryParams: {'list-type': '2', 'prefix': ''},
      );

      final auth = result.headers['Authorization']!;
      expect(auth, startsWith('AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/'));
      expect(auth, contains('/us-east-1/s3/aws4_request'));
      expect(auth, contains('SignedHeaders=host;x-amz-content-sha256;x-amz-date'));
      expect(result.headers['x-amz-content-sha256'], hasLength(64)); // sha256 hex of empty body
      expect(result.headers['x-amz-date'], matches(RegExp(r'^\d{8}T\d{6}Z$')));
    });

    test('is deterministic for a fixed clock-independent scope check', () {
      final sig = AwsSigV4(
        accessKeyId: 'AKIA_TEST',
        secretAccessKey: 'secret',
        region: 'auto',
        service: 's3',
      );

      final a = sig.sign(method: 'GET', endpoint: 'https://example.r2.cloudflarestorage.com', path: '/bucket');
      final b = sig.sign(method: 'GET', endpoint: 'https://example.r2.cloudflarestorage.com', path: '/bucket');

      // Signatures should match when computed within the same second (same amz-date).
      if (a.headers['x-amz-date'] == b.headers['x-amz-date']) {
        expect(a.headers['Authorization'], b.headers['Authorization']);
      }
    });

    test('encodeS3Key percent-encodes each segment but keeps slashes literal', () {
      expect(encodeS3Key('folder/my file.txt'), 'folder/my%20file.txt');
      expect(encodeS3Key('a/b/c'), 'a/b/c');
    });
  });

  group('AwsSigV4.sha256HexOfFile', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('cumulus_sigv4_test');
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('matches the in-memory hash for a whole file', () async {
      final file = File('${tempDir.path}/whole.bin')..writeAsBytesSync(List.generate(5000, (i) => i % 256));
      final expected = AwsSigV4.sha256Hex(file.readAsBytesSync());
      final actual = await AwsSigV4.sha256HexOfFile(file);
      expect(actual, expected);
    });

    test('matches the in-memory hash for a byte range (multipart part)', () async {
      final bytes = List.generate(10000, (i) => i % 256);
      final file = File('${tempDir.path}/ranged.bin')..writeAsBytesSync(bytes);
      const start = 1234;
      const end = 5678;
      final expected = AwsSigV4.sha256Hex(bytes.sublist(start, end));
      final actual = await AwsSigV4.sha256HexOfFile(file, start: start, end: end);
      expect(actual, expected);
    });
  });
}
