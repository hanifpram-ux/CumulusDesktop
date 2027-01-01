import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// Persisted configuration for the built-in MCP server.
class McpSettings {
  const McpSettings({
    this.enabled = false,
    this.port = 8765,
    this.token = '',
    this.allowDelete = false,
  });

  /// Start the server automatically when Cumulus launches.
  final bool enabled;
  final int port;

  /// Bearer token MCP clients must send. Generated on first use.
  final String token;

  /// Whether the `delete` tool (and overwriting via copy/move/write) is
  /// allowed. Off by default so an AI client can't destroy data unless the
  /// user explicitly opts in.
  final bool allowDelete;

  String get endpoint => 'http://127.0.0.1:$port/mcp';

  McpSettings copyWith({bool? enabled, int? port, String? token, bool? allowDelete}) => McpSettings(
        enabled: enabled ?? this.enabled,
        port: port ?? this.port,
        token: token ?? this.token,
        allowDelete: allowDelete ?? this.allowDelete,
      );

  static const _enabledKey = 'cumulus_mcp_enabled';
  static const _portKey = 'cumulus_mcp_port';
  static const _tokenKey = 'cumulus_mcp_token';
  static const _allowDeleteKey = 'cumulus_mcp_allow_delete';

  static Future<McpSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    var token = prefs.getString(_tokenKey) ?? '';
    if (token.isEmpty) {
      token = generateToken();
      await prefs.setString(_tokenKey, token);
    }
    return McpSettings(
      enabled: prefs.getBool(_enabledKey) ?? false,
      port: prefs.getInt(_portKey) ?? 8765,
      token: token,
      allowDelete: prefs.getBool(_allowDeleteKey) ?? false,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, enabled);
    await prefs.setInt(_portKey, port);
    await prefs.setString(_tokenKey, token);
    await prefs.setBool(_allowDeleteKey, allowDelete);
  }

  static String generateToken() {
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final rng = Random.secure();
    return List.generate(40, (_) => chars[rng.nextInt(chars.length)]).join();
  }
}
