import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../servers/protocol_info.dart';
import '../servers/server_config.dart';
import 'storage_models.dart';
import 'transfer_reliability.dart';

export 'transfer_reliability.dart' show TransferSlots, TransferStalledException, isTransientTransferError, retryDelay;

/// Progress callback: (bytesTransferred, totalBytes). total may be 0 if unknown.
typedef TransferProgressCallback = void Function(int loaded, int total);

/// Thrown by a storage client when the request behind a transfer was
/// deliberately cancelled (pause or user cancel) rather than failing for a
/// real network/server reason. TransferQueue uses this to tell "paused, will
/// resume" apart from "cancelled, needs an explicit retry" — both start from
/// the same Dio CancelToken.cancel() call, so the caller distinguishes them
/// by checking the item's pauseRequested/cancelRequested flags after catch.
class TransferCancelledException implements Exception {
  @override
  String toString() => 'Transfer cancelled';
}

/// Attempts per transfer request (one S3 part, or one whole file) before
/// giving up — enough to ride out a ~30s network drop. With multipart, a
/// failure then only costs one part instead of the whole file.
const int maxTransferAttempts = 6;

/// Retries [attempt] with exponential backoff and jitter (see [retryDelay])
/// on transient failures: network errors, stalls, timeouts, 408/429 and 5xx.
/// Cancellation and other 4xx errors fail immediately. [attempt] must redo
/// the whole request (re-sign, reopen the file stream).
Future<T> withUploadRetry<T>(Future<T> Function() attempt, CancelToken? cancelToken, {void Function()? onRetry}) async {
  for (var n = 1;; n++) {
    try {
      return await attempt();
    } catch (e) {
      final cancelled = cancelToken?.isCancelled == true ||
          e is TransferCancelledException ||
          (e is DioException && CancelToken.isCancel(e));
      if (cancelled || n >= maxTransferAttempts || !isTransientTransferError(e)) rethrow;
      onRetry?.call();
      await Future<void>.delayed(retryDelay(n));
    }
  }
}

/// Port of storage-client.js's StorageClient base class.
///
/// Upload/download work directly against files on disk (streamed) rather
/// than in-memory byte arrays, so a multi-GB transfer never requires
/// buffering the whole file in RAM — this is what lets many large transfers
/// run concurrently without the app's memory ballooning.
abstract class StorageClient {
  /// Caps simultaneous upload requests (files or multipart parts) for this
  /// connection, like a browser's per-host connection limit. Set from the
  /// "Uploads" parallel setting.
  final TransferSlots uploadSlots = TransferSlots(20);

  /// Whether folders exist on the server in their own right (WebDAV, SFTP,
  /// FTP) instead of being prefixes of object keys (S3). Such servers rename a
  /// folder in one step with [renameObject] and delete it with
  /// [deleteFolderTree].
  bool get hasRealFolders => false;

  /// Deletes a folder with all its contents and returns how many items were
  /// removed. Only for clients with [hasRealFolders].
  Future<int> deleteFolderTree(String prefix) => throw UnsupportedError('deleteFolderTree');

  /// Closes open connections. The client reconnects if it is used again.
  Future<void> close() async {}

  Future<bool> testConnection();

  Future<ListObjectsResult> listObjects({
    String prefix = '',
    String delimiter = '/',
    String? continuationToken,
  });

  /// Uploads [localFile] to [key]. Implementations should stream the file
  /// from disk rather than reading it fully into memory, and should use
  /// multipart/chunked upload where the backend supports it once the file
  /// exceeds a reasonable single-request size.
  ///
  /// [cancelToken], if given, lets the caller abort the in-flight HTTP
  /// request (used for both pause and cancel — see [TransferCancelledException]).
  Future<void> uploadFile(
    String key,
    File localFile,
    String contentType, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  });

  /// Downloads [key] directly to [destFile], streaming the response body to
  /// disk as it arrives instead of buffering it fully in memory.
  ///
  /// [resumeFromByte], if given and greater than 0, issues an HTTP Range
  /// request starting at that offset and appends to [destFile] instead of
  /// overwriting it — used to resume a paused/interrupted download without
  /// re-fetching bytes already on disk.
  ///
  /// [cancelToken], if given, lets the caller abort the in-flight HTTP
  /// request (used for both pause and cancel — see [TransferCancelledException]).
  Future<void> downloadFile(
    String key,
    File destFile, {
    TransferProgressCallback? onProgress,
    int resumeFromByte = 0,
    CancelToken? cancelToken,
  });

  /// Convenience wrapper for callers that need the object in memory (e.g. a
  /// thumbnail or preview pane) rather than written to a chosen destination.
  /// Streams to a temp file and reads it back, so it shares the same
  /// low-memory transfer path as [downloadFile] rather than duplicating
  /// per-backend buffering logic.
  Future<Uint8List> downloadBytes(String key, {TransferProgressCallback? onProgress, CancelToken? cancelToken}) async {
    final tempFile = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}cumulus_preview_${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await downloadFile(key, tempFile, onProgress: onProgress, cancelToken: cancelToken);
      return await tempFile.readAsBytes();
    } finally {
      if (await tempFile.exists()) await tempFile.delete();
    }
  }

  Future<void> deleteObject(String key);

  Future<void> deleteObjects(List<String> keys) async {
    for (final key in keys) {
      await deleteObject(key);
    }
  }

  Future<void> createFolder(String prefix);

  Future<void> copyObject(String sourceKey, String destKey);

  Future<void> renameObject(String oldKey, String newKey) async {
    await copyObject(oldKey, newKey);
    await deleteObject(oldKey);
  }

  Future<ObjectMetadata> headObject(String key);

  String getPublicUrl(String key, {String? customDomain});

  String getDisplayName();

  String getProtocol();
}

/// Factory dispatcher, mirroring createStorageClient(config) in storage-client.js.
/// The concrete S3Client/WebDavClient implementations are added alongside this
/// file; importers should use this factory rather than instantiating directly.
typedef StorageClientFactory = StorageClient Function(ServerConfig config);

class UnsupportedProtocolException implements Exception {
  UnsupportedProtocolException(this.protocol);
  final StorageProtocol protocol;

  @override
  String toString() => 'Unsupported protocol: ${protocol.id}';
}
