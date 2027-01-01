import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;

import 'storage_client.dart';
import 'storage_models.dart';
import 'transfer_reliability.dart';

/// One directory entry on an SFTP or FTP server.
class RemoteEntry {
  const RemoteEntry({
    required this.name,
    required this.isDirectory,
    this.isLink = false,
    this.size = 0,
    this.modified,
  });

  final String name;

  /// For a symlink, whether its target is a directory.
  final bool isDirectory;
  final bool isLink;
  final int size;
  final DateTime? modified;

  StorageFile toFile(String prefix) =>
      StorageFile(key: '$prefix$name', size: size, lastModified: modified?.toUtc().toIso8601String() ?? '');
}

/// A server error with a readable message. [statusCode] uses HTTP-like codes
/// so the shared retry logic can tell permanent failures from transient ones.
class StorageOperationException extends StorageException {
  StorageOperationException(int statusCode, this.message, [String method = '', String path = ''])
      : super(statusCode, message, method, path);

  final String message;

  @override
  String toString() => path.isEmpty ? message : '$message: $path';
}

/// Shared behaviour of servers with a real directory tree (SFTP, FTP), mapped
/// onto the prefix/key model the rest of the app uses. Keys are relative to
/// the server's base folder; a trailing slash marks a folder.
abstract class TreeStorageClient extends StorageClient {
  // --- Primitives supplied by each protocol. Keys have no trailing slash. ---

  /// Lists a folder. With [exactLinks], symlinks must be reported as links
  /// wherever the server allows it, because the caller is about to delete.
  Future<List<RemoteEntry>> readDir(String key, {bool exactLinks = false});

  /// The entry at [key] (following links), or null if nothing is there.
  Future<RemoteEntry?> lookup(String key);
  Future<void> makeDir(String key);
  Future<void> removeFile(String key);
  Future<void> removeDir(String key);
  Future<void> move(String oldKey, String newKey);
  Future<void> sendFile(String key, File source, TransferProgressCallback? onProgress, CancelToken? cancelToken);

  @override
  bool get hasRealFolders => true;

  static String _trim(String key) => key.replaceAll(RegExp(r'/+$'), '');
  static String _parent(String key) => key.contains('/') ? key.substring(0, key.lastIndexOf('/')) : '';
  static String _name(String key) => key.substring(key.lastIndexOf('/') + 1);

  /// Names come from the server and end up in local download paths, so ones
  /// that could point outside the chosen folder are never shown.
  static bool isSafeName(String name) =>
      name.isNotEmpty && name != '.' && name != '..' && !name.contains(RegExp(r'[/\\\x00-\x1f]'));

  @override
  Future<bool> testConnection() async {
    await readDir('');
    return true;
  }

