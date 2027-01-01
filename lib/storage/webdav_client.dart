import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:xml/xml.dart';

import '../servers/server_config.dart';
import 'storage_client.dart';
import 'storage_models.dart';
import 'transfer_reliability.dart';

/// Port of storage-client.js's WebDAVClient: PROPFIND/MKCOL/MOVE/COPY over
/// plain HTTP Basic auth, with the same 3-namespace-variant tolerant XML
/// parsing (unprefixed / d: / D:) the original used to handle differing
/// WebDAV server implementations.
class WebDavClient extends StorageClient {
  WebDavClient(ServerConfig config)
      : serverUrl = config.field('serverUrl').replaceAll(RegExp(r'/+$'), ''),
        username = config.field('username'),
        password = config.field('password'),
        basePath = config.field('basePath').isEmpty ? '/' : config.field('basePath');

  final String serverUrl;
  final String username;
  final String password;
  final String basePath;

  static final Dio _dio = buildApiDio();

  /// Separate pool for bulk transfers so browsing stays responsive mid-batch.
  static final Dio _transferDio = buildTransferDio();

  Map<String, String> _authHeaders() {
    if (username.isEmpty) return {};
    final token = base64Encode(utf8.encode('$username:$password'));
    return {'Authorization': 'Basic $token'};
  }

  String _resolvePath(String path) {
    final base = basePath.replaceAll(RegExp(r'/+$'), '');
    if (path.isEmpty) return '$base/';
    return '$base/$path';
  }

  String _fullUrl(String path) => '$serverUrl${_resolvePath(path)}';

  @override
  String getProtocol() => 'webdav';

  @override
  String getDisplayName() => 'WebDAV';

