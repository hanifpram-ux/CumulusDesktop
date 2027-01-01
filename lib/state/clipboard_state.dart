import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../storage/storage_client.dart';
import '../widgets/dialogs.dart';
import 'file_manager_state.dart';

enum ClipboardMode { copy, cut }

class ClipboardItem {
  const ClipboardItem({required this.key, required this.isFolder});
  final String key;
  final bool isFolder;
}

class ClipboardData {
  const ClipboardData({this.mode, this.sourcePrefix = '', this.items = const []});

  final ClipboardMode? mode;
  final String sourcePrefix;
  final List<ClipboardItem> items;

  bool get isEmpty => mode == null || items.isEmpty;
}

class PasteResult {
  const PasteResult({required this.succeeded, required this.failed, required this.skipped});
  final int succeeded;
  final int failed;
  final int skipped;
}

/// Function that shows the Skip/Rename/Replace dialog and returns the user's
/// choice, mirroring resolveConflictViaModal being passed into paste().
typedef ConflictResolver = Future<ConflictResolution?> Function(String conflictingKey, bool isFolder);

class _QueueEntry {
  _QueueEntry({
    required this.srcKey,
    required this.destKey,
    required this.isFolder,
    required this.topLevelKey,
    this.moveWhole = false,
  });
  final String srcKey;
  String destKey;
  final bool isFolder;
  final String topLevelKey;

  /// The folder is renamed as one item instead of file by file.
  final bool moveWhole;
}

/// Port of clipboard.js: copy/cut state plus the full paste orchestration
/// (conflict detection, Skip/Rename/Replace resolution with "apply to all",
/// folder self-nesting guard, replace-preclears the destination folder first,
/// and cut-mode only deletes a source folder marker once its whole subtree
/// succeeded).
class ClipboardNotifier extends Notifier<ClipboardData> {
  @override
  ClipboardData build() => const ClipboardData();

  void setFromSelection({
    required ClipboardMode mode,
    required Set<String> selectedKeys,
    required Set<String> knownFolderKeys,
    required String currentPrefix,
  }) {
    if (selectedKeys.isEmpty) return;
    final items = selectedKeys
        .map((key) => ClipboardItem(key: key, isFolder: knownFolderKeys.contains(key) || key.endsWith('/')))
        .toList();
    state = ClipboardData(mode: mode, sourcePrefix: currentPrefix, items: items);
  }

  void clear() {
    state = const ClipboardData();
  }

  static String computeDestinationKey(String sourceKey, String sourcePrefix, String destPrefix) {
    if (sourcePrefix.isNotEmpty && sourceKey.startsWith(sourcePrefix)) {
      return destPrefix + sourceKey.substring(sourcePrefix.length);
    }
    final trimmed = sourceKey.endsWith('/') ? sourceKey.substring(0, sourceKey.length - 1) : sourceKey;
    final parts = trimmed.split('/');
    final baseName = parts.isEmpty ? trimmed : parts.last;
    final name = sourceKey.endsWith('/') ? '$baseName/' : baseName;
    return destPrefix + name;
  }

  Future<List<String>> _listFolderContentsRecursive(StorageClient client, String folderPrefix) async {
    final keys = <String>[];
    String? token;
    do {
      final result = await client.listObjects(prefix: folderPrefix, delimiter: '', continuationToken: token);
      keys.addAll(result.files.map((f) => f.key));
      token = result.isTruncated ? result.nextToken : null;
    } while (token != null);
    return keys;
  }

  Set<String> _detectConflicts(String destPrefix, List<String> plannedKeys, FileManagerData currentFolder) {
    final existingFiles = currentFolder.files.map((f) => f.key).toSet();
    final existingFolders = currentFolder.folders.toSet();
    return plannedKeys.where((key) => existingFiles.contains(key) || existingFolders.contains(key)).toSet();
  }

  Future<List<_QueueEntry>> _buildPasteQueue(StorageClient client, String destPrefix) async {
    final queue = <_QueueEntry>[];
    for (final item in state.items) {
      final destKey = computeDestinationKey(item.key, state.sourcePrefix, destPrefix);

      if (item.isFolder) {
        final isTrueNesting =
            (destKey != item.key && destKey.startsWith(item.key)) || destPrefix.startsWith(item.key);
        if (isTrueNesting) {
          throw StateError('Cannot move folder into itself');
        }
        if (state.mode == ClipboardMode.cut && client.hasRealFolders) {
          // Moves everything inside in one step, including empty subfolders.
          queue.add(_QueueEntry(srcKey: item.key, destKey: destKey, isFolder: true, topLevelKey: item.key, moveWhole: true));
          continue;
        }
        final childKeys = await _listFolderContentsRecursive(client, item.key);
        queue.add(_QueueEntry(srcKey: item.key, destKey: destKey, isFolder: true, topLevelKey: item.key));
        for (final childKey in childKeys) {
          final childDest = destKey + childKey.substring(item.key.length);
          queue.add(_QueueEntry(srcKey: childKey, destKey: childDest, isFolder: false, topLevelKey: item.key));
        }
      } else {
        queue.add(_QueueEntry(srcKey: item.key, destKey: destKey, isFolder: false, topLevelKey: item.key));
      }
    }
    return queue;
  }

