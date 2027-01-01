import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../servers/server_providers.dart';
import '../storage/storage_client.dart';
import '../transfers/download_history.dart';
import '../transfers/download_history_providers.dart';
import '../transfers/transfer_models.dart';
import '../transfers/transfer_providers.dart';
import '../transfers/transfer_queue.dart';
import '../widgets/app_toast.dart';
import 'activity_log_state.dart';
import 'file_manager_state.dart';
import 'file_operations.dart';
import 'transfer_settings.dart';

/// A local file queued for upload, with the path it should get relative to
/// the destination prefix (e.g. "photos/2024/a.jpg" for a dropped folder).
class UploadSource {
  const UploadSource({required this.localPath, required this.relativePath, required this.size});
  final String localPath;
  final String relativePath;
  final int size;
}

class UploadBatch {
  const UploadBatch({required this.fileCount, required this.totalBytes, required this.targetPrefix});
  final int fileCount;
  final int totalBytes;
  final String targetPrefix;
}

class CopyMoveResult {
  const CopyMoveResult({required this.succeeded, required this.failed, required this.skipped});
  final int succeeded;
  final int failed;
  final int skipped;
}

/// UI-free file operations shared by the file browser (toolbar, shortcuts,
/// drag-and-drop, context menu) and the MCP server, so an AI client driving
/// Cumulus goes through exactly the same transfer queues, logging and
/// download-history bookkeeping as a human clicking buttons.
///
/// Methods throw on failure; callers decide how to surface errors (toast,
/// MCP error result, ...).
class FileActions {
  FileActions(this._ref);

  final Ref _ref;
  static int _nextTransferId = 0;

  FileManagerNotifier get _fileManager => _ref.read(fileManagerProvider.notifier);
  StorageClient get client => _fileManager.client;
  String get currentPrefix => _ref.read(fileManagerProvider).currentPrefix;
  String get _activeServerId => _ref.read(activeServerProvider).valueOrNull?.id ?? 'unknown';
  TransferSettings get _settings => _ref.read(transferSettingsProvider);

  void log(String message, [LogLevel level = LogLevel.info]) {
    _ref.read(activityLogProvider.notifier).log(message, level);
  }

  // ---------------------------------------------------------------------------
  // Key helpers
  // ---------------------------------------------------------------------------

  static String nameOf(String key) {
    final trimmed = key.endsWith('/') ? key.substring(0, key.length - 1) : key;
    final parts = trimmed.split('/');
    return parts.isEmpty ? trimmed : parts.last;
  }

  static String parentOf(String key) {
    final trimmed = key.endsWith('/') ? key.substring(0, key.length - 1) : key;
    final lastSlash = trimmed.lastIndexOf('/');
    return lastSlash == -1 ? '' : trimmed.substring(0, lastSlash + 1);
  }

  /// Normalizes a user/AI-supplied folder path ("/a/b", "a\\b", "a/b/") to a
  /// storage prefix ("a/b/"), with "" meaning the root.
  static String normalizeFolderPrefix(String path) {
    var s = path.replaceAll('\\', '/').trim();
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    if (s.isEmpty || s == '.') return '';
    return s.endsWith('/') ? s : '$s/';
  }

  /// Normalizes an object path without forcing a trailing slash.
  static String normalizeKey(String path) {
    var s = path.replaceAll('\\', '/').trim();
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    return s;
  }

  static String sanitizeName(String name) => name.trim().replaceAll(RegExp(r'[<>:"|?*/\\]'), '');

  // ---------------------------------------------------------------------------
  // Upload
  // ---------------------------------------------------------------------------

  /// Expands local paths — any mix of files and folders, as they come from a
  /// drag-and-drop or picker — into individual upload sources. A folder keeps
  /// its own name as the top-level path segment, like Explorer copying it.
  static Future<List<UploadSource>> collectUploadSources(Iterable<String> localPaths) async {
    final sources = <UploadSource>[];
    for (final path in localPaths) {
      if (await FileSystemEntity.isDirectory(path)) {
        final rootName = p.basename(path);
        await for (final entity in Directory(path).list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final rel = p.relative(entity.path, from: path).replaceAll('\\', '/');
          sources.add(UploadSource(localPath: entity.path, relativePath: '$rootName/$rel', size: await entity.length()));
        }
      } else if (await FileSystemEntity.isFile(path)) {
        sources.add(UploadSource(localPath: path, relativePath: p.basename(path), size: await File(path).length()));
      }
    }
    return sources;
  }

