import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:xml/xml.dart';

import '../servers/server_config.dart';
import 'aws_sig_v4.dart';
import 'storage_client.dart';
import 'storage_models.dart';
import 'transfer_reliability.dart';

/// Files at or above this size are uploaded via S3 multipart upload instead
/// of a single PUT, so large files are split into chunks that can be sent
/// with retries and (mainly) don't require hashing/holding the whole file
/// as one unit. 16 MiB matches common multipart-friendly chunk sizes.
const int _multipartThreshold = 16 * 1024 * 1024;
const int _multipartChunkSize = 16 * 1024 * 1024;

/// How many parts of one multipart upload are sent concurrently. Keeps a
/// single very large file from monopolizing every connection in the
/// surrounding TransferQueue's worker pool.
const int _multipartPartConcurrency = 4;


/// Port of storage-client.js's S3Client — works against any S3-compatible
/// backend (R2, S3, B2, GCS, Wasabi, DO Spaces, MinIO, generic S3-compatible).
///
/// Endpoint/region resolution per protocol matches the JS constructor exactly
/// (see the if/else chain there); this is reproduced in [_resolveEndpoint].
class S3Client extends StorageClient {
  S3Client(this.config)
      : accessKeyId = config.field('accessKeyId'),
        secretAccessKey = config.field('secretAccessKey'),
        bucket = config.field('bucket') {
    final resolved = _resolveEndpointAndRegion(config);
    endpoint = resolved.endpoint;
    region = resolved.region;
    _sig = AwsSigV4(
      accessKeyId: accessKeyId,
      secretAccessKey: secretAccessKey,
      region: region,
      service: 's3',
    );
  }

  final ServerConfig config;
  final String accessKeyId;
  final String secretAccessKey;
  final String bucket;
  late final String endpoint;
  late final String region;
  late final AwsSigV4 _sig;

  static final Dio _dio = buildApiDio()..options.responseType = ResponseType.bytes;

  /// Separate pool for bulk transfers so browsing stays responsive mid-batch.
  static final Dio _transferDio = buildTransferDio();

  static ({String endpoint, String region}) _resolveEndpointAndRegion(ServerConfig config) {
    final protocol = config.protocol.id;
    final configuredRegion = config.field('region');
    final configuredEndpoint = config.field('endpoint');

    switch (protocol) {
      case 'r2':
        return (endpoint: 'https://${config.field('accountId')}.r2.cloudflarestorage.com', region: 'auto');
      case 's3':
        final region = configuredRegion.isNotEmpty ? configuredRegion : 'us-east-1';
        return (
          endpoint: configuredEndpoint.isNotEmpty ? configuredEndpoint : 'https://s3.$region.amazonaws.com',
          region: region,
        );
      case 'b2':
        final region = configuredRegion.isNotEmpty ? configuredRegion : 'us-west-004';
        return (
          endpoint: configuredEndpoint.isNotEmpty ? configuredEndpoint : 'https://s3.$region.backblazeb2.com',
          region: region,
        );
      case 'gcs':
        return (
          endpoint: configuredEndpoint.isNotEmpty ? configuredEndpoint : 'https://storage.googleapis.com',
          region: configuredRegion.isNotEmpty ? configuredRegion : 'auto',
        );
      case 'wasabi':
        final region = configuredRegion.isNotEmpty ? configuredRegion : 'us-east-1';
        return (
          endpoint: configuredEndpoint.isNotEmpty ? configuredEndpoint : 'https://s3.$region.wasabisys.com',
          region: region,
        );
      case 'do-spaces':
        final region = configuredRegion.isNotEmpty ? configuredRegion : 'nyc3';
        return (
          endpoint: configuredEndpoint.isNotEmpty ? configuredEndpoint : 'https://$region.digitaloceanspaces.com',
          region: region,
        );
      case 'minio':
        return (endpoint: configuredEndpoint, region: configuredRegion.isNotEmpty ? configuredRegion : 'us-east-1');
      default:
        final region = configuredRegion.isNotEmpty ? configuredRegion : 'us-east-1';
        return (
          endpoint: configuredEndpoint.isNotEmpty ? configuredEndpoint : 'https://s3.$region.amazonaws.com',
          region: region,
        );
    }
  }

  static const Map<String, String> _displayNames = {
    'r2': 'Cloudflare R2',
    's3': 'Amazon S3',
    'b2': 'Backblaze B2',
    'gcs': 'Google Cloud Storage',
    'wasabi': 'Wasabi',
    'do-spaces': 'DigitalOcean Spaces',
    'minio': 'MinIO',
  };

