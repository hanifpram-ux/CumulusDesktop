import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;

import 'storage_models.dart';
import 'tree_storage_client.dart';
import 'trusted_hosts.dart';

enum FtpSecurity {
  explicit,
  implicit,
  plain;

  static FtpSecurity fromId(String id) => values.firstWhere((v) => v.name == id, orElse: () => explicit);
}

class FtpReply {
  FtpReply(this.code, this.lines);
  final int code;
  final List<String> lines;

  /// The server's own words, without the code.
  String get text => lines.last.length > 4 ? lines.last.substring(4).trim() : '';
}

/// The server answered with an error; the connection itself is still fine.
class FtpReplyException implements Exception {
  FtpReplyException(this.reply);
  final FtpReply reply;

  @override
  String toString() => '${reply.code} ${reply.text}';
}

/// One logged-in FTP control connection. It handles one operation at a time
/// and must be destroyed after any error other than [FtpReplyException].
class FtpConnection {
  FtpConnection._(this.host, this.port, this.security, this._control);

  final String host;
  final int port;
  final FtpSecurity security;

  Socket _control;
  final _buffer = <int>[];
  final _lines = <String>[];
  Completer<void>? _lineWaiter;
  Object? _failure;
  Set<String> _features = {};
  String? _certificateFingerprint;

  /// Set once a name arrives that isn't valid UTF-8 (older servers).
  bool _latin1 = false;

  /// The folder the server put us in after login.
  String homeDir = '/';
  DateTime lastUsed = DateTime.now();

  static const _timeout = Duration(seconds: 30);

  bool get isClosed => _failure != null;
  bool get encrypted => security != FtpSecurity.plain;

