import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../servers/protocol_info.dart';
import '../servers/server_providers.dart';
import '../state/file_actions.dart';
import '../state/file_manager_state.dart';
import '../storage/storage_client.dart';
import '../storage/storage_models.dart';
import '../transfers/transfer_models.dart';
import '../transfers/transfer_providers.dart';
import '../transfers/transfer_queue.dart';

/// A tool failure that should be reported back to the MCP client as an
/// `isError` result (the model sees the message and can recover), as
/// opposed to a JSON-RPC protocol error.
class McpToolError implements Exception {
  McpToolError(this.message);
  final String message;

  @override
  String toString() => message;
}

class McpTool {
  const McpTool({
    required this.name,
    required this.title,
    required this.description,
    required this.inputSchema,
    required this.handler,
    this.readOnly = false,
    this.destructive = false,
  });

  final String name;
  final String title;
  final String description;
  final Map<String, Object?> inputSchema;
  final Future<Object?> Function(Map<String, dynamic> args) handler;
  final bool readOnly;
  final bool destructive;

  Map<String, Object?> toJson() => {
        'name': name,
        'title': title,
        'description': description,
        'inputSchema': inputSchema,
        'annotations': {
          'title': title,
          'readOnlyHint': readOnly,
          'destructiveHint': destructive,
          'openWorldHint': true,
        },
      };
}

Map<String, Object?> _schema(Map<String, Object?> properties, {List<String> required = const []}) => {
      'type': 'object',
      'properties': properties,
      if (required.isNotEmpty) 'required': required,
      'additionalProperties': false,
    };

const _str = {'type': 'string'};
const _strList = {
  'type': 'array',
  'items': {'type': 'string'},
  'minItems': 1,
};