  @override
  Future<ListObjectsResult> listObjects({String prefix = '', String delimiter = '/', String? continuationToken}) async {
    final folders = <String>[];
    final files = <StorageFile>[];
    final pending = [prefix];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      for (final entry in await readDir(_trim(current))) {
        if (!isSafeName(entry.name)) continue;
        if (!entry.isDirectory) {
          files.add(entry.toFile(current));
        } else if (delimiter.isNotEmpty) {
          folders.add('$current${entry.name}/');
        } else if (!entry.isLink) {
          // Linked folders are not followed: they can loop or lead elsewhere.
          pending.add('$current${entry.name}/');
        }
      }
    }
    folders.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ListObjectsResult(folders: folders, files: files, isTruncated: false);
  }

  /// Folders known to exist, so a batch upload checks each parent only once.
  final Map<String, Future<void>> _knownDirs = {};

  Future<void> ensureDir(String key) {
    if (key.isEmpty) return Future.value();
    final known = _knownDirs[key];
    if (known != null) return known;
    final created = _createDir(key);
    _knownDirs[key] = created;
    created.catchError((Object _) {
      _knownDirs.remove(key);
    });
    return created;
  }

  Future<void> _createDir(String key) async {
    final existing = await lookup(key);
    if (existing == null) {
      await ensureDir(_parent(key));
      try {
        await makeDir(key);
      } catch (_) {
        // Another connection may have created it in the meantime.
        if ((await lookup(key))?.isDirectory != true) rethrow;
      }
    } else if (!existing.isDirectory) {
      throw StorageOperationException(409, 'A file with this name already exists', 'MKDIR', key);
    }
  }

  @override
  Future<void> createFolder(String prefix) {
    _knownDirs.clear();
    return ensureDir(_trim(prefix));
  }

  @override
  Future<void> uploadFile(
    String key,
    File localFile,
    String contentType, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    final size = await localFile.length();
    await withUploadRetry(
      () async {
        await ensureDir(_parent(key));
        await sendFile(key, localFile, onProgress, cancelToken);
      },
      cancelToken,
      onRetry: () {
        _knownDirs.clear();
        onProgress?.call(0, size);
      },
    );
  }

  @override
  Future<void> deleteObject(String key) async {
    _knownDirs.clear();
    if (key.endsWith('/')) {
      await _removeEmptyTree(_trim(key));
    } else {
      await removeFile(key);
    }
  }

  /// Removes a folder only if there is nothing but empty folders inside, so
  /// cleaning up after a move can never delete files that stayed behind.
  Future<void> _removeEmptyTree(String root) async {
    if (root.isEmpty) throw StorageOperationException(400, 'The top folder cannot be deleted');
    final dirs = [root];
    for (var i = 0; i < dirs.length; i++) {
      for (final entry in await readDir(dirs[i], exactLinks: true)) {
        if (entry.name == '.' || entry.name == '..') continue;
        if (!entry.isDirectory || entry.isLink) {
          throw StorageOperationException(409, 'Folder is not empty', 'RMDIR', root);
        }
        dirs.add('${dirs[i]}/${entry.name}');
      }
    }
    for (final dir in dirs.reversed) {
      await removeDir(dir);
    }
  }

  /// Deletes a folder and everything in it. Symlinks are removed themselves;
  /// what they point to is left alone.
  @override
  Future<int> deleteFolderTree(String prefix) async {
    _knownDirs.clear();
    final root = _trim(prefix);
    if (root.isEmpty) throw StorageOperationException(400, 'The top folder cannot be deleted');
    final siblings = await readDir(_parent(root), exactLinks: true);
    if (siblings.any((e) => e.name == _name(root) && e.isLink)) {
      await removeFile(root);
      return 1;
    }
    return _deleteTree(root);
  }

  Future<int> _deleteTree(String dir) async {
    var count = 0;
    for (final entry in await readDir(dir, exactLinks: true)) {
      if (entry.name == '.' || entry.name == '..') continue;
      final child = '$dir/${entry.name}';
      if (entry.isDirectory && !entry.isLink) {
        count += await _deleteTree(child);
      } else {
        await removeFile(child);
        count++;
      }
    }
    await removeDir(dir);
    return count + 1;
  }

  Future<void> _requireFree(String key, {String? renamedFrom}) async {
    final bool taken;
    if (renamedFrom != null && renamedFrom.toLowerCase() == key.toLowerCase()) {
      // Changing only the case: on a case-insensitive server a plain lookup
      // would find the item being renamed.
      taken = (await readDir(_parent(key))).any((e) => e.name == _name(key));
    } else {
      taken = await lookup(key) != null;
    }
    if (taken) throw StorageOperationException(409, 'An item with this name already exists', 'RENAME', key);
  }

  @override
  Future<void> renameObject(String oldKey, String newKey) async {
    final from = _trim(oldKey);
    final to = _trim(newKey);
    if (from == to) return;
    _knownDirs.clear();
    await _requireFree(to, renamedFrom: from);
    await ensureDir(_parent(to));
    await move(from, to);
    _knownDirs.clear();
  }

  /// Neither protocol can copy on the server, so the file passes through a
  /// temporary local copy.
  @override
  Future<void> copyObject(String sourceKey, String destKey) async {
    if (sourceKey.endsWith('/')) return createFolder(destKey);
    await _requireFree(destKey);
    final tempDir = await Directory.systemTemp.createTemp('cumulus_copy_');
    try {
      final temp = File('${tempDir.path}${Platform.pathSeparator}file');
      await downloadFile(sourceKey, temp);
      await uploadFile(destKey, temp, '');
    } finally {
      await tempDir.delete(recursive: true);
    }
  }

  @override
  Future<ObjectMetadata> headObject(String key) async {
    final entry = await lookup(_trim(key));
    if (entry == null) throw StorageOperationException(404, 'Not found', 'STAT', key);
    return ObjectMetadata(
      contentType: entry.isDirectory ? 'inode/directory' : 'application/octet-stream',
      contentLength: entry.size,
      lastModified: entry.modified?.toUtc().toIso8601String() ?? '',
      etag: '',
    );
  }

  String customDomainUrl(String key, String? customDomain, String fallback) =>
      customDomain != null && customDomain.isNotEmpty ? '${_trim(customDomain)}/$key' : fallback;
}

