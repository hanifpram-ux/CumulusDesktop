import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/activity_log_state.dart';
import 'mcp_settings.dart';
import 'mcp_tools.dart';

const _supportedProtocolVersions = ['2025-06-18', '2025-03-26', '2024-11-05'];

class McpServerState {
  const McpServerState({
    this.settings = const McpSettings(),
    this.loaded = false,
    this.running = false,
    this.error,
    this.lastClient,
    this.callCount = 0,
  });

  final McpSettings settings;
  final bool loaded;
  final bool running;
  final String? error;

  /// clientInfo.name from the most recent `initialize`, e.g. "claude-code".
  final String? lastClient;
  final int callCount;

  McpServerState copyWith({
    McpSettings? settings,
    bool? loaded,
    bool? running,
    Object? error = _unset,
    String? lastClient,
    int? callCount,
  }) =>
      McpServerState(
        settings: settings ?? this.settings,
        loaded: loaded ?? this.loaded,
        running: running ?? this.running,
        error: identical(error, _unset) ? this.error : error as String?,
        lastClient: lastClient ?? this.lastClient,
        callCount: callCount ?? this.callCount,
      );
}

const _unset = Object();

/// Built-in Model Context Protocol server using the Streamable HTTP
/// transport (JSON responses, no SSE stream), so MCP clients such as Claude
/// Code or Claude Desktop can browse and manage the storage server Cumulus is
/// connected to.
///
/// Security: binds to 127.0.0.1 only, requires a bearer token, and rejects
/// browser requests from non-local origins (DNS-rebinding protection, as the
/// MCP spec requires for local servers).
class McpServerNotifier extends Notifier<McpServerState> {
  HttpServer? _server;
  late final List<McpTool> _tools = buildMcpTools(ref, allowDelete: () => state.settings.allowDelete);

  @override
  McpServerState build() {
    ref.onDispose(() => _server?.close(force: true));
    return const McpServerState();
  }

  /// Loads persisted settings and starts the server if it was left enabled.
  Future<void> init() async {
    if (state.loaded) return;
    final settings = await McpSettings.load();
    state = state.copyWith(settings: settings, loaded: true);
    if (settings.enabled) await start();
  }

  Future<void> _updateSettings(McpSettings settings) async {
    state = state.copyWith(settings: settings);
    await settings.save();
  }

  Future<void> setEnabled(bool enabled) async {
    await _updateSettings(state.settings.copyWith(enabled: enabled));
    if (enabled) {
      await start();
    } else {
      await stop();
    }
  }

  Future<void> setAllowDelete(bool allow) => _updateSettings(state.settings.copyWith(allowDelete: allow));

  Future<void> setPort(int port) async {
    if (port == state.settings.port) return;
    await _updateSettings(state.settings.copyWith(port: port));
    if (state.running) {
      await stop();
      await start();
    }
  }

  Future<void> regenerateToken() => _updateSettings(state.settings.copyWith(token: McpSettings.generateToken()));

