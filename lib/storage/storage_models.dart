/// Unified shape both S3 and WebDAV backends return from listObjects,
/// mirroring storage-client.js's {folders, files, isTruncated, nextToken}.
class ListObjectsResult {
  const ListObjectsResult({
    required this.folders,
    required this.files,
    required this.isTruncated,
    this.nextToken,
  });

  final List<String> folders;
  final List<StorageFile> files;
  final bool isTruncated;
  final String? nextToken;
}

class StorageFile {
  const StorageFile({
    required this.key,
    required this.size,
    required this.lastModified,
    this.etag = '',
  });

  final String key;
  final int size;
  final String lastModified;
  final String etag;
}

class ObjectMetadata {
  const ObjectMetadata({
    required this.contentType,
    required this.contentLength,
    required this.lastModified,
    required this.etag,
  });

  final String contentType;
  final int contentLength;
  final String lastModified;
  final String etag;
}

/// Thrown by storage clients on a non-2xx HTTP response. Mirrors the JS
/// StorageError(status, body, method, path).
class StorageException implements Exception {
  StorageException(this.statusCode, this.body, this.method, this.path);

  final int statusCode;
  final String body;
  final String method;
  final String path;

  @override
  String toString() => '$method $path failed: $statusCode';
}

/// Thrown for transport-level failures (never reached the server), mirroring
/// the JS code's plain Error("Network error during upload/download").
class StorageNetworkException implements Exception {
  StorageNetworkException(this.message);
  final String message;

  @override
  String toString() => message;
}
