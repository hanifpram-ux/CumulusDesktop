import '../storage/storage_client.dart';

/// Port of manager.js's renameFolderRecursive/deleteFolderRecursive: pure
/// storage-client operations with no UI dependency, so they're testable and
/// reusable from both the file table row actions and the context menu.
class FileOperations {
  FileOperations(this.client);

  final StorageClient client;

  Future<List<String>> _listAllKeysRecursive(String prefix) async {
    final keys = <String>[];
    String? token;
    do {
      final result = await client.listObjects(prefix: prefix, delimiter: '', continuationToken: token);
      keys.addAll(result.files.map((f) => f.key));
      token = result.isTruncated ? result.nextToken : null;
    } while (token != null);
    return keys;
  }

  /// Renames every object under [oldPrefix] to the equivalent path under
  /// [newPrefix]. Individual failures are collected rather than aborting the
  /// whole batch, mirroring the original's per-item try/catch + log.
  Future<RenameFolderResult> renameFolderRecursive(String oldPrefix, String newPrefix) async {
    if (client.hasRealFolders) {
      await client.renameObject(oldPrefix, newPrefix);
      return const RenameFolderResult(renamedCount: 1, totalCount: 1, failedKeys: []);
    }
    final allKeys = await _listAllKeysRecursive(oldPrefix);
    var renamed = 0;
    final failures = <String>[];
    for (final oldKey in allKeys) {
      final newKey = newPrefix + oldKey.substring(oldPrefix.length);
      try {
        await client.renameObject(oldKey, newKey);
        renamed++;
      } catch (e) {
        failures.add(oldKey);
      }
    }
    return RenameFolderResult(renamedCount: renamed, totalCount: allKeys.length, failedKeys: failures);
  }

  /// Deletes every object under [prefix] plus the folder marker itself.
  /// Per-item errors are swallowed (matching the original's bare try/catch{}),
  /// since a partially-deleted folder should still report how many succeeded.
  /// On servers with real folders, errors are reported instead.
  Future<int> deleteFolderRecursive(String prefix) async {
    if (client.hasRealFolders) return client.deleteFolderTree(prefix);
    final allKeys = await _listAllKeysRecursive(prefix);
    allKeys.add(prefix);

    var deleted = 0;
    for (final key in allKeys) {
      try {
        await client.deleteObject(key);
        deleted++;
      } catch (_) {
        // Swallowed intentionally, matching manager.js's deleteFolderRecursive.
      }
    }
    return deleted;
  }
}

class RenameFolderResult {
  const RenameFolderResult({required this.renamedCount, required this.totalCount, required this.failedKeys});
  final int renamedCount;
  final int totalCount;
  final List<String> failedKeys;
}