/// Runs a transfer that stops when [userToken] is cancelled or no bytes move
/// for a while. [body] calls `progress` whenever data flows.
Future<T> guardTransfer<T>(
  CancelToken? userToken,
  Future<T> Function(CancelToken token, void Function() progress) body,
) {
  final watchdog = StallWatchdog(userToken);
  return watchdog.guard((token) async {
    if (token.isCancelled) throw TransferCancelledException();
    return body(token, watchdog.progress);
  });
}

/// Waits for [future], or throws [TransferCancelledException] on cancel.
Future<T> orCancelled<T>(Future<T> future, CancelToken token) {
  final result = Completer<T>();
  future.then(
    (value) {
      if (!result.isCompleted) result.complete(value);
    },
    onError: (Object e, StackTrace s) {
      if (!result.isCompleted) result.completeError(token.isCancelled ? TransferCancelledException() : e, s);
    },
  );
  token.whenCancel.then((_) {
    if (!result.isCompleted) result.completeError(TransferCancelledException());
  });
  return result.future;
}

/// Writes [source] to [dest] starting at byte [offset], dropping anything
/// after it. Returns the final length. Progress is reported only for bytes
/// already written, so a paused download resumes at exactly the right place.
Future<int> writeStreamToFile(
  Stream<List<int>> source,
  File dest, {
  required int offset,
  required CancelToken token,
  required void Function(int length) onLength,
}) async {
  await dest.parent.create(recursive: true);
  final out = await dest.open(mode: offset > 0 ? FileMode.append : FileMode.write);
  var length = offset;
  Future<void> writing = Future.value();
  final done = Completer<void>();
  done.future.ignore();
  StreamSubscription<List<int>>? sub;
  try {
    if (offset > 0) {
      await out.truncate(offset);
      await out.setPosition(offset);
    }
    sub = source.listen(
      (chunk) {
        sub!.pause();
        writing = out.writeFrom(chunk).then((_) {
          length += chunk.length;
          onLength(length);
          sub!.resume();
        }, onError: (Object e, StackTrace s) {
          if (!done.isCompleted) done.completeError(e, s);
        });
      },
      onError: (Object e, StackTrace s) {
        if (!done.isCompleted) done.completeError(e, s);
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    await orCancelled(done.future, token);
    await writing;
    return length;
  } finally {
    // Cancelling can wait on a dead connection; the file must close anyway.
    await sub?.cancel().timeout(const Duration(seconds: 2), onTimeout: () {}).catchError((Object _) {});
    await writing.catchError((Object _) {});
    await out.close();
  }
}

/// The local file as byte chunks.
Stream<Uint8List> readLocalFile(File file) =>
    file.openRead().map((chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
