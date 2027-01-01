import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

/// Port of the AWS Signature V4 signing logic duplicated across signRequest()
/// and uploadFile() in storage-client.js, unified into one implementation
/// since Dart's dio doesn't have the JS fetch-vs-XHR progress limitation that
/// forced the original code to duplicate the signing math.
///
/// Requests normally use "signed payload" mode (x-amz-content-sha256 = real
/// SHA-256 of the body). File uploads over HTTPS may pass [unsignedPayload]
/// as the precomputed hash instead — see S3Client._payloadHashForFile.
class AwsSigV4 {
  /// S3's sentinel for "body not covered by the signature".
  static const unsignedPayload = 'UNSIGNED-PAYLOAD';

  AwsSigV4({
    required this.accessKeyId,
    required this.secretAccessKey,
    required this.region,
    this.service = 's3',
  });

  final String accessKeyId;
  final String secretAccessKey;
  final String region;
  final String service;

  static ({String amzDate, String dateStamp}) amzDateNow() {
    final now = DateTime.now().toUtc();
    String pad(int n) => n.toString().padLeft(2, '0');
    final date = '${now.year}${pad(now.month)}${pad(now.day)}';
    final time = '${pad(now.hour)}${pad(now.minute)}${pad(now.second)}';
    return (amzDate: '${date}T${time}Z', dateStamp: date);
  }

  static String sha256Hex(List<int> data) {
    return crypto.sha256.convert(data).toString();
  }

  /// Hashes a file (or byte range within it) by streaming fixed-size chunks
  /// through an incremental digest sink, so hashing a multi-GB file never
  /// holds more than one chunk in memory at a time.
  static Future<String> sha256HexOfFile(File file, {int? start, int? end}) async {
    crypto.Digest? digest;
    final input = crypto.sha256.startChunkedConversion(_SingleDigestSink((d) => digest = d));
    await for (final chunk in file.openRead(start, end)) {
      input.add(chunk);
    }
    input.close();
    return digest.toString();
  }

  static List<int> hmacSha256(List<int> key, String message) {
    final hmac = crypto.Hmac(crypto.sha256, key);
    return hmac.convert(utf8.encode(message)).bytes;
  }

  static List<int> signingKey(String secretKey, String dateStamp, String region, String service) {
    var key = hmacSha256(utf8.encode('AWS4$secretKey'), dateStamp);
    key = hmacSha256(key, region);
    key = hmacSha256(key, service);
    key = hmacSha256(key, 'aws4_request');
    return key;
  }

  /// Signs a request and returns the final URL + headers (including Authorization).
  ///
  /// [path] must already be percent-encoded per-segment (see encodeS3Key).
  /// [body] is the raw request payload used to compute the payload hash; pass
  /// an empty list for bodyless requests (GET/HEAD/DELETE).
  ///
  /// [precomputedPayloadHash] lets callers pass a hash computed by streaming
  /// the file from disk (or the literal string 'UNSIGNED-PAYLOAD') instead of
  /// hashing an in-memory [body] — required for large uploads where buffering
  /// the whole file just to hash it would defeat the point of streaming.
  ({Uri url, Map<String, String> headers}) sign({
    required String method,
    required String endpoint,
    required String path,
    Map<String, String> queryParams = const {},
    Map<String, String> extraHeaders = const {},
    List<int> body = const [],
    String? precomputedPayloadHash,
  }) {
    final dates = amzDateNow();
    var url = Uri.parse('$endpoint$path');
    if (queryParams.isNotEmpty) {
      url = url.replace(queryParameters: {...url.queryParameters, ...queryParams});
    }

    final payloadHash = precomputedPayloadHash ?? sha256Hex(body);

    final signedHeaders = <String, String>{
      'host': url.host,
      'x-amz-content-sha256': payloadHash,
      'x-amz-date': dates.amzDate,
      ...extraHeaders,
    };

    final sortedKeys = signedHeaders.keys.toList()..sort();
    final canonicalHeaders =
        '${sortedKeys.map((k) => '${k.toLowerCase()}:${signedHeaders[k]!.trim()}').join('\n')}\n';
    final signedHeaderStr = sortedKeys.map((k) => k.toLowerCase()).join(';');

    final sortedQueryKeys = url.queryParameters.keys.toList()..sort();
    final canonicalQuery = sortedQueryKeys
        .map((k) => '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(url.queryParameters[k]!)}')
        .join('&');

    final canonicalRequest = [
      method,
      url.path.isEmpty ? '/' : url.path,
      canonicalQuery,
      canonicalHeaders,
      signedHeaderStr,
      payloadHash,
    ].join('\n');

    final scope = '${dates.dateStamp}/$region/$service/aws4_request';
    final stringToSign = [
      'AWS4-HMAC-SHA256',
      dates.amzDate,
      scope,
      sha256Hex(utf8.encode(canonicalRequest)),
    ].join('\n');

    final key = signingKey(secretAccessKey, dates.dateStamp, region, service);
    final signature = crypto.Hmac(crypto.sha256, key).convert(utf8.encode(stringToSign)).toString();

    final authorization =
        'AWS4-HMAC-SHA256 Credential=$accessKeyId/$scope, SignedHeaders=$signedHeaderStr, Signature=$signature';

    return (
      url: url,
      headers: {
        ...signedHeaders,
        'Authorization': authorization,
      },
    );
  }
}

/// Percent-encodes each path segment independently so '/' stays a literal
/// separator, matching storage-client.js's encodeS3Key.
String encodeS3Key(String key) {
  return key.split('/').map(Uri.encodeComponent).join('/');
}

class _SingleDigestSink implements Sink<crypto.Digest> {
  _SingleDigestSink(this._onDigest);
  final void Function(crypto.Digest) _onDigest;

  @override
  void add(crypto.Digest data) => _onDigest(data);

  @override
  void close() {}
}