  @override
  Future<bool> testConnection() async {
    final resp = await _dio.requestUri<List<int>>(
      Uri.parse(_fullUrl('')),
      options: Options(
        method: 'PROPFIND',
        headers: {..._authHeaders(), 'Depth': '0'},
        responseType: ResponseType.bytes,
      ),
    );
    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
      throw StorageException(resp.statusCode ?? 0, '', 'PROPFIND', '');
    }
    return true;
  }

  @override
  bool get hasRealFolders => true;

  /// DELETE on a collection removes everything inside it.
  @override
  Future<int> deleteFolderTree(String prefix) async {
    await deleteObject(prefix);
    return 1;
  }

  @override
  Future<ListObjectsResult> listObjects({
    String prefix = '',
    String delimiter = '/',
    String? continuationToken,
  }) async {
    if (delimiter.isNotEmpty) return _listFolder(prefix);
    // An empty delimiter asks for every file below the prefix. Servers may
    // refuse "Depth: infinity", so walk the tree one folder at a time.
    final files = <StorageFile>[];
    final pending = [prefix];
    while (pending.isNotEmpty) {
      final result = await _listFolder(pending.removeLast());
      files.addAll(result.files);
      pending.addAll(result.folders);
    }
    return ListObjectsResult(folders: const [], files: files, isTruncated: false);
  }

  Future<ListObjectsResult> _listFolder(String prefix) async {
    const body = '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:allprop/></d:propfind>';
    final resp = await _dio.requestUri<List<int>>(
      Uri.parse(_fullUrl(prefix)),
      data: utf8.encode(body),
      options: Options(
        method: 'PROPFIND',
        headers: {..._authHeaders(), 'Depth': '1', 'Content-Type': 'application/xml'},
        responseType: ResponseType.bytes,
      ),
    );
    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
      throw StorageException(resp.statusCode ?? 0, '', 'PROPFIND', prefix);
    }
    final xmlText = utf8.decode(resp.data!);
    return _parsePropfind(xmlText, prefix);
  }

  Iterable<XmlElement> _findNsVariants(XmlNode node, String localName) sync* {
    yield* node.findElements(localName);
    yield* node.findElements('d:$localName');
    yield* node.findElements('D:$localName');
  }

  XmlElement? _firstNsVariant(XmlNode node, String localName) {
    for (final e in _findNsVariants(node, localName)) {
      return e;
    }
    return null;
  }

  bool _hasNsVariant(XmlNode node, String localName) {
    return _findNsVariants(node, localName).isNotEmpty;
  }

  ListObjectsResult _parsePropfind(String xmlText, String prefix) {
    final doc = XmlDocument.parse(xmlText);
    final selfPath = _resolvePath(prefix).replaceAll(RegExp(r'/+$'), '');

    final responses = [
      ...doc.findAllElements('response'),
      ...doc.findAllElements('d:response'),
      ...doc.findAllElements('D:response'),
    ];

    final folders = <String>[];
    final files = <StorageFile>[];

    for (final response in responses) {
      final hrefEl = _firstNsVariant(response, 'href');
      if (hrefEl == null) continue;
      var href = Uri.decodeFull(hrefEl.innerText).replaceAll(RegExp(r'/+$'), '');
      if (href == selfPath) continue;

      final name = href.split('/').isEmpty ? href : href.split('/').last;
      if (name.isEmpty) continue;

      final propstat = _firstNsVariant(response, 'propstat');
      final propNode = propstat != null ? (_firstNsVariant(propstat, 'prop') ?? propstat) : response;
      final resourceType = _firstNsVariant(propNode, 'resourcetype');
      final isCollection = resourceType != null && _hasNsVariant(resourceType, 'collection');

      if (isCollection) {
        folders.add('$prefix$name/');
      } else {
        final sizeEl = _firstNsVariant(propNode, 'getcontentlength');
        final modifiedEl = _firstNsVariant(propNode, 'getlastmodified');
        final etagEl = _firstNsVariant(propNode, 'getetag');
        files.add(StorageFile(
          key: '$prefix$name',
          size: int.tryParse(sizeEl?.innerText ?? '0') ?? 0,
          lastModified: modifiedEl?.innerText ?? '',
          etag: etagEl?.innerText ?? '',
        ));
      }
    }

    return ListObjectsResult(folders: folders, files: files, isTruncated: false, nextToken: null);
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
    await withUploadRetry(
      () => _put(key, localFile, size, onProgress, cancelToken),
      cancelToken,
      onRetry: () => onProgress?.call(0, size),
    );
  }

  Future<void> _put(String key, File localFile, int size, TransferProgressCallback? onProgress, CancelToken? cancelToken) {
    return uploadSlots.run(() {
      final watchdog = StallWatchdog(cancelToken);
      return watchdog.guard(
        (token) => _putOnce(key, localFile, size, (loaded, total) {
          watchdog.progress();
          onProgress?.call(loaded, total);
        }, token),
      );
    });
  }

  Future<void> _putOnce(String key, File localFile, int size, TransferProgressCallback? onProgress, CancelToken? cancelToken) async {
    try {
      final resp = await _transferDio.putUri<List<int>>(
        Uri.parse(_fullUrl(key)),
        data: localFile.openRead(),
        options: Options(
          headers: {
            ..._authHeaders(),
            Headers.contentLengthHeader: size,
          },
          responseType: ResponseType.bytes,
        ),
        onSendProgress: onProgress,
        cancelToken: cancelToken,
      );
      if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
        final bodyText = resp.data != null ? String.fromCharCodes(resp.data!) : '';
        throw StorageException(resp.statusCode ?? 0, bodyText, 'PUT', key);
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) throw TransferCancelledException();
      rethrow;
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
    try {
      final resp = await _transferDio.getUri<ResponseBody>(
        Uri.parse(_fullUrl(key)),
        options: Options(headers: {..._authHeaders(), ...extraHeaders}, responseType: ResponseType.stream),
        onReceiveProgress: (loaded, total) => onProgress?.call(resumeFromByte + loaded, total > 0 ? resumeFromByte + total : 0),
        cancelToken: cancelToken,
      );

      // Server ignored the Range header (200 instead of 206) — restart clean.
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
    final resp = await _dio.deleteUri<List<int>>(
      Uri.parse(_fullUrl(key)),
      options: Options(headers: _authHeaders(), responseType: ResponseType.bytes),
    );
    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
      throw StorageException(resp.statusCode ?? 0, '', 'DELETE', key);
    }
  }

  @override
  Future<void> createFolder(String prefix) async {
    final key = prefix.replaceAll(RegExp(r'/+$'), '');
    final resp = await _dio.requestUri<List<int>>(
      Uri.parse(_fullUrl(key)),
      options: Options(method: 'MKCOL', headers: _authHeaders(), responseType: ResponseType.bytes),
    );
    final status = resp.statusCode ?? 0;
    if (status == 405) return; // already exists, tolerated
    if (status < 200 || status >= 300) {
      throw StorageException(status, '', 'MKCOL', prefix);
    }
  }

  @override
  Future<void> copyObject(String sourceKey, String destKey) async {
    final resp = await _dio.requestUri<List<int>>(
      Uri.parse(_fullUrl(sourceKey)),
      options: Options(
        method: 'COPY',
        headers: {..._authHeaders(), 'Destination': _fullUrl(destKey), 'Overwrite': 'F'},
        responseType: ResponseType.bytes,
      ),
    );
    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
      throw StorageException(resp.statusCode ?? 0, '', 'COPY', sourceKey);
    }
  }

  @override
  Future<void> renameObject(String oldKey, String newKey) async {
    final resp = await _dio.requestUri<List<int>>(
      Uri.parse(_fullUrl(oldKey)),
      options: Options(
        method: 'MOVE',
        headers: {..._authHeaders(), 'Destination': _fullUrl(newKey), 'Overwrite': 'F'},
        responseType: ResponseType.bytes,
      ),
    );
    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
      throw StorageException(resp.statusCode ?? 0, '', 'MOVE', oldKey);
    }
  }

  @override
  Future<ObjectMetadata> headObject(String key) async {
    final resp = await _dio.headUri<List<int>>(
      Uri.parse(_fullUrl(key)),
      options: Options(headers: _authHeaders(), responseType: ResponseType.bytes),
    );
    if (resp.statusCode == null || resp.statusCode! < 200 || resp.statusCode! >= 300) {
      throw StorageException(resp.statusCode ?? 0, '', 'HEAD', key);
    }
    return ObjectMetadata(
      contentType: resp.headers.value('content-type') ?? 'application/octet-stream',
      contentLength: int.tryParse(resp.headers.value('content-length') ?? '0') ?? 0,
      lastModified: resp.headers.value('last-modified') ?? '',
      etag: resp.headers.value('etag') ?? '',
    );
  }

  @override
  String getPublicUrl(String key, {String? customDomain}) {
    if (customDomain != null && customDomain.isNotEmpty) {
      final domain = customDomain.replaceAll(RegExp(r'/+$'), '');
      return '$domain/$key';
    }
    return _fullUrl(key);
  }
}