  /// Uploads [localPaths] (files and/or folders) into [targetPrefix], or the
  /// folder currently open in the browser. If an upload is already running,
  /// the new files join that queue instead of cancelling it.
  Future<UploadBatch> uploadPaths(Iterable<String> localPaths, {String? targetPrefix}) async {
    final prefix = targetPrefix ?? currentPrefix;
    final sources = await collectUploadSources(localPaths);
    if (sources.isEmpty) return UploadBatch(fileCount: 0, totalBytes: 0, targetPrefix: prefix);

    final items = [
      for (final s in sources)
        TransferItem(
          id: _nextTransferId++,
          displayName: s.relativePath,
          remoteKey: '$prefix${s.relativePath}',
          localPath: s.localPath,
          sizeHint: s.size,
          total: s.size,
        ),
    ];
    final totalBytes = sources.fold<int>(0, (sum, s) => sum + s.size);
    final where = prefix.isEmpty ? '/' : '/$prefix';

    client.uploadSlots.max = _settings.concurrentUploads;
    final existing = _ref.read(activeUploadQueueProvider);
    if (existing != null && !existing.closed) {
      log('Adding ${items.length} file(s) to the running upload → $where');
      existing.enqueue(items);
    } else {
      log('Uploading ${items.length} file(s) to $where with ${_settings.concurrentUploads} parallel...');
      final queue = TransferQueue(
        direction: TransferDirection.upload,
        client: client,
        items: items,
        maxConcurrent: _settings.concurrentUploads,
      );
      _ref.read(activeUploadQueueProvider.notifier).start(queue);
      _onEachCompletion(queue, () {
        final ok = queue.failCount == 0;
        final summary = '${queue.successCount}/${queue.totalCount} file(s) uploaded in ${queue.elapsedSeconds.toStringAsFixed(1)}s';
        log('Upload complete: $summary', ok ? LogLevel.success : LogLevel.warning);
        AppToast.showGlobal(
          ok ? summary : '$summary — ${queue.failCount} failed, use "Retry All Failed"',
          type: ok ? ToastType.success : ToastType.error,
        );
        _fileManager.refresh();
        if (ok) _autoHide(queue, activeUploadQueueProvider);
      });
    }
    return UploadBatch(fileCount: items.length, totalBytes: totalBytes, targetPrefix: prefix);
  }

  /// Like the extension, hide a fully successful transfer panel after a few
  /// seconds — unless more files were added meanwhile. Failed batches stay
  /// open so "Retry All Failed" remains reachable.
  void _autoHide(TransferQueue queue, NotifierProvider<ActiveTransferNotifier, TransferQueue?> provider) {
    Timer(const Duration(seconds: 4), () {
      if (_ref.read(provider) == queue && queue.completed && queue.failCount == 0) {
        _ref.read(provider.notifier).closeAndClear();
      }
    });
  }

  /// Runs [onDone] each time [queue] transitions into the completed state —
  /// edge-triggered, so later progress notifications on an already-finished
  /// queue don't log "complete" again.
  void _onEachCompletion(TransferQueue queue, void Function() onDone) {
    var wasCompleted = queue.completed;
    queue.addListener(() {
      if (queue.completed && !wasCompleted) onDone();
      wasCompleted = queue.completed;
    });
  }

  // ---------------------------------------------------------------------------
  // Download
  // ---------------------------------------------------------------------------

  /// Expands folder keys (ending in "/") into every file key beneath them.
  Future<List<String>> expandToFileKeys(Iterable<String> keys) async {
    final fileKeys = <String>[];
    for (final k in keys) {
      if (!k.endsWith('/')) {
        fileKeys.add(k);
        continue;
      }
      String? token;
      do {
        final result = await client.listObjects(prefix: k, delimiter: '', continuationToken: token);
        fileKeys.addAll(result.files.map((f) => f.key).where((key) => !key.endsWith('/')));
        token = result.isTruncated ? result.nextToken : null;
      } while (token != null);
    }
    return fileKeys;
  }

  void _syncHistory(TransferItem item) {
    if (item.historyId == null) return;
    final status = switch (item.status) {
      TransferStatus.success => DownloadHistoryStatus.completed,
      TransferStatus.failed || TransferStatus.cancelled => DownloadHistoryStatus.failed,
      TransferStatus.paused || TransferStatus.pending || TransferStatus.running => DownloadHistoryStatus.incomplete,
    };
    _ref.read(downloadHistoryProvider.notifier).upsert(
          DownloadHistoryEntry(
            id: item.historyId!,
            serverId: _activeServerId,
            remoteKey: item.remoteKey,
            localPath: item.localPath,
            remoteSize: item.total,
            downloadedBytes: item.loaded,
            status: status,
            updatedAt: DateTime.now(),
          ),
          flush: item.status != TransferStatus.running,
        );
  }

