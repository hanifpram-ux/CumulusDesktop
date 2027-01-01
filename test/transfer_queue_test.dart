import 'dart:io';
import 'dart:typed_data';

import 'package:cumulus_desktop/storage/storage_client.dart';
import 'package:cumulus_desktop/storage/storage_models.dart';
import 'package:cumulus_desktop/transfers/transfer_models.dart';
import 'package:cumulus_desktop/transfers/transfer_queue.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake StorageClient whose downloadFile writes fixed-size chunks with a
/// delay between each, checking the cancel token between chunks — enough to
/// exercise TransferQueue's pause (cancel mid-stream, resume with Range) and
/// cancel (cancel mid-stream, retry from scratch) without real network I/O.
class _FakeStorageClient extends StorageClient {
  _FakeStorageClient(this.remoteBytes, {this.failNextDownloadAttempts = 0, this.failStatus = 500, this.dropAfterBytes});

  final Uint8List remoteBytes;
  int failNextDownloadAttempts;
  final int failStatus;

  /// If set, the first download attempt writes this many bytes and then
  /// fails like a dropped connection.
  int? dropAfterBytes;
  final resumeOffsets = <int>[];
  int downloadCallCount = 0;

  @override
  Future<void> downloadFile(
    String key,
    File destFile, {
    TransferProgressCallback? onProgress,
    int resumeFromByte = 0,
    CancelToken? cancelToken,
  }) async {
    downloadCallCount++;
    resumeOffsets.add(resumeFromByte);
    if (failNextDownloadAttempts > 0) {
      failNextDownloadAttempts--;
      throw StorageException(failStatus, 'boom', 'GET', key);
    }

    await destFile.parent.create(recursive: true);
    final sink = destFile.openWrite(mode: resumeFromByte > 0 ? FileMode.append : FileMode.write);
    const chunkSize = 10;
    try {
      for (var pos = resumeFromByte; pos < remoteBytes.length; pos += chunkSize) {
        if (cancelToken != null && cancelToken.isCancelled) {
          throw TransferCancelledException();
        }
        final end = (pos + chunkSize).clamp(0, remoteBytes.length);
        final drop = dropAfterBytes;
        if (drop != null && pos >= drop) {
          dropAfterBytes = null;
          throw StorageNetworkException('connection reset');
        }
        sink.add(remoteBytes.sublist(pos, end));
        onProgress?.call(end, remoteBytes.length);
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    } finally {
      await sink.close();
    }
  }

  @override
  Future<void> uploadFile(
    String key,
    File localFile,
    String contentType, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    final bytes = await localFile.readAsBytes();
    onProgress?.call(bytes.length, bytes.length);
  }

  @override
  Future<bool> testConnection() async => true;

  @override
  Future<ListObjectsResult> listObjects({String prefix = '', String delimiter = '/', String? continuationToken}) async {
    return const ListObjectsResult(folders: [], files: [], isTruncated: false);
  }

  @override
  Future<void> deleteObject(String key) async {}

  @override
  Future<void> createFolder(String prefix) async {}

  @override
  Future<void> copyObject(String sourceKey, String destKey) async {}

  @override
  Future<ObjectMetadata> headObject(String key) async {
    return const ObjectMetadata(contentType: '', contentLength: 0, lastModified: '', etag: '');
  }

  @override
  String getPublicUrl(String key, {String? customDomain}) => key;

  @override
  String getDisplayName() => 'Fake';

  @override
  String getProtocol() => 'fake';
}

void main() {
  group('TransferQueue download pause/resume/cancel', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('cumulus_transfer_queue_test');
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('pausing mid-download preserves bytes on disk and resume continues from there', () async {
      final remoteBytes = Uint8List.fromList(List.generate(100, (i) => i % 256));
      final client = _FakeStorageClient(remoteBytes);
      final destPath = '${tempDir.path}/out.bin';

      final item = TransferItem(id: 1, displayName: 'out.bin', remoteKey: 'out.bin', localPath: destPath);
      final queue = TransferQueue(
        direction: TransferDirection.download,
        client: client,
        items: [item],
        maxConcurrent: 1,
      );

      // Let a few chunks land, then pause.
      await Future<void>.delayed(const Duration(milliseconds: 12));
      queue.pause(item.id);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(queue.items.single.status, TransferStatus.paused);
      final partial = await File(destPath).readAsBytes();
      expect(partial.length, greaterThan(0));
      expect(partial.length, lessThan(remoteBytes.length));
      expect(partial, remoteBytes.sublist(0, partial.length));
      expect(queue.completed, isFalse);

      await queue.resume(item.id);

      expect(queue.items.single.status, TransferStatus.success);
      final finalBytes = await File(destPath).readAsBytes();
      expect(finalBytes, remoteBytes);
      expect(queue.completed, isTrue);
    });

    test('cancelling mid-download lands the item in Failed and retry restarts from scratch', () async {
      final remoteBytes = Uint8List.fromList(List.generate(50, (i) => i));
      final client = _FakeStorageClient(remoteBytes);
      final destPath = '${tempDir.path}/out2.bin';

      final item = TransferItem(id: 2, displayName: 'out2.bin', remoteKey: 'out2.bin', localPath: destPath);
      final queue = TransferQueue(
        direction: TransferDirection.download,
        client: client,
        items: [item],
        maxConcurrent: 1,
      );

      await Future<void>.delayed(const Duration(milliseconds: 12));
      queue.cancel(item.id);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(queue.items.single.status, TransferStatus.cancelled);
      expect(queue.itemsForTab(TransferTab.failed), hasLength(1));
      expect(queue.completed, isTrue);

      await queue.retry(item.id);

      expect(queue.items.single.status, TransferStatus.success);
      final finalBytes = await File(destPath).readAsBytes();
      expect(finalBytes, remoteBytes);
      expect(queue.itemsForTab(TransferTab.failed), isEmpty);
    });

    test('a permanent failure (not pause/cancel) lands in Failed and can be retried', () async {
      final remoteBytes = Uint8List.fromList(List.generate(30, (i) => i));
      final client = _FakeStorageClient(remoteBytes, failNextDownloadAttempts: 1, failStatus: 403);
      final destPath = '${tempDir.path}/out3.bin';

      final item = TransferItem(id: 3, displayName: 'out3.bin', remoteKey: 'out3.bin', localPath: destPath);
      final queue = TransferQueue(
        direction: TransferDirection.download,
        client: client,
        items: [item],
        maxConcurrent: 1,
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(queue.items.single.status, TransferStatus.failed);
      expect(queue.items.single.errorMessage, contains('403'));

      await queue.retry(item.id);
      expect(queue.items.single.status, TransferStatus.success);
    });
  });

  group('TransferQueue download auto-retry', () {
    late Directory tempDir;

    setUp(() => tempDir = Directory.systemTemp.createTempSync('cumulus_dl_retry_test'));
    tearDown(() => tempDir.deleteSync(recursive: true));

    test('a dropped connection resumes from the bytes already on disk', () async {
      final remoteBytes = Uint8List.fromList(List.generate(100, (i) => i));
      final client = _FakeStorageClient(remoteBytes, dropAfterBytes: 40);
      final destPath = '${tempDir.path}/drop.bin';
      final item = TransferItem(id: 7, displayName: 'drop.bin', remoteKey: 'drop.bin', localPath: destPath);
      final queue = TransferQueue(direction: TransferDirection.download, client: client, items: [item], maxConcurrent: 1);

      while (!queue.completed) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(queue.items.single.status, TransferStatus.success);
      expect(client.resumeOffsets, [0, 40], reason: 'second attempt must resume, not restart');
      expect(await File(destPath).readAsBytes(), remoteBytes);
    });
  });

  group('TransferQueue.enqueue', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('cumulus_enqueue_test');
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    TransferItem uploadItem(int id) {
      final file = File('${tempDir.path}/f$id.txt')..writeAsStringSync('file $id');
      return TransferItem(id: id, displayName: 'f$id.txt', remoteKey: 'f$id.txt', localPath: file.path);
    }

    test('items added to a running queue join it instead of replacing it', () async {
      final client = _FakeStorageClient(Uint8List(0));
      final queue = TransferQueue(
        direction: TransferDirection.upload,
        client: client,
        items: [uploadItem(1), uploadItem(2)],
        maxConcurrent: 2,
      );
      queue.enqueue([uploadItem(3)]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(queue.totalCount, 3);
      expect(queue.successCount, 3);
      expect(queue.completed, isTrue);
    });

    test('enqueueing into a finished queue restarts it and completes again', () async {
      final client = _FakeStorageClient(Uint8List(0));
      final queue = TransferQueue(
        direction: TransferDirection.upload,
        client: client,
        items: [uploadItem(1)],
        maxConcurrent: 4,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(queue.completed, isTrue);

      var completions = 0;
      var wasCompleted = queue.completed;
      queue.addListener(() {
        if (queue.completed && !wasCompleted) completions++;
        wasCompleted = queue.completed;
      });

      queue.enqueue([uploadItem(2), uploadItem(3)]);
      expect(queue.completed, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(queue.successCount, 3);
      expect(queue.completed, isTrue);
      expect(completions, 1);
    });
  });
  group('withUploadRetry', () {
    test('retries transient failures, then succeeds', () async {
      var attempts = 0;
      var retries = 0;
      final result = await withUploadRetry(
        () async {
          attempts++;
          if (attempts == 1) throw StorageException(503, 'busy', 'PUT', 'k');
          return 'ok';
        },
        null,
        onRetry: () => retries++,
      );
      expect(result, 'ok');
      expect(attempts, 2);
      expect(retries, 1);
    });

    test('does not retry client errors or cancellation', () async {
      var attempts = 0;
      await expectLater(
        withUploadRetry(() async {
          attempts++;
          throw StorageException(403, 'denied', 'PUT', 'k');
        }, null),
        throwsA(isA<StorageException>()),
      );
      expect(attempts, 1);

      attempts = 0;
      await expectLater(
        withUploadRetry(() async {
          attempts++;
          throw TransferCancelledException();
        }, null),
        throwsA(isA<TransferCancelledException>()),
      );
      expect(attempts, 1);
    });
  });
}