  static Future<FtpConnection> open({
    required String host,
    required int port,
    required FtpSecurity security,
    required String username,
    required String password,
    required TrustedHosts trustedHosts,
  }) async {
    final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 20));
    final connection = FtpConnection._(host, port, security, socket);
    try {
      await connection._login(username, password, trustedHosts);
      return connection;
    } catch (_) {
      connection.destroy();
      rethrow;
    }
  }

  Future<void> _login(String username, String password, TrustedHosts trustedHosts) async {
    _control.setOption(SocketOption.tcpNoDelay, true);
    if (security == FtpSecurity.implicit) {
      await _secureControl(trustedHosts);
    } else {
      _listen();
    }
    var greeting = await _readReply();
    while (greeting.code < 200) {
      greeting = await _readReply();
    }
    _require(greeting, 200);

    if (security == FtpSecurity.explicit) {
      final reply = await send('AUTH TLS');
      if (reply.code != 234) {
        // Never continue unencrypted on our own.
        throw StorageOperationException(
          400,
          'This server does not support FTPS. If you accept an unencrypted connection, choose Plain FTP',
        );
      }
      if (_buffer.isNotEmpty || _lines.isNotEmpty) {
        // Unencrypted data slipped in ahead of the handshake.
        throw StorageNetworkException('The server sent unexpected data before encryption started');
      }
      await _secureControl(trustedHosts);
    }

    var reply = await send('USER $username');
    if (reply.code == 331) reply = await send('PASS $password');
    if (reply.code == 332) {
      throw StorageOperationException(401, 'This server requires an FTP account name, which is not supported');
    }
    _require(reply, 200);

    if (encrypted) {
      _require(await send('PBSZ 0'), 200);
      _require(await send('PROT P'), 200);
    }
    final features = await send('FEAT');
    if (features.code == 211) _features = {for (final line in features.lines) line.trim().toUpperCase()};
    if (_hasFeature('UTF8')) await send('OPTS UTF8 ON');
    _require(await send('TYPE I'), 200);

    final pwd = await send('PWD');
    final quoted = RegExp(r'"((?:[^"]|"")*)"').firstMatch(pwd.lines.last);
    if (pwd.code == 257 && quoted != null) homeDir = quoted.group(1)!.replaceAll('""', '"');
  }

  bool _hasFeature(String name) => _features.any((f) => f == name || f.startsWith('$name '));

  // --- TLS -----------------------------------------------------------------

  /// Encrypts [socket]. A certificate the system doesn't trust is let through
  /// the handshake only to read it; [verify] then decides before any use.
  Future<SecureSocket> _secure(Socket socket, void Function(bool valid, String fingerprint) verify) async {
    var valid = true;
    final secure = await SecureSocket.secure(
      socket,
      host: host,
      onBadCertificate: (_) {
        valid = false;
        return true;
      },
    ).timeout(_timeout);
    final certificate = secure.peerCertificate;
    try {
      if (certificate == null) throw StorageNetworkException('The server did not present a certificate');
      verify(valid, sha256Fingerprint(certificate.der));
    } catch (_) {
      secure.destroy();
      rethrow;
    }
    return secure;
  }

  Future<void> _secureControl(TrustedHosts trustedHosts) async {
    final trusted = await trustedHosts.lookup(HostIdentityKind.tlsCertificate, host, port);
    _control = await _secure(_control, (valid, fingerprint) {
      _certificateFingerprint = fingerprint;
      if (valid || fingerprint == trusted) return;
      throw HostTrustException(
        kind: HostIdentityKind.tlsCertificate,
        host: host,
        port: port,
        fingerprint: fingerprint,
        changed: trusted != null,
      );
    });
    _listen();
  }

  // --- Control channel -----------------------------------------------------

  void _listen() {
    _control.listen(
      (data) {
        _buffer.addAll(data);
        int end;
        while ((end = _buffer.indexOf(10)) != -1) {
          final line = _buffer.sublist(0, end);
          _buffer.removeRange(0, end + 1);
          if (line.isNotEmpty && line.last == 13) line.removeLast();
          _lines.add(decode(line));
        }
        if (_buffer.length > 64 * 1024) _fail(StorageNetworkException('The server sent an invalid reply'));
        _wake();
      },
      onError: (Object e) => _fail(e),
      onDone: () => _fail(StorageNetworkException('The server closed the connection')),
    );
  }

  void _wake() {
    final waiter = _lineWaiter;
    _lineWaiter = null;
    waiter?.complete();
  }

  void _fail(Object error) {
    _failure ??= error;
    _wake();
  }

  Future<String> _readLine() async {
    while (_lines.isEmpty) {
      if (_failure != null) throw _failure!;
      await (_lineWaiter = Completer<void>()).future;
    }
    return _lines.removeAt(0);
  }

  Future<FtpReply> _readReply([Duration timeout = _timeout]) async {
    Future<FtpReply> read() async {
      final lines = [await _readLine()];
      final code = lines.first.length >= 3 ? int.tryParse(lines.first.substring(0, 3)) : null;
      if (code == null) throw StorageNetworkException('The server sent an invalid reply');
      if (lines.first.length > 3 && lines.first[3] == '-') {
        while (!(lines.last.startsWith('$code ') || lines.last == '$code') || lines.length == 1) {
          lines.add(await _readLine());
        }
      }
      return FtpReply(code, lines);
    }

    try {
      return await read().timeout(timeout);
    } on TimeoutException {
      _fail(StorageNetworkException('$host did not respond in time'));
      throw _failure!;
    }
  }

  List<int> _encode(String text) =>
      _latin1 && text.codeUnits.every((c) => c < 256) ? latin1.encode(text) : utf8.encode(text);

  String decode(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      _latin1 = true;
      return latin1.decode(bytes);
    }
  }

  void _write(String command) {
    if (_failure != null) throw _failure!;
    // A line break inside a file name would smuggle in a second command.
    if (command.contains(RegExp(r'[\r\n\x00]'))) {
      throw StorageOperationException(400, 'This name contains characters FTP cannot send');
    }
    lastUsed = DateTime.now();
    _control.add([..._encode(command), 13, 10]);
  }

  Future<FtpReply> send(String command) {
    _write(command);
    return _readReply();
  }

  static FtpReply _require(FtpReply reply, int from) {
    if (reply.code < from || reply.code >= from + 100) throw FtpReplyException(reply);
    return reply;
  }

  /// Sends [command] and throws unless the server reports success.
  Future<FtpReply> run(String command) async => _require(await send(command), 200);

  Future<void> rename(String from, String to) async {
    _require(await send('RNFR $from'), 300);
    await run('RNTO $to');
  }

  void destroy() {
    _fail(StorageNetworkException('Connection closed'));
    _control.destroy();
  }

  Future<void> quit() async {
    try {
      await send('QUIT').timeout(const Duration(seconds: 2));
    } catch (_) {
      // Closing anyway.
    }
    destroy();
  }

  // --- Data channel --------------------------------------------------------

  Future<Socket> _openPassive() async {
    final address = _control.remoteAddress;
    var port = 0;
    if (address.type == InternetAddressType.IPv4) {
      final reply = await send('PASV');
      final match = RegExp(r'(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)').firstMatch(reply.text);
      if (reply.code == 227 && match != null) port = int.parse(match.group(5)!) * 256 + int.parse(match.group(6)!);
    }
    if (port == 0) {
      final reply = _require(await send('EPSV'), 200);
      final match = RegExp(r'\|(\d+)\|').firstMatch(reply.text);
      if (match == null) throw StorageNetworkException('The server sent an invalid passive mode reply');
      port = int.parse(match.group(1)!);
    }
    // Always the same machine: the address in a PASV reply is often a private
    // one behind NAT, and must not be able to point us somewhere else.
    try {
      return await Socket.connect(address, port, timeout: const Duration(seconds: 20));
    } on SocketException {
      throw StorageNetworkException('Could not open an FTP data connection to $host:$port. A firewall may block it');
    }
  }

  /// Runs [command] with a data connection and passes it to [body]. Returns
  /// after the server confirms the transfer.
  Future<T> transfer<T>(String command, Future<T> Function(Socket data) body, {
    int restartAt = 0,
    bool upload = false,
    CancelToken? token,
  }) async {
    Future<T> execute() async {
      final raw = await _openPassive();
      Socket data = raw;
      try {
        if (restartAt > 0) _require(await send('REST $restartAt'), 300);
        _write(command);
        if (encrypted) {
          // Servers differ in whether they reply before or after this
          // handshake, so do both at once.
          final securing = _secure(raw, (valid, fingerprint) {
            if (fingerprint != _certificateFingerprint) {
              throw StorageNetworkException('The FTP data connection presented a different certificate');
            }
          });
          securing.ignore();
          _require(await _readReply(), 100);
          try {
            data = await securing;
          } on StorageNetworkException {
            rethrow;
          } catch (_) {
            // The server's reply explains a refused handshake better.
            _require(await _readReply(const Duration(seconds: 5)), 200);
            rethrow;
          }
        } else {
          _require(await _readReply(), 100);
        }
        // Set when the server objects to how Dart ends a TLS stream: it closes
        // without the "close notify" message that strict servers insist on.
        final rejectedEnd = Completer<void>();
        if (upload) {
          // Servers send nothing here, but closing a socket with unread data
          // resets it, which could cut off the end of the file.
          data.listen(
            (_) {},
            onError: (Object e) {
              if (e is TlsException && !rejectedEnd.isCompleted) rejectedEnd.complete();
            },
          );
        }
        final T result;
        try {
          result = await body(data);
        } on SocketException {
          _require(await _readReply(const Duration(seconds: 5)), 200);
          rethrow;
        }
        // Some servers confirm a download only once we have closed our side.
        if (!upload) data.destroy();
        final confirmation = _readReply(const Duration(minutes: 2));
        if (upload && encrypted) {
          // Many servers complain but still accept the file, so give the
          // confirmation a moment before giving up.
          final refused = rejectedEnd.future.then((_) => Future<void>.delayed(const Duration(seconds: 10)));
          final confirmed = await Future.any([confirmation.then((_) => true), refused.then((_) => false)]);
          if (!confirmed) {
            confirmation.ignore();
            throw StorageOperationException(
              400,
              'This server did not confirm the encrypted upload. It requires a way of closing FTPS connections that '
              'Cumulus does not support. Use SFTP if the server offers it',
            );
          }
        }
        _require(await confirmation, 200);
        return result;
      } finally {
        data.destroy();
        raw.destroy();
      }
    }

    if (token == null) return execute();
    // Aborting an FTP transfer cleanly is unreliable, so drop the connection.
    unawaited(token.whenCancel.then((_) {
      if (_transferToken == token) destroy();
    }));
    _transferToken = token;
    try {
      return await orCancelled(execute(), token);
    } finally {
      _transferToken = null;
    }
  }

  CancelToken? _transferToken;

  /// The bytes the server sends over [data], until it is done.
  ///
  /// Dart doesn't report the message that ends a TLS stream, and servers such
  /// as vsftpd then wait for us to close first. So once [expected] bytes are
  /// in, or nothing more arrives for a moment, this closes our sending side.
  /// That doesn't stop a server that is still sending, and its final reply
  /// still decides whether the transfer succeeded.
  Stream<List<int>> incoming(Socket data, {int? expected}) async* {
    if (!encrypted) {
      yield* data;
      return;
    }
    var received = 0;
    var closed = false;
    Timer? idle;
    void closeOurSide() {
      if (closed) return;
      closed = true;
      data.close().ignore();
    }

    void restartTimer() {
      idle?.cancel();
      if (closed) return;
      if (expected != null) {
        if (received >= expected) closeOurSide();
        return;
      }
      idle = Timer(Duration(milliseconds: received == 0 ? 1000 : 300), closeOurSide);
    }

    restartTimer();
    try {
      await for (final chunk in data) {
        received += chunk.length;
        restartTimer();
        yield chunk;
      }
    } finally {
      idle?.cancel();
    }
  }

  // --- Listings ------------------------------------------------------------

  Future<List<RemoteEntry>> list(String path, {bool exactLinks = false}) async {
    await run('CWD $path');
    final useMlsd = _hasFeature('MLST') || _hasFeature('MLSD');
    // MLSD is precise, but many servers report a link to a folder as a plain
    // folder there. LIST shows links, which matters before deleting.
    if (useMlsd && !exactLinks) return _readMlsd();
    // "-a" includes hidden files, which would otherwise block a delete.
    final lines = await _readListing(exactLinks ? 'LIST -a' : 'LIST');
    final entries = <RemoteEntry>[];
    for (final line in lines) {
      final entry = parseListLine(line);
      if (entry != null) entries.add(entry);
    }
    final unreadable = lines.where((l) => !l.toLowerCase().startsWith('total ') && parseListLine(l) == null);
    if (unreadable.isNotEmpty) {
      if (useMlsd) return _readMlsd();
      throw StorageOperationException(400, 'This server uses a folder listing format Cumulus cannot read');
    }
    return [for (final e in entries) e.isLink ? await _resolveLink(path, e) : e];
  }

  Future<List<RemoteEntry>> _readMlsd() async =>
      [for (final line in await _readListing('MLSD')) ?parseMlsxLine(line)];

  Future<RemoteEntry> _resolveLink(String path, RemoteEntry link) async {
    final reply = await send('CWD ${path.endsWith('/') ? path : '$path/'}${link.name}');
    return RemoteEntry(
      name: link.name,
      isDirectory: reply.code >= 200 && reply.code < 300,
      isLink: true,
      size: link.size,
      modified: link.modified,
    );
  }

  Future<List<String>> _readListing(String command) {
    return transfer(command, (data) async {
      final bytes = <int>[];
      await for (final chunk in incoming(data).timeout(_timeout)) {
        bytes.addAll(chunk);
      }
      final lines = <String>[];
      var start = 0;
      for (var i = 0; i <= bytes.length; i++) {
        if (i < bytes.length && bytes[i] != 10) continue;
        var end = i;
        if (end > start && bytes[end - 1] == 13) end--;
        if (end > start) lines.add(decode(bytes.sublist(start, end)));
        start = i + 1;
      }
      return lines;
    });
  }

  /// The entry at [path], or null if the server says there is none.
  Future<RemoteEntry?> stat(String path) async {
    if (_hasFeature('MLST')) {
      final reply = await send('MLST $path');
      if (reply.code == 250 && reply.lines.length > 1) {
        final entry = parseMlsxLine(reply.lines[1].trimLeft(), keepAll: true);
        if (entry != null) return entry;
      } else if (reply.code == 550) {
        return null;
      }
    }
    if ((await send('CWD $path')).code == 250) return RemoteEntry(name: path, isDirectory: true);
    final size = await send('SIZE $path');
    if (size.code != 213) return null;
    final modified = await send('MDTM $path');
    return RemoteEntry(
      name: path,
      isDirectory: false,
      size: int.tryParse(size.text) ?? 0,
      modified: modified.code == 213 ? parseFtpTime(modified.text) : null,
    );
  }
}

