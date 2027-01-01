import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What identifies a server: its SSH host key, or its TLS certificate when
/// that certificate isn't vouched for by a public authority.
enum HostIdentityKind {
  sshHostKey('ssh', 'SSH host key'),
  tlsCertificate('tls', 'TLS certificate');

  const HostIdentityKind(this.id, this.label);
  final String id;
  final String label;
}

/// Thrown before any credentials are sent when a server's identity is unknown
/// or differs from the one the user trusted earlier. Only the connection test
/// in the server form can record trust, after showing the fingerprint.
class HostTrustException implements Exception {
  HostTrustException({
    required this.kind,
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.changed,
  });

  final HostIdentityKind kind;
  final String host;
  final int port;
  final String fingerprint;

  /// True if a different identity was trusted for this server before.
  final bool changed;

  @override
  String toString() => changed
      ? 'The ${kind.label} of $host:$port has changed, so Cumulus did not log in. This can mean the server was '
          'reinstalled, or that someone is intercepting the connection. To review it, disconnect, choose Edit on this '
          'server and run Test Connection.'
      : 'The ${kind.label} of $host:$port has not been verified yet. To review it, disconnect, choose Edit on this '
          'server and run Test Connection.';
}

/// SHA-256 in the format OpenSSH prints, so it can be compared with
/// `ssh-keygen -lf` output or a hosting provider's documentation.
String sha256Fingerprint(List<int> bytes) =>
    'SHA256:${base64Encode(sha256.convert(bytes).bytes).replaceAll('=', '')}';

/// Identities the user has accepted, like OpenSSH's known_hosts.
class TrustedHosts {
  const TrustedHosts();

  static const _prefsKey = 'cumulus_trusted_hosts';

  static String _id(HostIdentityKind kind, String host, int port) => '${kind.id}:${host.toLowerCase()}:$port';

  Future<Map<String, dynamic>> _load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
    return raw == null ? {} : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<String?> lookup(HostIdentityKind kind, String host, int port) async =>
      (await _load())[_id(kind, host, port)] as String?;

  Future<void> trust(HostTrustException identity) async {
    final all = await _load();
    all[_id(identity.kind, identity.host, identity.port)] = identity.fingerprint;
    await (await SharedPreferences.getInstance()).setString(_prefsKey, jsonEncode(all));
  }
}
