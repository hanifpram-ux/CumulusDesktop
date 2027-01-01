import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../servers/server_config.dart';
import 'storage_client.dart';
import 'storage_models.dart';
import 'tree_storage_client.dart';
import 'trusted_hosts.dart';

/// SFTP over SSH. Everything shares one SSH connection: one channel for
/// browsing and one for transfers, so big transfers don't hold up the UI.
class SftpStorageClient extends TreeStorageClient {
  SftpStorageClient(this.config, {this.trustedHosts = const TrustedHosts()})
      : host = config.field('host').trim(),
        port = int.tryParse(config.field('port')) ?? 22;

  final ServerConfig config;
  final TrustedHosts trustedHosts;
  final String host;
  final int port;

  static const _connectTimeout = Duration(seconds: 20);
  static const _replyTimeout = Duration(seconds: 45);
  static const _idleTimeout = Duration(minutes: 2);

  /// Transfers share one connection, so more in parallel only adds overhead.
  final TransferSlots _transferSlots = TransferSlots(6);

  Future<_SftpSession>? _session;
  int _busy = 0;
  Timer? _idleTimer;

  @override
  String getProtocol() => 'sftp';

  @override
  String getDisplayName() => 'SFTP';

  @override
  String getPublicUrl(String key, {String? customDomain}) {
    final base = config.field('remotePath').replaceAll(RegExp(r'^/+|/+$'), '');
    return customDomainUrl(key, customDomain, 'sftp://$host:$port/${base.isEmpty ? '' : '$base/'}$key');
  }

  @override
  Future<void> close() async {
    _idleTimer?.cancel();
    final session = _session;
    _session = null;
    if (session != null) {
      try {
        (await session).client.close();
      } catch (_) {
        // It never connected.
      }
    }
  }

  // --- Connection ----------------------------------------------------------

  List<SSHKeyPair> _loadIdentities() {
    final path = config.field('privateKeyPath').trim();
    if (path.isEmpty) return const [];
    final String pem;
    try {
      pem = File(path).readAsStringSync();
    } on FileSystemException {
      throw StorageOperationException(400, 'Could not read the private key file', 'KEY', path);
    }
    if (pem.startsWith('PuTTY-User-Key-File')) {
      throw StorageOperationException(
        400,
        'PuTTY .ppk keys are not supported. In PuTTYgen, use Conversions > Export OpenSSH key and select that file',
      );
    }
    final passphrase = config.field('passphrase');
    try {
      return SSHKeyPair.fromPem(pem, passphrase.isEmpty ? null : passphrase);
    } on SSHKeyDecryptError {
      throw StorageOperationException(400, 'The private key passphrase is missing or wrong');
    } catch (_) {
      throw StorageOperationException(400, 'This private key file could not be read as an OpenSSH or PEM key');
    }
  }

  Future<_SftpSession> _connect() async {
    final username = config.field('username');
    final password = config.field('password');
    if (username.isEmpty) throw StorageOperationException(400, 'Username is required');
    final identities = _loadIdentities();
    final trusted = await trustedHosts.lookup(HostIdentityKind.sshHostKey, host, port);

    HostTrustException? untrusted;
    SSHClient? client;
    try {
      client = SSHClient(
        await SSHSocket.connect(host, port, timeout: _connectTimeout),
        username: username,
        ident: 'Cumulus',
        identities: identities,
        handshakeTimeout: _connectTimeout,
        authTimeout: _replyTimeout,
        // Runs before authentication, so nothing secret reaches a server the
        // user hasn't accepted.
        onVerifyHostKeyBlob: (type, _, hostKey) {
          final fingerprint = sha256Fingerprint(hostKey);
          if (fingerprint == trusted) return true;
          untrusted = HostTrustException(
            kind: HostIdentityKind.sshHostKey,
            host: host,
            port: port,
            fingerprint: fingerprint,
            changed: trusted != null,
          );
          return false;
        },
        onPasswordRequest: password.isEmpty ? null : () => password,
        // Some servers ask for the password this way. Anything else, such as
        // a one-time code, can't be answered with the saved password.
        onUserInfoRequest: password.isEmpty
            ? null
            : (request) => request.prompts.every((p) => p.promptText.toLowerCase().contains('password'))
                ? [for (final _ in request.prompts) password]
                : null,
      );
      client.done.ignore();
      await client.authenticated;
      final browse = await client.sftp().timeout(_replyTimeout);
      final transfer = await client.sftp().timeout(_replyTimeout);
      final remotePath = config.field('remotePath').trim();
      final base = await browse.absolute(remotePath.isEmpty ? '.' : remotePath).timeout(_replyTimeout);
      return _SftpSession(client, browse, transfer, base);
    } catch (e) {
      client?.close();
      if (untrusted != null) throw untrusted!;
      if (e is SSHAuthError) {
        throw StorageOperationException(401, 'Login failed. Check the username and password or private key');
      }
      throw _readable(e, 'CONNECT', '');
    }
  }

