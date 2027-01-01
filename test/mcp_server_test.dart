import 'dart:convert';
import 'dart:io';

import 'package:cumulus_desktop/mcp/mcp_server.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ProviderContainer container;
  late int port;
  const token = 'test-token';

  setUp(() async {
    // Grab a free port, then hand it to the MCP server.
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = probe.port;
    await probe.close();

    SharedPreferences.setMockInitialValues({
      'cumulus_mcp_enabled': true,
      'cumulus_mcp_port': port,
      'cumulus_mcp_token': token,
    });
    container = ProviderContainer();
    await container.read(mcpServerProvider.notifier).init();
  });

  tearDown(() async {
    await container.read(mcpServerProvider.notifier).stop();
    container.dispose();
  });

  Future<(int status, Object? body)> post(Object? message, {String? auth = token, String? origin}) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('http://127.0.0.1:$port/mcp'));
      req.headers.contentType = ContentType.json;
      if (auth != null) req.headers.set('authorization', 'Bearer $auth');
      if (origin != null) req.headers.set('origin', origin);
      req.write(jsonEncode(message));
      final res = await req.close();
      final text = await utf8.decodeStream(res);
      return (res.statusCode, text.isEmpty ? null : jsonDecode(text));
    } finally {
      client.close();
    }
  }

  Map<String, Object?> call(int id, String method, [Map<String, Object?>? params]) =>
      {'jsonrpc': '2.0', 'id': id, 'method': method, 'params': ?params};

  test('server starts from persisted settings', () {
    final state = container.read(mcpServerProvider);
    expect(state.running, isTrue);
    expect(state.settings.endpoint, 'http://127.0.0.1:$port/mcp');
  });

  test('rejects requests without the bearer token', () async {
    final (status, _) = await post(call(1, 'ping'), auth: 'wrong');
    expect(status, 401);
  });

  test('rejects non-local browser origins', () async {
    final (status, _) = await post(call(1, 'ping'), origin: 'https://evil.example');
    expect(status, 403);
  });

  test('initialize negotiates the protocol version', () async {
    final (status, body) = await post(call(1, 'initialize', {
      'protocolVersion': '2025-03-26',
      'capabilities': {},
      'clientInfo': {'name': 'test-client', 'version': '1'},
    }));
    expect(status, 200);
    final result = (body as Map)['result'] as Map;
    expect(result['protocolVersion'], '2025-03-26');
    expect((result['serverInfo'] as Map)['name'], 'cumulus');
    expect((result['capabilities'] as Map).containsKey('tools'), isTrue);
    expect(container.read(mcpServerProvider).lastClient, 'test-client');
  });

  test('notifications get 202 with no body', () async {
    final (status, body) = await post({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    expect(status, 202);
    expect(body, isNull);
  });

  test('tools/list exposes the file tools with annotations', () async {
    final (_, body) = await post(call(2, 'tools/list'));
    final tools = ((body as Map)['result'] as Map)['tools'] as List;
    final names = tools.map((t) => (t as Map)['name']).toSet();
    expect(names, containsAll(['get_status', 'list_files', 'upload', 'download', 'rename', 'delete', 'move', 'copy']));
    final delete = tools.cast<Map>().firstWhere((t) => t['name'] == 'delete');
    expect((delete['annotations'] as Map)['destructiveHint'], isTrue);
    expect((delete['inputSchema'] as Map)['type'], 'object');
  });

  test('tool errors come back as isError results, not protocol errors', () async {
    final (_, body) = await post(call(3, 'tools/call', {'name': 'list_files', 'arguments': {}}));
    final result = (body as Map)['result'] as Map;
    expect(result['isError'], isTrue);
    expect(((result['content'] as List).first as Map)['text'], contains('not connected'));
  });

  test('delete is refused unless the user allowed it', () async {
    final (_, body) = await post(call(4, 'tools/call', {
      'name': 'delete',
      'arguments': {'paths': ['a.txt']},
    }));
    final result = (body as Map)['result'] as Map;
    expect(result['isError'], isTrue);
    expect(((result['content'] as List).first as Map)['text'], contains('disabled'));
  });

  test('get_status works while disconnected', () async {
    final (_, body) = await post(call(5, 'tools/call', {'name': 'get_status', 'arguments': {}}));
    final result = (body as Map)['result'] as Map;
    expect(result['isError'], isFalse);
    final status = jsonDecode(((result['content'] as List).first as Map)['text'] as String) as Map;
    expect(status['connected'], isFalse);
    expect(status['delete_allowed'], isFalse);
  });

  test('unknown methods return a JSON-RPC error', () async {
    final (_, body) = await post(call(6, 'resources/list'));
    expect(((body as Map)['error'] as Map)['code'], -32601);
  });
}