  /// Decides, per key, whether the local file can be skipped (identical
  /// size), should be resumed (smaller — likely a prior interrupted
  /// download), or needs a plain fresh download (missing or larger/corrupt).
  /// This is what makes repeated downloads of the same folder behave like a
  /// real sync client instead of re-fetching everything every time.
  Future<TransferItem?> _planDownloadItem(String key, String localPath) async {
    final displayName = p.basename(localPath);
    final historyId = DownloadHistoryNotifier.makeId(_activeServerId, key);

    int remoteSize;
    try {
      remoteSize = (await client.headObject(key)).contentLength;
    } catch (_) {
      remoteSize = 0;
    }

    final localFile = File(localPath);
    if (!await localFile.exists()) {
      return TransferItem(id: _nextTransferId++, displayName: displayName, remoteKey: key, localPath: localPath, historyId: historyId);
    }

    final localSize = await localFile.length();
    if (remoteSize > 0 && localSize == remoteSize) {
      log('Skipped (already downloaded): $displayName', LogLevel.info);
      await _ref.read(downloadHistoryProvider.notifier).upsert(
            DownloadHistoryEntry(
              id: historyId,
              serverId: _activeServerId,
              remoteKey: key,
              localPath: localPath,
              remoteSize: remoteSize,
              downloadedBytes: remoteSize,
              status: DownloadHistoryStatus.completed,
              updatedAt: DateTime.now(),
            ),
            flush: true,
          );
      return null;
    }

    if (remoteSize > 0 && localSize < remoteSize) {
      // Partial file on disk (likely an interrupted prior download) — seed
      // the item as already "paused" at the bytes we have, so the queue
      // worker leaves it alone until resume() kicks it off with a Range
      // request instead of re-downloading from byte 0.
      return TransferItem(
        id: _nextTransferId++,
        displayName: displayName,
        remoteKey: key,
        localPath: localPath,
        total: remoteSize,
        loaded: localSize,
        status: TransferStatus.paused,
        historyId: historyId,
      );
    }

    // Local file is larger than remote, or remote size is unknown — can't
    // trust a partial-match resume, so replace it cleanly from scratch.
    await localFile.delete();
    return TransferItem(id: _nextTransferId++, displayName: displayName, remoteKey: key, localPath: localPath, historyId: historyId);
  }