/// "YYYYMMDDHHMMSS[.sss]" in UTC.
DateTime? parseFtpTime(String text) {
  final m = RegExp(r'^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)').firstMatch(text);
  if (m == null) return null;
  final n = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  return DateTime.utc(n[0], n[1], n[2], n[3], n[4], n[5]);
}

/// One line of an MLSD or MLST reply: "type=file;size=12;modify=...; name".
/// Entries for the folder itself are skipped unless [keepAll] is set.
RemoteEntry? parseMlsxLine(String line, {bool keepAll = false}) {
  final space = line.indexOf(' ');
  if (space == -1) return null;
  final facts = <String, String>{};
  for (final fact in line.substring(0, space).split(';')) {
    final eq = fact.indexOf('=');
    if (eq > 0) facts[fact.substring(0, eq).toLowerCase()] = fact.substring(eq + 1);
  }
  final type = facts['type']?.toLowerCase() ?? 'file';
  if (!keepAll && (type == 'cdir' || type == 'pdir')) return null;
  final isDirectory = type == 'dir' || type == 'cdir' || type == 'pdir';
  return RemoteEntry(
    name: line.substring(space + 1),
    isDirectory: isDirectory,
    isLink: type.contains('link'),
    size: isDirectory ? 0 : int.tryParse(facts['size'] ?? '') ?? 0,
    modified: parseFtpTime(facts['modify'] ?? ''),
  );
}