  @override
  String getProtocol() => config.protocol.id;

  @override
  String getDisplayName() => _displayNames[config.protocol.id] ?? 'S3-Compatible';

  Future<Response<List<int>>> _request(
    String method,
    String path, {
    Map<String, String> queryParams = const {},
    Map<String, String> extraHeaders = const {},
    List<int> body = const [],
  }) async {
    final signed = _sig.sign(
      method: method,
      endpoint: endpoint,
      path: path,
      queryParams: queryParams,
      extraHeaders: extraHeaders,
      body: body,
    );

    final resp = await _dio.requestUri<List<int>>(
      signed.url,
      data: (method != 'GET' && method != 'HEAD' && body.isNotEmpty) ? Uint8List.fromList(body) : null,
      options: Options(method: method, headers: signed.headers, responseType: ResponseType.bytes),
    );

    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
      final bodyText = resp.data != null ? String.fromCharCodes(resp.data!) : '';
      throw StorageException(resp.statusCode ?? 0, bodyText, method, path);
    }
    return resp;
  }

  @override
  Future<bool> testConnection() async {
    await listObjects(prefix: '', delimiter: '/');
    return true;
  }

  @override
  Future<ListObjectsResult> listObjects({
    String prefix = '',
    String delimiter = '/',
    String? continuationToken,
  }) async {
    final params = <String, String>{'list-type': '2', 'prefix': prefix};
    if (delimiter.isNotEmpty) params['delimiter'] = delimiter;
    if (continuationToken != null && continuationToken.isNotEmpty) {
      params['continuation-token'] = continuationToken;
    }
    final resp = await _request('GET', '/$bucket', queryParams: params);
    final xmlText = String.fromCharCodes(resp.data!);
    return _parseListObjects(xmlText);
  }

  ListObjectsResult _parseListObjects(String xmlText) {
    final doc = XmlDocument.parse(xmlText);

    final folders = <String>[];
    for (final cp in doc.findAllElements('CommonPrefixes')) {
      final prefixEl = cp.findElements('Prefix').firstOrNull;
      folders.add(prefixEl?.innerText ?? '');
    }

    final files = <StorageFile>[];
    for (final c in doc.findAllElements('Contents')) {
      final key = c.findElements('Key').firstOrNull?.innerText ?? '';
      if (key.endsWith('/')) continue;
      files.add(StorageFile(
        key: key,
        size: int.tryParse(c.findElements('Size').firstOrNull?.innerText ?? '0') ?? 0,
        lastModified: c.findElements('LastModified').firstOrNull?.innerText ?? '',
        etag: c.findElements('ETag').firstOrNull?.innerText ?? '',
      ));
    }

    final isTruncated = doc.findAllElements('IsTruncated').firstOrNull?.innerText == 'true';
    final nextToken = doc.findAllElements('NextContinuationToken').firstOrNull?.innerText;

    return ListObjectsResult(folders: folders, files: files, isTruncated: isTruncated, nextToken: nextToken);
  }

  @override
  Future<void> uploadFile(
    String key,
    File localFile,
    String contentType, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    final size = await localFile.length();
    final resolvedContentType = contentType.isNotEmpty ? contentType : 'application/octet-stream';

    if (size < _multipartThreshold) {
      await withUploadRetry(
        () => _uploadSingle(key, localFile, size, resolvedContentType, onProgress, cancelToken),
        cancelToken,
        onRetry: () => onProgress?.call(0, size),
      );
    } else {
      await _uploadMultipart(key, localFile, size, resolvedContentType, onProgress, cancelToken);
    }
  }

  /// Over HTTPS, TLS already protects the body's integrity in transit, so
  /// uploads use UNSIGNED-PAYLOAD instead of SHA-256-hashing every byte first.
  /// That hashing used to read each file twice and burn CPU on the UI isolate,
  /// which made large batches (e.g. dozens of 200 MB videos) stutter. Plain
  /// HTTP endpoints (local MinIO etc.) keep a signed payload, hashed on a
  /// background isolate.
  Future<String> _payloadHashForFile(File file, {int? start, int? end}) {
    if (endpoint.startsWith('https://')) return Future.value(AwsSigV4.unsignedPayload);
    final path = file.path;
    return Isolate.run(() => AwsSigV4.sha256HexOfFile(File(path), start: start, end: end));
  }

  Future<void> _uploadSingle(
    String key,
    File localFile,
    int size,
    String contentType,
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  ) async {
    final payloadHash = await _payloadHashForFile(localFile);
    // Sign only once a slot is free, so the signature is fresh when bytes flow.
    await uploadSlots.run(() {
      final watchdog = StallWatchdog(cancelToken);
      return watchdog.guard((token) async {
        final signed = _sig.sign(
          method: 'PUT',
          endpoint: endpoint,
          path: '/$bucket/${encodeS3Key(key)}',
          extraHeaders: {'content-type': contentType},
          precomputedPayloadHash: payloadHash,
        );
        try {
          final resp = await _transferDio.putUri<List<int>>(
            signed.url,
            data: localFile.openRead(),
            options: Options(
              headers: {
                ...signed.headers,
                Headers.contentLengthHeader: size,
              },
              responseType: ResponseType.bytes,
            ),
            onSendProgress: (loaded, total) {
              watchdog.progress();
              onProgress?.call(loaded, total);
            },
            cancelToken: token,
          );

          if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
            final bodyText = resp.data != null ? String.fromCharCodes(resp.data!) : '';
            throw StorageException(resp.statusCode ?? 0, bodyText, 'PUT', key);
          }
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) throw TransferCancelledException();
          rethrow;
        }
      });
    });
  }

  Future<void> _uploadMultipart(
    String key,
    File localFile,
    int size,
    String contentType,
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  ) async {
    final encodedKey = encodeS3Key(key);
    final uploadId = await _createMultipartUpload(encodedKey, contentType);

    try {
      final chunkRanges = <({int start, int end})>[];
      for (var start = 0; start < size; start += _multipartChunkSize) {
        chunkRanges.add((start: start, end: (start + _multipartChunkSize).clamp(0, size)));
      }

      final partProgress = List<int>.filled(chunkRanges.length, 0);
      void reportProgress() {
        onProgress?.call(partProgress.fold<int>(0, (a, b) => a + b), size);
      }

      final partETags = List<String?>.filled(chunkRanges.length, null);
      var nextChunk = 0;

      Future<void> worker() async {
        while (true) {
          final chunkIdx = nextChunk;
          if (chunkIdx >= chunkRanges.length) return;
          nextChunk++;
          final range = chunkRanges[chunkIdx];
          final partNumber = chunkIdx + 1;
          final etag = await withUploadRetry(
            () => _uploadPart(
              encodedKey: encodedKey,
              uploadId: uploadId,
              partNumber: partNumber,
              localFile: localFile,
              start: range.start,
              end: range.end,
              cancelToken: cancelToken,
              onPartProgress: (loaded, _) {
                partProgress[chunkIdx] = loaded;
                reportProgress();
              },
            ),
            cancelToken,
            onRetry: () {
              partProgress[chunkIdx] = 0;
              reportProgress();
            },
          );
          partETags[chunkIdx] = etag;
        }
      }

      final workers = List.generate(_multipartPartConcurrency.clamp(1, chunkRanges.length), (_) => worker());
      await Future.wait(workers);

      await _completeMultipartUpload(encodedKey, uploadId, partETags.cast<String>());
    } catch (e) {
      await _abortMultipartUpload(encodedKey, uploadId);
      if (e is DioException && CancelToken.isCancel(e)) throw TransferCancelledException();
      rethrow;
    }
  }

  Future<String> _createMultipartUpload(String encodedKey, String contentType) async {
    final resp = await _request(
      'POST',
      '/$bucket/$encodedKey',
      queryParams: {'uploads': ''},
      extraHeaders: {'content-type': contentType},
    );
    final xmlText = String.fromCharCodes(resp.data!);
    final doc = XmlDocument.parse(xmlText);
    return doc.findAllElements('UploadId').first.innerText;
  }

  Future<String> _uploadPart({
    required String encodedKey,
    required String uploadId,
    required int partNumber,
    required File localFile,
    required int start,
    required int end,
    required TransferProgressCallback onPartProgress,
    CancelToken? cancelToken,
  }) async {
    final partSize = end - start;
    final payloadHash = await _payloadHashForFile(localFile, start: start, end: end);
    final resp = await uploadSlots.run(() {
      final watchdog = StallWatchdog(cancelToken);
      return watchdog.guard((token) {
        final signed = _sig.sign(
          method: 'PUT',
          endpoint: endpoint,
          path: '/$bucket/$encodedKey',
          queryParams: {'partNumber': '$partNumber', 'uploadId': uploadId},
          precomputedPayloadHash: payloadHash,
        );
        return _transferDio.putUri<List<int>>(
          signed.url,
          data: localFile.openRead(start, end),
          options: Options(
            headers: {
              ...signed.headers,
              Headers.contentLengthHeader: partSize,
            },
            responseType: ResponseType.bytes,
          ),
          onSendProgress: (loaded, total) {
            watchdog.progress();
            onPartProgress(loaded, total);
          },
          cancelToken: token,
        );
      });
    });

    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
      final bodyText = resp.data != null ? String.fromCharCodes(resp.data!) : '';
      throw StorageException(resp.statusCode ?? 0, bodyText, 'PUT', '$encodedKey (part $partNumber)');
    }

    final etag = resp.headers.value('etag');
    if (etag == null) {
      throw StorageException(resp.statusCode ?? 0, 'missing ETag on part response', 'PUT', '$encodedKey (part $partNumber)');
    }
    return etag;
  }

  Future<void> _completeMultipartUpload(String encodedKey, String uploadId, List<String> partETags) async {
    final partsXml = StringBuffer();
    for (var i = 0; i < partETags.length; i++) {
      partsXml.write('<Part><PartNumber>${i + 1}</PartNumber><ETag>${partETags[i]}</ETag></Part>');
    }
    final body = '<CompleteMultipartUpload>$partsXml</CompleteMultipartUpload>';
    await _request(
      'POST',
      '/$bucket/$encodedKey',
      queryParams: {'uploadId': uploadId},
      body: body.codeUnits,
    );
  }

  Future<void> _abortMultipartUpload(String encodedKey, String uploadId) async {
    try {
      await _request('DELETE', '/$bucket/$encodedKey', queryParams: {'uploadId': uploadId});
    } catch (_) {
      // Best-effort cleanup; surfacing the original upload error matters more.
    }
  }

  @override
  Future<void> downloadFile(
    String key,
    File destFile, {
    TransferProgressCallback? onProgress,
    int resumeFromByte = 0,
    CancelToken? cancelToken,
  }) async {
    final extraHeaders = resumeFromByte > 0 ? {'Range': 'bytes=$resumeFromByte-'} : const <String, String>{};
    final signed = _sig.sign(
      method: 'GET',
      endpoint: endpoint,
      path: '/$bucket/${encodeS3Key(key)}',
      extraHeaders: extraHeaders,
    );

    try {
      final resp = await _transferDio.getUri<ResponseBody>(
        signed.url,
        options: Options(headers: signed.headers, responseType: ResponseType.stream),
        onReceiveProgress: (loaded, total) => onProgress?.call(resumeFromByte + loaded, total > 0 ? resumeFromByte + total : 0),
        cancelToken: cancelToken,
      );

      // A resume request expects 206 Partial Content; a plain 200 means the
      // server ignored Range (rare, but some backends don't support it for
      // every object) — fall back to a full re-download from scratch.
      if (resumeFromByte > 0 && resp.statusCode == 200) {
        await downloadFile(key, destFile, onProgress: onProgress, cancelToken: cancelToken);
        return;
      }

      if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
        throw StorageException(resp.statusCode ?? 0, '', 'GET', key);
      }

      await writeResponseToFile(resp.data!, destFile, append: resumeFromByte > 0);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) throw TransferCancelledException();
      rethrow;
    }
  }

  @override
  Future<void> deleteObject(String key) async {
    await _request('DELETE', '/$bucket/${encodeS3Key(key)}');
  }

  @override
  Future<void> createFolder(String prefix) async {
    final key = prefix.endsWith('/') ? prefix : '$prefix/';
    await _request(
      'PUT',
      '/$bucket/${encodeS3Key(key)}',
      extraHeaders: {'content-type': 'application/x-directory'},
    );
  }

  @override
  Future<void> copyObject(String sourceKey, String destKey) async {
    final copySource = '/$bucket/$sourceKey';
    await _request(
      'PUT',
      '/$bucket/${encodeS3Key(destKey)}',
      extraHeaders: {'x-amz-copy-source': copySource},
    );
  }

  @override
  Future<ObjectMetadata> headObject(String key) async {
    final resp = await _request('HEAD', '/$bucket/${encodeS3Key(key)}');
    final headers = resp.headers;
    return ObjectMetadata(
      contentType: headers.value('content-type') ?? '',
      contentLength: int.tryParse(headers.value('content-length') ?? '0') ?? 0,
      lastModified: headers.value('last-modified') ?? '',
      etag: headers.value('etag') ?? '',
    );
  }

  @override
  String getPublicUrl(String key, {String? customDomain}) {
    if (customDomain != null && customDomain.isNotEmpty) {
      final domain = customDomain.replaceAll(RegExp(r'/+$'), '');
      return '$domain/$key';
    }
    return '$endpoint/$bucket/$key';
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