  /// Runs [_planDownloadItem] for every key with bounded concurrency — each
  /// call is a headObject round-trip, so planning a big folder sequentially
  /// would stall before a single byte moves.
  Future<List<TransferItem>> _planDownloadItems(List<String> keys, String destDir, String basePrefix) async {
    final results = List<TransferItem?>.filled(keys.length, null);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        final i = nextIndex;
        if (i >= keys.length) return;
        nextIndex++;
        final key = keys[i];
        final relative = key.startsWith(basePrefix) ? key.substring(basePrefix.length) : key;
        final localPath = p.join(destDir, relative.replaceAll('/', Platform.pathSeparator));
        results[i] = await _planDownloadItem(key, localPath);
      }
    }

    final workers = List.generate(_settings.concurrentDownloads.clamp(1, keys.length), (_) => worker());
    await Future.wait(workers);
    return results.whereType<TransferItem>().toList();
  }

  /// Downloads [keys] (files and/or folders) into [destDir], preserving each
  /// key's path relative to [basePrefix]. Returns how many files were queued
  /// (already-complete local copies are skipped).
  Future<int> downloadKeys(List<String> keys, {required String destDir, String? basePrefix}) async {
    final base = basePrefix ?? currentPrefix;
    final fileKeys = await expandToFileKeys(keys);
    if (fileKeys.isEmpty) return 0;

    final items = await _planDownloadItems(fileKeys, destDir, base);
    if (items.isEmpty) {
      log('All ${fileKeys.length} file(s) already downloaded — nothing to do', LogLevel.success);
      return 0;
    }

    final resumeCount = items.where((i) => i.status == TransferStatus.paused).length;
    final existing = _ref.read(activeDownloadQueueProvider);
    final TransferQueue queue;
    if (existing != null && !existing.closed) {
      log('Adding ${items.length} file(s) to the running download${resumeCount > 0 ? ' ($resumeCount resuming)' : ''}');
      queue = existing..enqueue(items);
    } else {
      log(
        'Downloading ${items.length} file(s) with ${_settings.concurrentDownloads} parallel'
        '${resumeCount > 0 ? ' ($resumeCount resuming)' : ''}...',
      );
      queue = TransferQueue(
        direction: TransferDirection.download,
        client: client,
        items: items,
        maxConcurrent: _settings.concurrentDownloads,
        onItemUpdate: _syncHistory,
      );
      _ref.read(activeDownloadQueueProvider.notifier).start(queue);
      _onEachCompletion(queue, () {
        final ok = queue.failCount == 0;
        final summary = '${queue.successCount}/${queue.totalCount} file(s) downloaded in ${queue.elapsedSeconds.toStringAsFixed(1)}s';
        log('Download complete: $summary', ok ? LogLevel.success : LogLevel.warning);
        AppToast.showGlobal(
          ok ? summary : '$summary — ${queue.failCount} failed, use "Retry All Failed"',
          type: ok ? ToastType.success : ToastType.error,
        );
        if (ok) _autoHide(queue, activeDownloadQueueProvider);
      });
    }
    for (final item in items.where((i) => i.status == TransferStatus.paused)) {
      queue.resume(item.id);
    }
    return items.length;
  }

  void _runSingleItemDownload(TransferItem item) {
    final queue = TransferQueue(
      direction: TransferDirection.download,
      client: client,
      items: [item],
      maxConcurrent: 1,
      onItemUpdate: _syncHistory,
    );
    _ref.read(activeDownloadQueueProvider.notifier).start(queue);
    if (item.status == TransferStatus.paused) queue.resume(item.id);
    _onEachCompletion(queue, () {
      log(
        queue.successCount > 0 ? 'Downloaded: ${item.displayName}' : 'Download failed: ${item.displayName}',
        queue.successCount > 0 ? LogLevel.success : LogLevel.error,
      );
    });
  }

  void resumeHistoryEntry(DownloadHistoryEntry entry) {
    final localFile = File(entry.localPath);
    final localSize = localFile.existsSync() ? localFile.lengthSync() : 0;
    _runSingleItemDownload(TransferItem(
      id: _nextTransferId++,
      displayName: p.basename(entry.localPath),
      remoteKey: entry.remoteKey,
      localPath: entry.localPath,
      total: entry.remoteSize,
      loaded: localSize,
      status: localSize > 0 ? TransferStatus.paused : TransferStatus.pending,
      historyId: entry.id,
    ));
  }

  Future<void> replaceHistoryEntry(DownloadHistoryEntry entry) async {
    final localFile = File(entry.localPath);
    if (await localFile.exists()) await localFile.delete();
    _runSingleItemDownload(TransferItem(
      id: _nextTransferId++,
      displayName: p.basename(entry.localPath),
      remoteKey: entry.remoteKey,
      localPath: entry.localPath,
      historyId: entry.id,
    ));
  }

  Future<void> cloneHistoryEntry(DownloadHistoryEntry entry) async {
    final dir = p.dirname(entry.localPath);
    final base = p.basenameWithoutExtension(entry.localPath);
    final ext = p.extension(entry.localPath);
    var n = 1;
    var candidate = p.join(dir, '$base ($n)$ext');
    while (await File(candidate).exists()) {
      n++;
      candidate = p.join(dir, '$base ($n)$ext');
    }
    _runSingleItemDownload(TransferItem(
      id: _nextTransferId++,
      displayName: p.basename(candidate),
      remoteKey: entry.remoteKey,
      localPath: candidate,
      historyId: DownloadHistoryNotifier.makeId(_activeServerId, '${entry.remoteKey}#clone$n'),
    ));
  }

  // ---------------------------------------------------------------------------
  // Organize
  // ---------------------------------------------------------------------------

  /// Renames [key] in place (same parent) and returns the new key.
  Future<String> rename(String key, String newName) async {
    final isFolder = key.endsWith('/');
    final oldName = nameOf(key);
    final clean = sanitizeName(newName);
    if (clean.isEmpty) throw ArgumentError('New name is empty');
    if (clean == oldName) return key;

    final newKey = isFolder ? '${parentOf(key)}$clean/' : '${parentOf(key)}$clean';
    log('Renaming $oldName → $clean...');
    try {
      if (isFolder) {
        final result = await FileOperations(client).renameFolderRecursive(key, newKey);
        if (result.failedKeys.isNotEmpty) {
          throw StateError('${result.failedKeys.length} of ${result.totalCount} item(s) failed to rename');
        }
      } else {
        await client.renameObject(key, newKey);
      }
      log('Renamed $oldName → $clean', LogLevel.success);
      return newKey;
    } catch (e) {
      log('Rename failed: $e', LogLevel.error);
      rethrow;
    } finally {
      await _fileManager.refresh();
    }
  }

  /// Creates folder [name] under [parentPrefix] (default: current folder)
  /// and returns its key.
  Future<String> createFolder(String name, {String? parentPrefix}) async {
    final clean = sanitizeName(name);
    if (clean.isEmpty) throw ArgumentError('Folder name is empty');
    final key = '${parentPrefix ?? currentPrefix}$clean/';
    log('Creating folder $clean/...');
    try {
      await client.createFolder(key);
      log('Created folder $clean/', LogLevel.success);
      return key;
    } catch (e) {
      log('Failed to create folder: $e', LogLevel.error);
      rethrow;
    } finally {
      await _fileManager.refresh();
    }
  }

  /// Deletes files and folders (recursively). Returns the number of objects removed.
  Future<int> delete(List<String> keys) async {
    final ops = FileOperations(client);
    var total = 0;
    try {
      for (final key in keys) {
        if (key.endsWith('/')) {
          log('Deleting folder ${nameOf(key)}/...');
          total += await ops.deleteFolderRecursive(key);
        } else {
          await client.deleteObject(key);
          total++;
        }
      }
      log('Deleted $total item(s)', LogLevel.success);
      return total;
    } catch (e) {
      log('Delete failed: $e', LogLevel.error);
      rethrow;
    } finally {
      await _fileManager.refresh();
    }
  }

  Future<bool> _exists(String key) async {
    try {
      await client.headObject(key);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Non-interactive copy/move of [keys] into [destPrefix], used by MCP
  /// (the UI uses the clipboard flow with its conflict dialog instead).
  /// Existing destination files are skipped unless [overwrite] is set.
  Future<CopyMoveResult> copyOrMove(List<String> keys, String destPrefix, {required bool move, bool overwrite = false}) async {
    var succeeded = 0;
    var failed = 0;
    var skipped = 0;
    final verb = move ? 'move' : 'copy';

    Future<void> one(String src, String dest) async {
      if (src == dest) {
        skipped++;
        return;
      }
      if (!overwrite && await _exists(dest)) {
        skipped++;
        return;
      }
      try {
        // Servers with real folders refuse to replace an existing item.
        if (overwrite && client.hasRealFolders && await _exists(dest)) await client.deleteObject(dest);
        if (move) {
          await client.renameObject(src, dest);
        } else {
          await client.copyObject(src, dest);
        }
        succeeded++;
      } catch (e) {
        failed++;
        log('Failed to $verb $src: $e', LogLevel.error);
      }
    }

    try {
      for (final key in keys) {
        if (key.endsWith('/')) {
          if (destPrefix.startsWith(key)) throw StateError('Cannot $verb folder "${nameOf(key)}" into itself');
          final destFolder = '$destPrefix${nameOf(key)}/';
          if (destFolder == key) {
            skipped++;
            continue;
          }
          if (move && client.hasRealFolders && !await _exists(destFolder)) {
            await one(key, destFolder);
            continue;
          }
          await client.createFolder(destFolder);
          final failedBefore = failed;
          final skippedBefore = skipped;
          for (final child in await expandToFileKeys([key])) {
            await one(child, destFolder + child.substring(key.length));
          }
          if (move && failed == failedBefore && skipped == skippedBefore) {
            try {
              await client.deleteObject(key);
            } catch (_) {
              // The folder marker may not exist as a real object; nothing to clean up.
            }
          }
        } else {
          await one(key, '$destPrefix${nameOf(key)}');
        }
      }
      log(
        '${move ? 'Moved' : 'Copied'} $succeeded item(s)${skipped > 0 ? ', $skipped skipped' : ''}${failed > 0 ? ', $failed failed' : ''}',
        failed > 0 ? LogLevel.warning : LogLevel.success,
      );
      return CopyMoveResult(succeeded: succeeded, failed: failed, skipped: skipped);
    } finally {
      await _fileManager.refresh();
    }
  }

  String publicUrl(String key) {
    final domain = _ref.read(fileManagerProvider).customDomain;
    return client.getPublicUrl(key, customDomain: domain.isEmpty ? null : domain);
  }
}

final fileActionsProvider = Provider<FileActions>((ref) {
  final actions = FileActions(ref);
  // Changing "Uploads" in the transfer settings applies to the running batch too.
  ref.listen(transferSettingsProvider, (_, settings) {
    if (ref.read(fileManagerProvider.notifier).isConnected) {
      actions.client.uploadSlots.max = settings.concurrentUploads;
    }
  });
  return actions;
});