  Future<_SftpSession> _ensureSession() async {
    final current = _session;
    if (current != null) {
      final session = await current;
      if (!session.client.isClosed) return session;
      if (identical(_session, current)) _session = null;
    }
    final next = _session ??= _connect();
    try {
      return await next;
    } catch (_) {
      if (identical(_session, next)) _session = null;
      rethrow;
    }
  }

  Object _readable(Object e, String method, String key) {
    if (e is StorageException ||
        e is StorageNetworkException ||
        e is HostTrustException ||
        e is TransferCancelledException ||
        e is FileSystemException) {
      return e;
    }
    if (e is SftpStatusError) {
      return switch (e.code) {
        2 => StorageOperationException(404, 'Not found', method, key),
        3 => StorageOperationException(403, 'Permission denied', method, key),
        6 || 7 => StorageNetworkException('The server closed the connection'),
        _ => StorageOperationException(400, 'The server refused the request (${e.message})', method, key),
      };
    }
    if (e is TimeoutException) return StorageNetworkException('$host:$port did not respond in time');
    return StorageNetworkException(
      method == 'CONNECT' ? 'Could not connect to $host:$port' : 'The connection to $host was lost',
    );
  }

  Future<T> _use<T>(String method, String key, Future<T> Function(_SftpSession session) action) async {
    _idleTimer?.cancel();
    _busy++;
    try {
      return await action(await _ensureSession());
    } catch (e) {
      throw _readable(e, method, key);
    } finally {
      _busy--;
      // Also covers a client left behind after switching servers.
      if (_busy == 0) _idleTimer = Timer(_idleTimeout, close);
    }
  }

  Future<T> _request<T>(String method, String key, Future<T> Function(SftpClient sftp, String path) action) {
    return _use(method, key, (session) async {
      try {
        return await action(session.browse, session.resolve(key)).timeout(_replyTimeout);
      } on TimeoutException {
        session.client.close();
        rethrow;
      }
    });
  }

  // --- Primitives ----------------------------------------------------------

  static RemoteEntry _entry(String name, SftpFileAttrs attrs, {bool isLink = false}) {
    final modified = attrs.modifyTime;
    return RemoteEntry(
      name: name,
      isDirectory: attrs.isDirectory,
      isLink: isLink,
      size: attrs.isDirectory ? 0 : attrs.size ?? 0,
      modified: modified == null ? null : DateTime.fromMillisecondsSinceEpoch(modified * 1000, isUtc: true),
    );
  }

  @override
  Future<List<RemoteEntry>> readDir(String key, {bool exactLinks = false}) {
    return _request('LIST', key, (sftp, path) async {
      final entries = <RemoteEntry>[];
      for (final item in await sftp.listdir(path)) {
        if (item.filename == '.' || item.filename == '..') continue;
        if (!item.attr.isSymbolicLink) {
          entries.add(_entry(item.filename, item.attr));
          continue;
        }
        try {
          entries.add(_entry(item.filename, await sftp.stat('$path/${item.filename}'), isLink: true));
        } on SftpStatusError {
          // A link to nowhere: show it as a file so it can be deleted.
          entries.add(RemoteEntry(name: item.filename, isDirectory: false, isLink: true));
        }
      }
      return entries;
    });
  }

