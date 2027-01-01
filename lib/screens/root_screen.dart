import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../servers/server_providers.dart';
import '../state/file_manager_state.dart';
import '../theme/app_theme.dart';
import 'file_browser_screen.dart';
import 'setup_screen.dart';

/// Switches between the setup/connect screen and the main file browser based
/// on whether a server is currently active, mirroring manager.js's
/// showSetup()/showApp() page toggling.
class RootScreen extends ConsumerWidget {
  const RootScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeServerAsync = ref.watch(activeServerProvider);

    return activeServerAsync.when(
      loading: () => const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => const SetupScreen(),
      data: (server) {
        if (server == null) return const SetupScreen();

        // Kick off (or re-kick, harmlessly idempotent per active server id)
        // the file manager connection once we know which server is active.
        return _ConnectedGate(serverId: server.id);
      },
    );
  }
}

class _ConnectedGate extends ConsumerStatefulWidget {
  const _ConnectedGate({required this.serverId});

  final String serverId;

  @override
  ConsumerState<_ConnectedGate> createState() => _ConnectedGateState();
}

class _ConnectedGateState extends ConsumerState<_ConnectedGate> {
  String? _connectedFor;

  @override
  void didUpdateWidget(covariant _ConnectedGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.serverId != widget.serverId) {
      _connectedFor = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_connectedFor != widget.serverId) {
      _connectedFor = widget.serverId;
      final server = ref.read(activeServerProvider).value!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(fileManagerProvider.notifier).connect(server);
      });
    }
    return const FileBrowserScreen();
  }
}
