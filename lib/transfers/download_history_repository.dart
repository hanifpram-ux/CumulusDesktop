import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'download_history.dart';

/// Persists the download history list as plain JSON under
/// %APPDATA%/Cumulus/download_history.json, mirroring how ServerRepository
/// keeps servers.dat in the same app-support directory. Unlike servers.dat
/// this isn't encrypted — remote keys and local paths aren't credentials.
class DownloadHistoryRepository {
  static const _fileName = 'download_history.json';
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

  Future<File> _historyFile() async {
    final dir = await _getAppDir();
    return File(p.join(dir.path, _fileName));
  }

  Future<List<DownloadHistoryEntry>> load() async {
    final file = await _historyFile();
    if (!await file.exists()) return [];
    try {
      final contents = await file.readAsString();
      if (contents.isEmpty) return [];
      final decoded = jsonDecode(contents) as List<dynamic>;
      return decoded.map((e) => DownloadHistoryEntry.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<DownloadHistoryEntry> entries) async {
    final file = await _historyFile();
    final json = jsonEncode(entries.map((e) => e.toJson()).toList());
    await file.writeAsString(json);
  }
}