  @override
  Future<RemoteEntry?> lookup(String key) {
    return _request('STAT', key, (sftp, path) async {
      try {
        return _entry(key, await sftp.stat(path));
      } on SftpStatusError catch (e) {
        if (e.code == SftpStatusCode.noSuchFile) return null;
        rethrow;
      }
    });
  }

  @override
  Future<void> makeDir(String key) => _request('MKDIR', key, (sftp, path) => sftp.mkdir(path));

  @override
  Future<void> removeFile(String key) => _request('DELETE', key, (sftp, path) => sftp.remove(path));

  @override
  Future<void> removeDir(String key) => _request('RMDIR', key, (sftp, path) => sftp.rmdir(path));

  @override
  Future<void> move(String oldKey, String newKey) => _use('RENAME', oldKey, (session) {
        return session.browse.rename(session.resolve(oldKey), session.resolve(newKey)).timeout(_replyTimeout);
      });

  @visibleForTesting
  Future<void> createLinkForTest(String key, String targetKey) => _use('LINK', key, (session) {
        // OpenSSH takes these two arguments in the opposite order to the spec.
        return session.browse.link(session.resolve(targetKey), session.resolve(key));
      });

  // --- Transfers -----------------------------------------------------------

  Future<void> _transfer(
    String method,
    String key,
    CancelToken? cancelToken,
    SftpFileOpenMode mode,
    Future<void> Function(SftpFile file, CancelToken token, void Function() progress) body,
  ) {
    return _transferSlots.run(() => _use(method, key, (session) {
          return guardTransfer(cancelToken, (token, progress) async {
            final file = await orCancelled(session.transfer.open(session.resolve(key), mode: mode), token);
            try {
              await body(file, token, progress);
            } finally {
              await file.close().timeout(const Duration(seconds: 5)).catchError((Object _) {});
            }
          });
        }));
  }

  @override
  Future<void> downloadFile(
    String key,
    File destFile, {
    TransferProgressCallback? onProgress,
    int resumeFromByte = 0,
    CancelToken? cancelToken,
  }) {
    return _transfer('GET', key, cancelToken, SftpFileOpenMode.read, (file, token, progress) async {
      final size = (await orCancelled(file.stat(), token)).size;
      final offset = size != null && resumeFromByte > size ? 0 : resumeFromByte;
      final received = await writeStreamToFile(
        file.read(offset: offset),
        destFile,
        offset: offset,
        token: token,
        onLength: (length) {
          progress();
          onProgress?.call(length, size ?? 0);
        },
      );
      if (size != null && received < size) throw StorageNetworkException('The download ended early');
      onProgress?.call(received, received);
    });
  }

  @override
  Future<void> sendFile(String key, File source, TransferProgressCallback? onProgress, CancelToken? cancelToken) async {
    final size = await source.length();
    final mode = SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate;
    await _transfer('PUT', key, cancelToken, mode, (file, token, progress) async {
      final writer = file.write(
        readLocalFile(source),
        onProgress: (sent) {
          progress();
          onProgress?.call(sent, size);
        },
      );
      try {
        await orCancelled(writer.done, token);
      } catch (_) {
        unawaited(writer.abort());
        rethrow;
      }
    });
  }
}

class _SftpSession {
  _SftpSession(this.client, this.browse, this.transfer, String base) : _base = base.replaceAll(RegExp(r'/+$'), '');

  final SSHClient client;
  final SftpClient browse;
  final SftpClient transfer;
  final String _base;

  String resolve(String key) => key.isEmpty ? (_base.isEmpty ? '/' : _base) : '$_base/$key';
}
