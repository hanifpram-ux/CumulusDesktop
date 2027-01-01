import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'download_history.dart';
import 'download_history_repository.dart';

final downloadHistoryRepositoryProvider = Provider<DownloadHistoryRepository>((ref) {
  return DownloadHistoryRepository();
});

/// Cross-session download record, keyed by entry id (serverId + remoteKey).
/// TransferQueue reports progress into this as downloads run so an
/// interrupted download (app closed, crash, connection drop) is still on
/// disk as "incomplete" the next time the app opens, with enough state
/// (localPath, downloadedBytes, remoteSize) to resume it with a Range
/// request instead of starting over.
class DownloadHistoryNotifier extends AsyncNotifier<List<DownloadHistoryEntry>> {
  Timer? _writeDebounce;

  @override
  Future<List<DownloadHistoryEntry>> build() {
    ref.onDispose(() => _writeDebounce?.cancel());
    return ref.read(downloadHistoryRepositoryProvider).load();
  }

  static String makeId(String serverId, String remoteKey) => '$serverId::$remoteKey';

  /// Updates in-memory state immediately (so any UI watching it stays live)
  /// but debounces the disk write — a progress callback can fire dozens of
  /// times a second for a fast download, and JSON-encoding+writing the whole
  /// history file on every tick would add needless I/O without making the
  /// on-disk record meaningfully more up to date. [flush] forces an
  /// immediate write (used for terminal states: completed/failed/paused).
  Future<void> upsert(DownloadHistoryEntry entry, {bool flush = false}) async {
    final repo = ref.read(downloadHistoryRepositoryProvider);
    final current = state.valueOrNull ?? await repo.load();
    final next = [...current];
    final idx = next.indexWhere((e) => e.id == entry.id);
    if (idx == -1) {
      next.add(entry);
    } else {
      next[idx] = entry;
    }
    state = AsyncData(next);

    if (flush) {
      _writeDebounce?.cancel();
      await repo.save(next);
    } else {
      _writeDebounce?.cancel();
      _writeDebounce = Timer(const Duration(milliseconds: 500), () {
        repo.save(state.valueOrNull ?? next);
      });
    }
  }

  Future<void> remove(String id) async {
    final repo = ref.read(downloadHistoryRepositoryProvider);
    final current = state.valueOrNull ?? await repo.load();
    final next = current.where((e) => e.id != id).toList();
    state = AsyncData(next);
    await repo.save(next);
  }

  Future<void> clearCompleted() async {
    final repo = ref.read(downloadHistoryRepositoryProvider);
    final current = state.valueOrNull ?? await repo.load();
    final next = current.where((e) => e.status != DownloadHistoryStatus.completed).toList();
    state = AsyncData(next);
    await repo.save(next);
  }

  Future<void> clearAll() async {
    state = const AsyncData([]);
    await ref.read(downloadHistoryRepositoryProvider).save([]);
  }

  /// Forces any pending debounced write to land immediately — called when
  /// the window is closing so an in-progress download's last-known
  /// downloadedBytes actually makes it to disk instead of being lost to the
  /// 500ms debounce window when the process exits.
  Future<void> flushNow() async {
    _writeDebounce?.cancel();
    final current = state.valueOrNull;
    if (current != null) {
      await ref.read(downloadHistoryRepositoryProvider).save(current);
    }
  }
}

final downloadHistoryProvider = AsyncNotifierProvider<DownloadHistoryNotifier, List<DownloadHistoryEntry>>(
  DownloadHistoryNotifier.new,
);
