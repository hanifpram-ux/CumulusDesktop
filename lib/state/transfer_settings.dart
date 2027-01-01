import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _uploadsPrefsKey = 'cumulus_concurrent_uploads';
const _downloadsPrefsKey = 'cumulus_concurrent_downloads';

class TransferSettings {
  const TransferSettings({this.concurrentUploads = 20, this.concurrentDownloads = 20});

  final int concurrentUploads;
  final int concurrentDownloads;

  TransferSettings copyWith({int? concurrentUploads, int? concurrentDownloads}) => TransferSettings(
        concurrentUploads: concurrentUploads ?? this.concurrentUploads,
        concurrentDownloads: concurrentDownloads ?? this.concurrentDownloads,
      );
}

/// Parallel upload/download counts, persisted so they survive restarts and
/// are shared by the toolbar, drag-and-drop and MCP-initiated transfers.
class TransferSettingsNotifier extends Notifier<TransferSettings> {
  @override
  TransferSettings build() {
    _load();
    return const TransferSettings();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = TransferSettings(
      concurrentUploads: prefs.getInt(_uploadsPrefsKey) ?? 20,
      concurrentDownloads: prefs.getInt(_downloadsPrefsKey) ?? 20,
    );
  }

  Future<void> setUploads(int value) async {
    state = state.copyWith(concurrentUploads: value.clamp(1, 50));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_uploadsPrefsKey, state.concurrentUploads);
  }

  Future<void> setDownloads(int value) async {
    state = state.copyWith(concurrentDownloads: value.clamp(1, 50));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_downloadsPrefsKey, state.concurrentDownloads);
  }
}

final transferSettingsProvider = NotifierProvider<TransferSettingsNotifier, TransferSettings>(
  TransferSettingsNotifier.new,
);
