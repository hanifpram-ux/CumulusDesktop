import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'server_config.dart';
import 'server_repository.dart';

final serverRepositoryProvider = Provider<ServerRepository>((ref) {
  return ServerRepository();
});

class ServerListNotifier extends AsyncNotifier<List<ServerConfig>> {
  @override
  Future<List<ServerConfig>> build() {
    return ref.read(serverRepositoryProvider).loadServers();
  }

  Future<ServerConfig> addServer(ServerConfig server) async {
    final repo = ref.read(serverRepositoryProvider);
    final added = await repo.addServer(server);
    state = AsyncData(await repo.loadServers());
    return added;
  }

  Future<void> updateServer(ServerConfig server) async {
    final repo = ref.read(serverRepositoryProvider);
    await repo.updateServer(server.id, server);
    state = AsyncData(await repo.loadServers());
  }

  Future<void> deleteServer(String id) async {
    final repo = ref.read(serverRepositoryProvider);
    await repo.deleteServer(id);
    state = AsyncData(await repo.loadServers());
    ref.invalidate(activeServerIdProvider);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = AsyncData(await ref.read(serverRepositoryProvider).loadServers());
  }
}

final serverListProvider = AsyncNotifierProvider<ServerListNotifier, List<ServerConfig>>(
  ServerListNotifier.new,
);

final activeServerIdProvider = FutureProvider<String?>((ref) {
  return ref.read(serverRepositoryProvider).getActiveServerId();
});

class ActiveServerNotifier extends AsyncNotifier<ServerConfig?> {
  @override
  Future<ServerConfig?> build() {
    return ref.read(serverRepositoryProvider).getActiveServer();
  }

  Future<void> connect(String serverId) async {
    final repo = ref.read(serverRepositoryProvider);
    await repo.setActiveServer(serverId);
    state = AsyncData(await repo.getServer(serverId));
    ref.invalidate(activeServerIdProvider);
  }

  Future<void> disconnect() async {
    final repo = ref.read(serverRepositoryProvider);
    await repo.setActiveServer(null);
    state = const AsyncData(null);
    ref.invalidate(activeServerIdProvider);
  }
}

final activeServerProvider = AsyncNotifierProvider<ActiveServerNotifier, ServerConfig?>(
  ActiveServerNotifier.new,
);