/// Builds the Cumulus MCP tool set. Every tool acts on the server currently
/// connected in the Cumulus window and goes through [FileActions], so the
/// user sees AI-initiated transfers and edits live in the UI and activity log.
List<McpTool> buildMcpTools(Ref ref, {required bool Function() allowDelete}) {
  FileActions actions() {
    if (!ref.read(fileManagerProvider.notifier).isConnected) {
      throw McpToolError('Cumulus is not connected to a storage server. Ask the user to connect one, or call switch_server.');
    }
    return ref.read(fileActionsProvider);
  }

  StorageClient client() => actions().client;

  String requireString(Map<String, dynamic> args, String key) {
    final v = args[key];
    if (v is! String || v.trim().isEmpty) throw McpToolError('"$key" is required');
    return v;
  }

  List<String> requireStringList(Map<String, dynamic> args, String key) {
    final v = args[key];
    if (v is String && v.trim().isNotEmpty) return [v];
    if (v is! List || v.isEmpty) throw McpToolError('"$key" must be a non-empty array of strings');
    return v.map((e) => e.toString()).toList();
  }

  void requireDeletePermission(String what) {
    if (!allowDelete()) {
      throw McpToolError(
        '$what is disabled. The user must enable "Allow delete & overwrite" in Cumulus → MCP settings first.',
      );
    }
  }

  /// Resolves a user-supplied path to a storage key: folder keys end in "/".
  /// Folders are checked first because a WebDAV HEAD on a collection can
  /// succeed and would otherwise be mistaken for a file.
  Future<String> resolveKey(String path) async {
    final k = FileActions.normalizeKey(path);
    if (k.isEmpty || k == '/') throw McpToolError('The bucket root cannot be targeted; give a file or folder path');
    if (k.endsWith('/')) return k;
    final c = client();
    try {
      final r = await c.listObjects(prefix: '$k/', delimiter: '/');
      if (r.folders.isNotEmpty || r.files.isNotEmpty) return '$k/';
    } catch (_) {
      // Not a listable folder; fall through to the file check.
    }
    try {
      await c.headObject(k);
      return k;
    } catch (_) {
      throw McpToolError('Not found: $path');
    }
  }

  Map<String, Object?> queueSummary(TransferQueue? q) {
    if (q == null || q.closed) return {'active': false};
    return {
      'active': true,
      'completed': q.completed,
      'total_files': q.totalCount,
      'done': q.doneCount,
      'succeeded': q.successCount,
      'failed': q.failCount,
      'elapsed_seconds': double.parse(q.elapsedSeconds.toStringAsFixed(1)),
      'speed': q.speedLabel,
      'in_progress': [
        for (final i in q.items.where((i) => i.status == TransferStatus.running).take(10))
          {'name': i.displayName, 'loaded': i.loaded, 'total': i.total},
      ],
      'failures': [
        for (final i in q.items
            .where((i) => i.status == TransferStatus.failed || i.status == TransferStatus.cancelled)
            .take(20))
          {'name': i.displayName, 'error': i.errorMessage},
      ],
    };
  }

  Future<Map<String, Object?>> waitFor(TransferQueue? q, num timeoutSeconds) async {
    if (q == null) return {'active': false};
    final deadline = DateTime.now().add(Duration(seconds: timeoutSeconds.clamp(1, 3600).toInt()));
    while (!q.completed && !q.closed && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return {...queueSummary(q), if (!q.completed) 'note': 'Still running after timeout; poll transfer_status.'};
  }

  Map<String, Object?> entryJson(String key, {required bool folder, int? size, String? modified}) => {
        'path': key,
        'name': FileActions.nameOf(key),
        'type': folder ? 'folder' : 'file',
        if (!folder && size != null) 'size': size,
        if (!folder && modified != null && modified.isNotEmpty) 'modified': modified,
      };

  return [
    McpTool(
      name: 'get_status',
      title: 'Get Cumulus status',
      description: 'Shows which storage server Cumulus is connected to, the folder open in the UI, the current '
          'selection, upload/download progress, and whether delete is allowed. Call this first.',
      readOnly: true,
      inputSchema: _schema({}),
      handler: (_) async {
        final server = ref.read(activeServerProvider).valueOrNull;
        final data = ref.read(fileManagerProvider);
        return {
          'connected': server != null && ref.read(fileManagerProvider.notifier).isConnected,
          if (server != null)
            'server': {'id': server.id, 'name': server.name, 'protocol': ProtocolRegistry.infoFor(server.protocol).name},
          'current_folder': data.currentPrefix,
          'selected': data.selectedKeys.toList(),
          'uploads': queueSummary(ref.read(activeUploadQueueProvider)),
          'downloads': queueSummary(ref.read(activeDownloadQueueProvider)),
          'delete_allowed': allowDelete(),
        };
      },
    ),
    McpTool(
      name: 'list_servers',
      title: 'List saved servers',
      description: 'Lists the storage servers saved in Cumulus (no credentials are returned).',
      readOnly: true,
      inputSchema: _schema({}),
      handler: (_) async {
        final servers = await ref.read(serverListProvider.future);
        final activeId = ref.read(activeServerProvider).valueOrNull?.id;
        return [
          for (final s in servers)
            {
              'id': s.id,
              'name': s.name,
              'protocol': ProtocolRegistry.infoFor(s.protocol).name,
              'active': s.id == activeId,
            },
        ];
      },
    ),
    McpTool(
      name: 'switch_server',
      title: 'Switch server',
      description: 'Connects Cumulus to another saved server (see list_servers).',
      inputSchema: _schema({'server_id': _str}, required: ['server_id']),
      handler: (args) async {
        final id = requireString(args, 'server_id');
        final servers = await ref.read(serverListProvider.future);
        final server = servers.where((s) => s.id == id).firstOrNull;
        if (server == null) throw McpToolError('No saved server with id "$id"');
        await ref.read(activeServerProvider.notifier).connect(id);
        await ref.read(fileManagerProvider.notifier).connect(server);
        return {'connected_to': server.name};
      },
    ),
    McpTool(
      name: 'list_files',
      title: 'List files',
      description: 'Lists files and folders under a folder path ("" = root). Folder paths end with "/". '
          'Set recursive=true to list every file beneath the folder.',
      readOnly: true,
      inputSchema: _schema({
        'path': {'type': 'string', 'description': 'Folder path, e.g. "photos/2024". Defaults to the root.'},
        'recursive': {'type': 'boolean', 'default': false},
        'limit': {'type': 'integer', 'default': 1000, 'minimum': 1, 'maximum': 10000},
      }),
      handler: (args) async {
        final prefix = FileActions.normalizeFolderPrefix(args['path'] as String? ?? '');
        final recursive = args['recursive'] == true;
        final limit = (args['limit'] as num? ?? 1000).toInt().clamp(1, 10000);
        final c = client();
        final entries = <Map<String, Object?>>[];
        var truncated = false;
        String? token;
        do {
          final r = await c.listObjects(prefix: prefix, delimiter: recursive ? '' : '/', continuationToken: token);
          for (final f in r.folders) {
            entries.add(entryJson(f, folder: true));
          }
          for (final f in r.files) {
            if (f.key == prefix) continue; // the folder's own marker object
            entries.add(entryJson(f.key, folder: f.key.endsWith('/'), size: f.size, modified: f.lastModified));
          }
          token = r.isTruncated ? r.nextToken : null;
          if (entries.length >= limit) {
            truncated = token != null || entries.length > limit;
            break;
          }
        } while (token != null);
        return {
          'folder': prefix,
          'count': entries.length.clamp(0, limit),
          'truncated': truncated,
          'entries': entries.take(limit).toList(),
        };
      },
    ),
    McpTool(
      name: 'search_files',
      title: 'Search files',
      description: 'Finds files whose name contains the query (case-insensitive), searching recursively under a folder.',
      readOnly: true,
      inputSchema: _schema({
        'query': _str,
        'path': {'type': 'string', 'description': 'Folder to search in. Defaults to the root.'},
        'limit': {'type': 'integer', 'default': 200, 'minimum': 1, 'maximum': 5000},
      }, required: ['query']),
      handler: (args) async {
        final query = requireString(args, 'query').toLowerCase();
        final prefix = FileActions.normalizeFolderPrefix(args['path'] as String? ?? '');
        final limit = (args['limit'] as num? ?? 200).toInt().clamp(1, 5000);
        final c = client();
        final matches = <Map<String, Object?>>[];
        String? token;
        do {
          final r = await c.listObjects(prefix: prefix, delimiter: '', continuationToken: token);
          for (final f in r.files) {
            if (FileActions.nameOf(f.key).toLowerCase().contains(query)) {
              matches.add(entryJson(f.key, folder: f.key.endsWith('/'), size: f.size, modified: f.lastModified));
              if (matches.length >= limit) break;
            }
          }
          token = r.isTruncated && matches.length < limit ? r.nextToken : null;
        } while (token != null);
        return {'query': query, 'count': matches.length, 'matches': matches};
      },
    ),
    McpTool(
      name: 'open_folder',
      title: 'Open folder in Cumulus',
      description: 'Navigates the Cumulus window to a folder so the user can see it.',
      inputSchema: _schema({'path': _str}, required: ['path']),
      handler: (args) async {
        actions();
        final prefix = FileActions.normalizeFolderPrefix(args['path'] as String? ?? '');
        await ref.read(fileManagerProvider.notifier).loadFolder(prefix);
        return {'opened': prefix};
      },
    ),
    McpTool(
      name: 'create_folder',
      title: 'Create folder',
      description: 'Creates a folder, e.g. "projects/2025/reports". Parent folders are implied.',
      inputSchema: _schema({'path': _str}, required: ['path']),
      handler: (args) async {
        final prefix = FileActions.normalizeFolderPrefix(requireString(args, 'path'));
        final key = await actions().createFolder(FileActions.nameOf(prefix), parentPrefix: FileActions.parentOf(prefix));
        return {'created': key};
      },
    ),
    McpTool(
      name: 'rename',
      title: 'Rename file or folder',
      description: 'Renames a file or folder in place (same parent folder). new_name is a name, not a path.',
      inputSchema: _schema({'path': _str, 'new_name': _str}, required: ['path', 'new_name']),
      handler: (args) async {
        final key = await resolveKey(requireString(args, 'path'));
        final newName = requireString(args, 'new_name');
        if (newName.contains('/') || newName.contains('\\')) {
          throw McpToolError('new_name must not contain "/" — use move to change folders');
        }
        final newKey = await actions().rename(key, newName);
        return {'old_path': key, 'new_path': newKey};
      },
    ),
    for (final move in [true, false])
      McpTool(
        name: move ? 'move' : 'copy',
        title: move ? 'Move files' : 'Copy files',
        description: '${move ? 'Moves' : 'Copies'} files and/or folders into a destination folder. Existing '
            'destination files are skipped unless overwrite=true (which requires delete permission).',
        inputSchema: _schema({
          'paths': _strList,
          'destination': {'type': 'string', 'description': 'Destination folder path ("" = root).'},
          'overwrite': {'type': 'boolean', 'default': false},
        }, required: ['paths', 'destination']),
        handler: (args) async {
          final overwrite = args['overwrite'] == true;
          if (overwrite) requireDeletePermission('Overwriting');
          final keys = [for (final path in requireStringList(args, 'paths')) await resolveKey(path)];
          final dest = FileActions.normalizeFolderPrefix(args['destination'] as String? ?? '');
          final result = await actions().copyOrMove(keys, dest, move: move, overwrite: overwrite);
          return {
            'destination': dest,
            'succeeded': result.succeeded,
            'skipped_existing': result.skipped,
            'failed': result.failed,
          };
        },
      ),
    McpTool(
      name: 'delete',
      title: 'Delete files',
      description: 'Permanently deletes files and folders (folders recursively). Only works when the user has '
          'enabled delete in Cumulus MCP settings. Confirm with the user before calling.',
      destructive: true,
      inputSchema: _schema({'paths': _strList}, required: ['paths']),
      handler: (args) async {
        requireDeletePermission('Deleting');
        final keys = [for (final path in requireStringList(args, 'paths')) await resolveKey(path)];
        final count = await actions().delete(keys);
        return {'deleted_objects': count, 'paths': keys};
      },
    ),
    McpTool(
      name: 'upload',
      title: 'Upload local files',
      description: 'Uploads local files and/or whole folders from this computer into a storage folder. Uploads run '
          'in the Cumulus transfer panel; set wait=true to block until finished, otherwise poll transfer_status.',
      inputSchema: _schema({
        'local_paths': {..._strList, 'description': 'Absolute local file or folder paths.'},
        'destination': {
          'type': 'string',
          'description': 'Destination folder path. Defaults to the folder currently open in Cumulus.',
        },
        'wait': {'type': 'boolean', 'default': false},
        'timeout_seconds': {'type': 'integer', 'default': 300},
      }, required: ['local_paths']),
      handler: (args) async {
        final paths = requireStringList(args, 'local_paths');
        final missing = [
          for (final path in paths)
            if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) path,
        ];
        if (missing.isNotEmpty) throw McpToolError('Local path(s) not found: ${missing.join(', ')}');
        final dest = args.containsKey('destination') ? FileActions.normalizeFolderPrefix(args['destination'] as String? ?? '') : null;
        final batch = await actions().uploadPaths(paths, targetPrefix: dest);
        if (batch.fileCount == 0) throw McpToolError('No files found in the given paths');
        return {
          'queued_files': batch.fileCount,
          'total_bytes': batch.totalBytes,
          'destination': batch.targetPrefix,
          if (args['wait'] == true)
            'result': await waitFor(ref.read(activeUploadQueueProvider), args['timeout_seconds'] as num? ?? 300),
        };
      },
    ),
    McpTool(
      name: 'download',
      title: 'Download to this computer',
      description: 'Downloads files and/or folders to a local directory, keeping folder structure. Files already '
          'downloaded with the same size are skipped; partial files resume.',
      inputSchema: _schema({
        'paths': _strList,
        'local_dir': {'type': 'string', 'description': 'Absolute local directory (created if missing).'},
        'wait': {'type': 'boolean', 'default': false},
        'timeout_seconds': {'type': 'integer', 'default': 300},
      }, required: ['paths', 'local_dir']),
      handler: (args) async {
        final localDir = requireString(args, 'local_dir');
        if (!p.isAbsolute(localDir)) throw McpToolError('local_dir must be an absolute path');
        await Directory(localDir).create(recursive: true);
        final keys = [for (final path in requireStringList(args, 'paths')) await resolveKey(path)];
        // Keep each item's own name: a folder "a/b/" lands as <local_dir>/b/...
        var queued = 0;
        for (final key in keys) {
          queued += await actions().downloadKeys([key], destDir: localDir, basePrefix: FileActions.parentOf(key));
        }
        return {
          'queued_files': queued,
          'local_dir': localDir,
          if (queued == 0) 'note': 'Nothing to download (already up to date or empty).',
          if (args['wait'] == true && queued > 0)
            'result': await waitFor(ref.read(activeDownloadQueueProvider), args['timeout_seconds'] as num? ?? 300),
        };
      },
    ),
    McpTool(
      name: 'transfer_status',
      title: 'Transfer status',
      description: 'Progress of the current upload and download queues, including failures.',
      readOnly: true,
      inputSchema: _schema({}),
      handler: (_) async => {
        'uploads': queueSummary(ref.read(activeUploadQueueProvider)),
        'downloads': queueSummary(ref.read(activeDownloadQueueProvider)),
      },
    ),
    McpTool(
      name: 'get_public_url',
      title: 'Get public URLs',
      description: 'Returns the public (or custom-domain) URL for each path.',
      readOnly: true,
      inputSchema: _schema({'paths': _strList}, required: ['paths']),
      handler: (args) async {
        final a = actions();
        return {
          for (final path in requireStringList(args, 'paths'))
            FileActions.normalizeKey(path): a.publicUrl(FileActions.normalizeKey(path)),
        };
      },
    ),
    McpTool(
      name: 'read_text_file',
      title: 'Read text file',
      description: 'Reads a text file from storage and returns its content (UTF-8). Refuses files larger than max_bytes.',
      readOnly: true,
      inputSchema: _schema({
        'path': _str,
        'max_bytes': {'type': 'integer', 'default': 262144, 'maximum': 2097152},
      }, required: ['path']),
      handler: (args) async {
        final key = FileActions.normalizeKey(requireString(args, 'path'));
        final maxBytes = (args['max_bytes'] as num? ?? 262144).toInt().clamp(1, 2097152);
        final c = client();
        final ObjectMetadata meta;
        try {
          meta = await c.headObject(key);
        } catch (_) {
          throw McpToolError('Not found: $key');
        }
        if (meta.contentLength > maxBytes) {
          throw McpToolError('File is ${meta.contentLength} bytes, larger than max_bytes ($maxBytes)');
        }
        final bytes = await c.downloadBytes(key);
        return {'path': key, 'size': bytes.length, 'content_type': meta.contentType, 'content': utf8.decode(bytes, allowMalformed: true)};
      },
    ),
    McpTool(
      name: 'write_text_file',
      title: 'Write text file',
      description: 'Creates a text file in storage with the given content. Replacing an existing file requires '
          'overwrite=true and delete permission.',
      inputSchema: _schema({
        'path': _str,
        'content': _str,
        'overwrite': {'type': 'boolean', 'default': false},
      }, required: ['path', 'content']),
      handler: (args) async {
        final key = FileActions.normalizeKey(requireString(args, 'path'));
        if (key.endsWith('/')) throw McpToolError('path must be a file path, not a folder');
        final content = args['content'] as String? ?? '';
        final a = actions();
        var exists = false;
        try {
          await a.client.headObject(key);
          exists = true;
        } catch (_) {}
        if (exists) {
          if (args['overwrite'] != true) throw McpToolError('$key already exists; pass overwrite=true to replace it');
          requireDeletePermission('Overwriting');
        }
        final temp = File(p.join(Directory.systemTemp.path, 'cumulus_mcp_${DateTime.now().microsecondsSinceEpoch}'));
        try {
          await temp.writeAsString(content);
          await a.client.uploadFile(key, temp, TransferQueue.guessContentType(key));
        } finally {
          if (await temp.exists()) await temp.delete();
        }
        a.log('MCP wrote $key (${utf8.encode(content).length} bytes)');
        await ref.read(fileManagerProvider.notifier).refresh();
        return {'written': key, 'bytes': utf8.encode(content).length, 'replaced': exists};
      },
    ),
  ];
}