  Future<void> start() async {
    await stop();
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, state.settings.port);
      _server = server;
      server.listen(_handle, onError: (Object e) => _log('MCP server error: $e', LogLevel.error));
      state = state.copyWith(running: true, error: null);
      _log('MCP server listening on ${state.settings.endpoint}', LogLevel.success);
    } catch (e) {
      state = state.copyWith(running: false, error: 'Could not listen on port ${state.settings.port}: $e');
      _log('MCP server failed to start: $e', LogLevel.error);
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
      _log('MCP server stopped');
    }
    state = state.copyWith(running: false);
  }

  void _log(String message, [LogLevel level = LogLevel.info]) {
    ref.read(activityLogProvider.notifier).log(message, level);
  }

  // ---------------------------------------------------------------------------
  // HTTP transport
  // ---------------------------------------------------------------------------

  static bool _isLocalOrigin(String origin) {
    final host = Uri.tryParse(origin)?.host ?? '';
    return host == 'localhost' || host == '127.0.0.1' || host == '::1' || host == '[::1]';
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final origin = req.headers.value('origin');
      if (origin != null && !_isLocalOrigin(origin)) {
        return _sendJson(res, HttpStatus.forbidden, _error(null, -32000, 'Origin not allowed'));
      }
      final path = req.uri.path;
      if (path != '/mcp' && path != '/mcp/') {
        return _sendJson(res, HttpStatus.notFound, {'error': 'Not found. The MCP endpoint is /mcp'});
      }
      if (req.headers.value('authorization') != 'Bearer ${state.settings.token}') {
        return _sendJson(res, HttpStatus.unauthorized, _error(null, -32001, 'Missing or invalid bearer token'));
      }
      if (req.method != 'POST') {
        // No server-initiated SSE stream and no sessions to terminate.
        res.headers.set(HttpHeaders.allowHeader, 'POST');
        return _sendJson(res, HttpStatus.methodNotAllowed, _error(null, -32000, 'Method not allowed'));
      }

      final body = await utf8.decodeStream(req);
      final Object? message;
      try {
        message = jsonDecode(body);
      } catch (_) {
        return _sendJson(res, HttpStatus.badRequest, _error(null, -32700, 'Parse error'));
      }

      if (message is List) {
        final responses = <Object?>[];
        for (final m in message) {
          final r = await _dispatch(m);
          if (r != null) responses.add(r);
        }
        if (responses.isEmpty) return _sendEmpty(res, HttpStatus.accepted);
        return _sendJson(res, HttpStatus.ok, responses);
      }

      final response = await _dispatch(message);
      if (response == null) return _sendEmpty(res, HttpStatus.accepted);
      return _sendJson(res, HttpStatus.ok, response);
    } catch (e) {
      try {
        await _sendJson(res, HttpStatus.internalServerError, _error(null, -32603, 'Internal error: $e'));
      } catch (_) {
        // Connection already gone.
      }
    }
  }

  Future<void> _sendJson(HttpResponse res, int status, Object? body) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }

  Future<void> _sendEmpty(HttpResponse res, int status) async {
    res.statusCode = status;
    await res.close();
  }

  // ---------------------------------------------------------------------------
  // JSON-RPC
  // ---------------------------------------------------------------------------

  static Map<String, Object?> _error(Object? id, int code, String message) => {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': code, 'message': message},
      };

  static Map<String, Object?> _result(Object? id, Object? result) => {'jsonrpc': '2.0', 'id': id, 'result': result};

  /// Handles one JSON-RPC message. Returns null for notifications and for
  /// responses sent by the client, which get a bare 202.
  Future<Map<String, Object?>?> _dispatch(Object? message) async {
    if (message is! Map) return _error(null, -32600, 'Invalid request');
    final id = message['id'];
    final method = message['method'];
    if (method is! String) return null; // a client response; nothing to do
    final isNotification = !message.containsKey('id');
    final params = message['params'] is Map ? Map<String, dynamic>.from(message['params'] as Map) : <String, dynamic>{};

    switch (method) {
      case 'initialize':
        final requested = params['protocolVersion'] as String?;
        final clientName = (params['clientInfo'] as Map?)?['name'] as String?;
        state = state.copyWith(lastClient: clientName ?? 'unknown client');
        _log('MCP client connected: ${clientName ?? 'unknown'}');
        return _result(id, {
          'protocolVersion':
              _supportedProtocolVersions.contains(requested) ? requested : _supportedProtocolVersions.first,
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': 'cumulus', 'title': 'Cumulus Desktop', 'version': '1.1.1'},
          'instructions': 'Cumulus is a desktop file manager for S3-compatible, WebDAV, SFTP and FTP storage. These tools act on '
              'the server currently connected in the Cumulus window. Paths are relative to the bucket root; folder '
              'paths end with "/". Call get_status first. Uploads/downloads run in the background — poll '
              'transfer_status or pass wait=true. Deleting and overwriting are only possible if the user enabled '
              'them in Cumulus.',
        });
      case 'ping':
        return isNotification ? null : _result(id, {});
      case 'tools/list':
        return _result(id, {'tools': _tools.map((t) => t.toJson()).toList()});
      case 'tools/call':
        return _result(id, await _callTool(params));
      default:
        if (isNotification) return null; // e.g. notifications/initialized, notifications/cancelled
        return _error(id, -32601, 'Method not found: $method');
    }
  }

  Future<Map<String, Object?>> _callTool(Map<String, dynamic> params) async {
    final name = params['name'] as String?;
    final tool = _tools.where((t) => t.name == name).firstOrNull;
    if (tool == null) {
      return {
        'content': [
          {'type': 'text', 'text': 'Unknown tool: $name'},
        ],
        'isError': true,
      };
    }
    final args = params['arguments'] is Map ? Map<String, dynamic>.from(params['arguments'] as Map) : <String, dynamic>{};
    state = state.copyWith(callCount: state.callCount + 1);
    if (!tool.readOnly) _log('MCP → ${tool.name}');
    try {
      final result = await tool.handler(args);
      return {
        'content': [
          {'type': 'text', 'text': const JsonEncoder.withIndent('  ').convert(result)},
        ],
        'isError': false,
      };
    } catch (e) {
      final message = e is McpToolError ? e.message : 'Error: $e';
      _log('MCP ${tool.name} failed: $message', LogLevel.warning);
      return {
        'content': [
          {'type': 'text', 'text': message},
        ],
        'isError': true,
      };
    }
  }
}

final mcpServerProvider = NotifierProvider<McpServerNotifier, McpServerState>(McpServerNotifier.new);
