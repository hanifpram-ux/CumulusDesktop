import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../servers/server_config.dart';
import '../servers/server_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/app_button.dart';
import '../widgets/server_list_item.dart';
import 'server_form_screen.dart';

/// Setup / connect screen. Mirrors manager.html's #setup-page: a saved-server
/// list with Connect/Edit/Delete, or the add/edit form when no servers exist
/// yet or "+ New Server" was pressed.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  bool _showForm = false;
  ServerConfig? _editing;

  void _openNewServerForm() {
    setState(() {
      _editing = null;
      _showForm = true;
    });
  }

  void _openEditForm(ServerConfig server) {
    setState(() {
      _editing = server;
      _showForm = true;
    });
  }

  Future<void> _connect(String serverId) async {
    await ref.read(activeServerProvider.notifier).connect(serverId);
    if (mounted) setState(() => _showForm = false);
  }

  Future<void> _delete(String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.popover,
        title: const Text('Delete this server?'),
        content: const Text('This cannot be undone.', style: TextStyle(color: AppColors.mutedForeground)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: AppColors.destructive)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(serverListProvider.notifier).deleteServer(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final serversAsync = ref.watch(serverListProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.foreground,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: const Text('☁️', style: TextStyle(fontSize: 15)),
                    ),
                    const SizedBox(width: 10),
                    Text('Cumulus', style: Theme.of(context).textTheme.titleLarge),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Connect to your cloud storage',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.mutedForeground, fontSize: 13),
                ),
                const SizedBox(height: 28),
                serversAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (err, _) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text('Failed to load servers: $err', style: const TextStyle(color: AppColors.destructive)),
                  ),
                  data: (servers) {
                    final showForm = _showForm || servers.isEmpty;
                    if (showForm) {
                      return ServerFormScreen(
                        existing: _editing,
                        onDone: _connect,
                        onCancel: servers.isEmpty
                            ? () {}
                            : () => setState(() => _showForm = false),
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Saved Servers', style: Theme.of(context).textTheme.titleMedium),
                            AppButton(
                              label: '+ New Server',
                              variant: AppButtonVariant.primary,
                              onPressed: _openNewServerForm,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        for (final server in servers)
                          ServerListItem(
                            server: server,
                            onConnect: () => _connect(server.id),
                            onEdit: () => _openEditForm(server),
                            onDelete: () => _delete(server.id),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
