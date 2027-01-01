import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../crypto/crypto_utils.dart';
import 'server_config.dart';

/// Port of server-manager.js's storage layer, adapted for a real desktop filesystem
/// instead of chrome.storage.local:
/// - The encrypted server-list blob is stored as a single JSON-in-base64 file under
///   %APPDATA%/Cumulus/servers.dat (equivalent to the "r2fm_servers" key holding one
///   encrypted blob for the whole list).
/// - The active server id is stored in a small plaintext prefs file (equivalent to
///   "r2fm_active_server", which was never encrypted either since it's just an opaque id).
/// - The master encryption passphrase is a random per-install secret held in the OS
///   credential store via flutter_secure_storage, replacing the JS's
///   "r2fm-" + chrome.runtime.id trick (which relied on a stable per-extension-install id
///   that has no desktop equivalent).
class ServerRepository {
  ServerRepository({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ??
            // On macOS, use the login keychain rather than the data-protection
            // keychain: the latter needs a keychain-access-groups entitlement,
            // which only works when signed with a paid Apple developer team.
            const FlutterSecureStorage(mOptions: MacOsOptions(useDataProtectionKeyChain: false));

  static const _masterKeyStorageKey = 'cumulus_master_key';
  static const _serversFileName = 'servers.dat';
  static const _activeServerFileName = 'active_server.txt';

  final FlutterSecureStorage _secureStorage;
  String? _masterKey;
  Directory? _appDir;

  Future<Directory> _getAppDir() async {
    if (_appDir != null) return _appDir!;
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'Cumulus'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _appDir = dir;
    return dir;
  }

  Future<String> _getMasterKey() async {
    if (_masterKey != null) return _masterKey!;
    var key = await _secureStorage.read(key: _masterKeyStorageKey);
    if (key == null || key.isEmpty) {
      key = _generateRandomKey();
      await _secureStorage.write(key: _masterKeyStorageKey, value: key);
    }
    _masterKey = key;
    return key;
  }

  String _generateRandomKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  Future<File> _serversFile() async {
    final dir = await _getAppDir();
    return File(p.join(dir.path, _serversFileName));
  }

  Future<File> _activeServerFile() async {
    final dir = await _getAppDir();
    return File(p.join(dir.path, _activeServerFileName));
  }

  Future<String?> _loadRaw() async {
    final file = await _serversFile();
    if (!await file.exists()) return null;
    final contents = await file.readAsString();
    return contents.isEmpty ? null : contents;
  }

  Future<void> _saveRaw(String data) async {
    final file = await _serversFile();
    await file.writeAsString(data);
  }

  /// Returns [] (rather than throwing) if the store is empty or fails to
  /// decrypt/parse, matching the original's "wrong password looks like no
  /// servers" behavior.
  Future<List<ServerConfig>> loadServers() async {
    final encrypted = await _loadRaw();
    if (encrypted == null) return [];
    try {
      final password = await _getMasterKey();
      final json = await CryptoUtils.decryptData(encrypted, password);
      final decoded = jsonDecode(json) as List<dynamic>;
      return decoded
          .map((e) => ServerConfig.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveServers(List<ServerConfig> servers) async {
    final json = jsonEncode(servers.map((s) => s.toJson()).toList());
    final password = await _getMasterKey();
    final encrypted = await CryptoUtils.encryptData(json, password);
    await _saveRaw(encrypted);
  }

  /// [loadServers], but fails if the key store can't be read. An edit that
  /// starts from a wrongly empty list would overwrite every saved server.
  Future<List<ServerConfig>> _loadForEdit() async {
    await _getMasterKey();
    return loadServers();
  }

  Future<ServerConfig> addServer(ServerConfig server) async {
    final servers = await _loadForEdit();
    servers.add(server);
    await saveServers(servers);
    return server;
  }

  Future<ServerConfig> updateServer(String id, ServerConfig updated) async {
    final servers = await _loadForEdit();
    final idx = servers.indexWhere((s) => s.id == id);
    if (idx == -1) throw StateError('Server not found');
    servers[idx] = updated;
    await saveServers(servers);
    return updated;
  }

  Future<void> deleteServer(String id) async {
    final servers = await _loadForEdit();
    servers.removeWhere((s) => s.id == id);
    await saveServers(servers);
    final active = await getActiveServerId();
    if (active == id) await setActiveServer(null);
  }

  Future<ServerConfig?> getServer(String id) async {
    final servers = await loadServers();
    for (final s in servers) {
      if (s.id == id) return s;
    }
    return null;
  }

  Future<String?> getActiveServerId() async {
    final file = await _activeServerFile();
    if (!await file.exists()) return null;
    final id = (await file.readAsString()).trim();
    return id.isEmpty ? null : id;
  }

  Future<void> setActiveServer(String? id) async {
    final file = await _activeServerFile();
    if (id == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.writeAsString(id);
  }

  Future<ServerConfig?> getActiveServer() async {
    final id = await getActiveServerId();
    if (id == null) return null;
    return getServer(id);
  }

  static String generateId() {
    final timestampPart = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final random = Random();
    final randomPart = List.generate(6, (_) => random.nextInt(36).toRadixString(36)).join();
    return '$timestampPart$randomPart';
  }
}