const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

final _unixLine = RegExp(
  r'^([-dlbcps])[-rwxsStTlL]{9}[+.@]?\s+\d+\s+(?:\S+\s+){1,2}(\d+)\s+([A-Za-z]{3})\s+(\d{1,2})\s+(\d{4}|\d{1,2}:\d\d)\s(.+)$',
);
final _dosLine = RegExp(r'^(\d\d)-(\d\d)-(\d{2,4})\s+(\d\d):(\d\d)\s*([AaPp][Mm])?\s+(<DIR>|\d+)\s+(.+)$');

/// One line of a Unix- or Windows-style LIST reply, or null if unreadable.
/// LIST gives no time zone; times are taken as UTC, as most servers send them.
RemoteEntry? parseListLine(String line, {DateTime? now}) {
  final unix = _unixLine.firstMatch(line);
  if (unix != null) {
    final month = _months.indexOf(unix.group(3)!.toLowerCase()) + 1;
    final day = int.parse(unix.group(4)!);
    final when = unix.group(5)!;
    DateTime? modified;
    if (month > 0) {
      if (when.contains(':')) {
        final today = (now ?? DateTime.now()).toUtc();
        final [hour, minute] = when.split(':').map(int.parse).toList();
        modified = DateTime.utc(today.year, month, day, hour, minute);
        // Without a year it means the last twelve months.
        if (modified.isAfter(today.add(const Duration(days: 1)))) {
          modified = DateTime.utc(today.year - 1, month, day, hour, minute);
        }
      } else {
        modified = DateTime.utc(int.parse(when), month, day);
      }
    }
    final isLink = unix.group(1) == 'l';
    final isDirectory = unix.group(1) == 'd';
    var name = unix.group(6)!;
    if (isLink && name.contains(' -> ')) name = name.substring(0, name.indexOf(' -> '));
    return RemoteEntry(
      name: name,
      isDirectory: isDirectory,
      isLink: isLink,
      size: isDirectory ? 0 : int.parse(unix.group(2)!),
      modified: modified,
    );
  }
  final dos = _dosLine.firstMatch(line);
  if (dos != null) {
    var year = int.parse(dos.group(3)!);
    if (year < 100) year += year < 70 ? 2000 : 1900;
    var hour = int.parse(dos.group(4)!);
    final half = dos.group(6)?.toLowerCase();
    if (half != null) hour = hour % 12 + (half == 'pm' ? 12 : 0);
    final isDirectory = dos.group(7) == '<DIR>';
    return RemoteEntry(
      name: dos.group(8)!,
      isDirectory: isDirectory,
      size: isDirectory ? 0 : int.parse(dos.group(7)!),
      modified: DateTime.utc(year, int.parse(dos.group(1)!), int.parse(dos.group(2)!), hour, int.parse(dos.group(5)!)),
    );
  }
  return null;
}
