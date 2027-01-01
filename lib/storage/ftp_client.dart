import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;

import '../servers/server_config.dart';
import 'ftp_connection.dart';
import 'storage_client.dart';
import 'storage_models.dart';
import 'tree_storage_client.dart';
import 'trusted_hosts.dart';

/// FTP and FTPS. An FTP connection can do only one thing at a time, so a few
/// are kept open: one for browsing and some for transfers.
class FtpStorageClient extends TreeStorageClient {
  FtpStorageClient(this.config, {this.trustedHosts = const TrustedHosts()})
      : host = config.field('host').trim(),
        security = FtpSecurity.fromId(config.field('ftpSecurity')) {
    port = int.tryParse(config.field('port')) ?? (security == FtpSecurity.implicit ? 990 : 21);
  }

  final ServerConfig config;
  final TrustedHosts trustedHosts;
  final String host;
  final FtpSecurity security;
  late final int port;

  static const _idleTimeout = Duration(minutes: 1);

  /// Hosting providers often allow only a handful of connections per address.
  final TransferSlots _browseSlots = TransferSlots(1);
  final TransferSlots _transferSlots = TransferSlots(3);

  final List<FtpConnection> _idle = [];
  Timer? _idleTimer;

  @override
  String getProtocol() => 'ftp';

  @override
  String getDisplayName() => security == FtpSecurity.plain ? 'FTP' : 'FTPS';

  @override
  String getPublicUrl(String key, {String? customDomain}) {
    final base = config.field('remotePath').replaceAll(RegExp(r'^/+|/+$'), '');
    final scheme = security == FtpSecurity.plain ? 'ftp' : 'ftps';
    return customDomainUrl(key, customDomain, '$scheme://$host:$port/${base.isEmpty ? '' : '$base/'}$key');
  }

  @override
  Future<void> close() async {
    _idleTimer?.cancel();
    final connections = [..._idle];
    _idle.clear();
    await Future.wait([for (final c in connections) c.quit()]);
  }

  // --- Connections ---------------------------------------------------------

  Future<FtpConnection> _take() async {
    _idleTimer?.cancel();
    while (_idle.isNotEmpty) {
      final connection = _idle.removeLast();
      if (connection.isClosed) continue;
      if (DateTime.now().difference(connection.lastUsed) < const Duration(seconds: 10)) return connection;
      try {
        await connection.send('NOOP');
        return connection;
      } catch (_) {
        connection.destroy();
      }
    }
    final username = config.field('username');
    try {
      return await FtpConnection.open(
        host: host,
        port: port,
        security: security,
        username: username.isEmpty ? 'anonymous' : username,
        password: username.isEmpty ? 'anonymous@' : config.field('password'),
        trustedHosts: trustedHosts,
      );
    } on FtpReplyException catch (e) {
      final busy = e.reply.text.toLowerCase().contains(RegExp('too many|maximum|limit'));
      if (e.reply.code == 530 && !busy) {
        throw StorageOperationException(401, 'Login failed. Check the username and password');
      }
      throw StorageNetworkException('$host refused the connection (${e.reply.text})');
    } on SocketException {
      throw StorageNetworkException('Could not connect to $host:$port');
    }
  }

  Object _readable(Object e, String method, String key) {
    if (e is FtpReplyException) {
      final text = e.reply.text;
      final lower = text.toLowerCase();
      final code = e.reply.code;
      // Dart can't resume a TLS session on the data connection.
      if (security != FtpSecurity.plain &&
          (code == 522 ||
              lower.contains('reuse') ||
              lower.contains('resum') ||
              (code == 425 && lower.contains('not permitted')))) {
        return StorageOperationException(
          400,
          'This server requires TLS session reuse for FTPS, which Cumulus does not support. Use SFTP if the server offers it',
        );
      }
      if (code == 421 || code == 425 || code == 426 || code == 450 || code == 451) return StorageNetworkException(text);
      return StorageOperationException(400, text.isEmpty ? 'The server refused the request' : text, method, key);
    }
    if (e is StorageException ||
        e is StorageNetworkException ||
        e is HostTrustException ||
        e is TransferCancelledException ||
        e is FileSystemException) {
      return e;
    }
    if (e is TlsException) return StorageNetworkException('Could not set up an encrypted connection to $host');
    if (e is TimeoutException) return StorageNetworkException('$host did not respond in time');
    return StorageNetworkException('The connection to $host was lost');
  }

  Future<T> _use<T>(
    TransferSlots slots,
    String method,
    String key,
    Future<T> Function(FtpConnection connection, String path) action,
  ) {
    return slots.run(() async {
      FtpConnection? connection;
      try {
        connection = await _take();
        final result = await action(connection, _resolve(connection, key));
        _giveBack(connection);
        return result;
      } catch (e) {
        if (e is FtpReplyException && connection != null) {
          _giveBack(connection);
        } else {
          connection?.destroy();
        }
        throw _readable(e, method, key);
      }
    });
  }