  Future<PasteResult> paste({
    required StorageClient client,
    required FileManagerData currentFolder,
    required ConflictResolver resolveConflict,
    required void Function(String message) log,
  }) async {
    if (state.isEmpty) return const PasteResult(succeeded: 0, failed: 0, skipped: 0);

    final destPrefix = currentFolder.currentPrefix;
    final mode = state.mode!;

    final topLevelDestKeys = state.items.map((i) => computeDestinationKey(i.key, state.sourcePrefix, destPrefix)).toList();
    final conflicts = _detectConflicts(destPrefix, topLevelDestKeys, currentFolder);

    var queue = await _buildPasteQueue(client, destPrefix);

    ConflictResolution? appliedAll;
    final renamedTopLevel = <String, String>{};
    final skippedTopLevel = <String>{};
    final replacedTopLevel = <String>{};

    for (final item in state.items) {
      final destKey = computeDestinationKey(item.key, state.sourcePrefix, destPrefix);
      if (!conflicts.contains(destKey)) continue;

      var resolution = appliedAll;
      resolution ??= await resolveConflict(destKey, item.isFolder);
      if (resolution == null) continue; // dialog dismissed without a choice
      if (resolution.applyToAll) appliedAll = resolution;

      switch (resolution.action) {
        case ConflictAction.skip:
          skippedTopLevel.add(item.key);
        case ConflictAction.rename:
          final cut = item.isFolder ? 2 : 1;
          final searchEnd = destKey.length - cut;
          final lastSlash = searchEnd >= 0 ? destKey.lastIndexOf('/', searchEnd) : -1;
          final parent = destKey.substring(0, lastSlash + 1);
          final newKey = item.isFolder ? '$parent${resolution.newName}/' : '$parent${resolution.newName}';
          renamedTopLevel[item.key] = newKey;
        case ConflictAction.replace:
          // Servers with real folders refuse to replace an existing file.
          if (item.isFolder || (client.hasRealFolders && destKey != item.key)) replacedTopLevel.add(item.key);
      }
    }

    queue = queue.where((q) => !skippedTopLevel.contains(q.topLevelKey)).toList();
    for (final q in queue) {
      final renamedDest = renamedTopLevel[q.topLevelKey];
      if (renamedDest != null) {
        final oldTopDest = computeDestinationKey(q.topLevelKey, state.sourcePrefix, destPrefix);
        q.destKey = renamedDest + q.destKey.substring(oldTopDest.length);
      }
    }

    for (final topLevelKey in replacedTopLevel) {
      final destKey = computeDestinationKey(topLevelKey, state.sourcePrefix, destPrefix);
      try {
        // Replacing a folder with itself must not empty it first.
        if (destKey == topLevelKey) continue;
        if (client.hasRealFolders) {
          if (destKey.endsWith('/')) {
            await client.deleteFolderTree(destKey);
          } else {
            await client.deleteObject(destKey);
          }
          continue;
        }
        final existingChildKeys = await _listFolderContentsRecursive(client, destKey);
        for (final childKey in existingChildKeys) {
          try {
            await client.deleteObject(childKey);
          } catch (e) {
            log('Failed to delete existing $childKey before replace: $e');
          }
        }
        await client.deleteObject(destKey);
      } catch (e) {
        log('Failed to clear existing folder $destKey before replace: $e');
      }
    }

    var succeeded = 0;
    var failed = 0;
    final topLevelFailed = <String>{};

    for (final entry in queue) {
      try {
        if (entry.moveWhole) {
          await client.renameObject(entry.srcKey, entry.destKey);
        } else if (entry.isFolder) {
          await client.createFolder(entry.destKey);
        } else if (mode == ClipboardMode.cut) {
          await client.renameObject(entry.srcKey, entry.destKey);
        } else {
          await client.copyObject(entry.srcKey, entry.destKey);
        }
        succeeded++;
      } catch (e) {
        log('Failed to ${mode == ClipboardMode.cut ? 'move' : 'copy'} ${entry.srcKey}: $e');
        failed++;
        topLevelFailed.add(entry.topLevelKey);
      }
    }

    if (mode == ClipboardMode.cut && succeeded > 0) {
      for (final item in state.items) {
        if (item.isFolder && !client.hasRealFolders && !skippedTopLevel.contains(item.key) && !topLevelFailed.contains(item.key)) {
          try {
            await client.deleteObject(item.key);
          } catch (_) {
            // Swallowed, matching the original.
          }
        }
      }
    }

    if (mode == ClipboardMode.cut) clear();

    return PasteResult(succeeded: succeeded, failed: failed, skipped: skippedTopLevel.length);
  }
}

final clipboardProvider = NotifierProvider<ClipboardNotifier, ClipboardData>(ClipboardNotifier.new);