  void _giveBack(FtpConnection connection) {
    if (connection.isClosed) return;
    _idle.add(connection);
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleTimeout, close);
  }

  String _resolve(FtpConnection connection, String key) {
    final remotePath = config.field('remotePath').trim();
    final home = connection.homeDir.replaceAll(RegExp(r'/+$'), '');
    final base = remotePath.isEmpty
        ? home
        : (remotePath.startsWith('/') ? remotePath : '$home/$remotePath').replaceAll(RegExp(r'/+$'), '');
    return key.isEmpty ? (base.isEmpty ? '/' : base) : '$base/$key';
  }

  // --- Primitives ----------------------------------------------------------

  @override
  Future<List<RemoteEntry>> readDir(String key, {bool exactLinks = false}) =>
      _use(_browseSlots, 'LIST', key, (c, path) => c.list(path, exactLinks: exactLinks));

  @override
  Future<RemoteEntry?> lookup(String key) => _use(_browseSlots, 'STAT', key, (c, path) => c.stat(path));

  @override
  Future<void> makeDir(String key) => _use(_browseSlots, 'MKDIR', key, (c, path) => c.run('MKD $path'));

  @override
  Future<void> removeFile(String key) => _use(_browseSlots, 'DELETE', key, (c, path) => c.run('DELE $path'));

  @override
  Future<void> removeDir(String key) => _use(_browseSlots, 'RMDIR', key, (c, path) async {
        // Some servers refuse to remove the folder a connection is in.
        await c.send('CWD /');
        await c.run('RMD $path');
      });

  @override
  Future<void> move(String oldKey, String newKey) =>
      _use(_browseSlots, 'RENAME', oldKey, (c, path) => c.rename(path, _resolve(c, newKey)));

  // --- Transfers -----------------------------------------------------------

  @override
  Future<void> downloadFile(
    String key,
    File destFile, {
    TransferProgressCallback? onProgress,
    int resumeFromByte = 0,
    CancelToken? cancelToken,
  }) {
    return _use(_transferSlots, 'GET', key, (connection, path) {
      return guardTransfer(cancelToken, (token, progress) async {
        final sizeReply = await connection.send('SIZE $path');
        final size = sizeReply.code == 213 ? int.tryParse(sizeReply.text) : null;
        Future<int> receive(int offset) => connection.transfer(
              'RETR $path',
              (data) => writeStreamToFile(
                connection.incoming(data, expected: size == null ? null : size - offset),
                destFile,
                offset: offset,
                token: token,
                onLength: (length) {
                  progress();
                  onProgress?.call(length, size ?? 0);
                },
              ),
              restartAt: offset,
              token: token,
            );

        final offset = size != null && resumeFromByte > size ? 0 : resumeFromByte;
        int received;
        try {
          received = await receive(offset);
        } on FtpReplyException catch (e) {
          // The server can't resume, so start over.
          if (offset == 0 || e.reply.code < 500) rethrow;
          received = await receive(0);
        }
        if (size != null && received < size) throw StorageNetworkException('The download ended early');
        onProgress?.call(received, received);
      });
    });
  }

  @override
  Future<void> sendFile(String key, File source, TransferProgressCallback? onProgress, CancelToken? cancelToken) {
    return _use(_transferSlots, 'PUT', key, (connection, path) {
      return guardTransfer(cancelToken, (token, progress) async {
        final size = await source.length();
        var sent = 0;
        Future<(String, String)> fingerprint() async =>
            ((await connection.send('SIZE $path')).text, (await connection.send('MDTM $path')).text);
        final before = connection.encrypted ? await fingerprint() : null;
        try {
          await connection.transfer(
            'STOR $path',
            (data) async {
              await data.addStream(readLocalFile(source).map((chunk) {
                sent += chunk.length;
                progress();
                onProgress?.call(sent, size);
                return chunk;
              }));
              await data.flush();
              await data.close();
            },
            upload: true,
            token: token,
          );
        } on FtpReplyException catch (e) {
          // Dart ends a TLS stream without the "close notify" message, so
          // servers such as vsftpd report a broken stream (426) even though
          // they have the whole file. Accept it only if everything was sent,
          // the size matches, and the file is not just the old one.
          if (before == null || e.reply.code != 426 || sent != size) rethrow;
          final after = await fingerprint();
          if (int.tryParse(after.$1) != size || after == before) rethrow;
        }
        final stored = await connection.send('SIZE $path');
        final storedSize = stored.code == 213 ? int.tryParse(stored.text) : null;
        if (storedSize != null && storedSize != size) throw StorageNetworkException('The upload ended early');
      });
    });
  }
}
