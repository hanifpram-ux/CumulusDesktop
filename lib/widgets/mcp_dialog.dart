import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mcp/mcp_server.dart';
import '../theme/app_theme.dart';
import 'app_toast.dart';

/// Settings + setup instructions for the built-in MCP server.
class McpDialog extends ConsumerStatefulWidget {
  const McpDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog(context: context, builder: (_) => const McpDialog());

  @override
  ConsumerState<McpDialog> createState() => _McpDialogState();
}

enum _ClientTab { claudeCode, claudeDesktop, other }

class _McpDialogState extends ConsumerState<McpDialog> {
  late final TextEditingController _portController;
  bool _showToken = false;
  _ClientTab _tab = _ClientTab.claudeCode;

  @override
  void initState() {
    super.initState();
    _portController = TextEditingController(text: '${ref.read(mcpServerProvider).settings.port}');
  }

  @override
  void dispose() {
    _portController.dispose();
    super.dispose();
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    AppToast.show(context, '$what copied', type: ToastType.success);
  }

  Future<void> _applyPort() async {
    final port = int.tryParse(_portController.text.trim());
    if (port == null || port < 1024 || port > 65535) {
      AppToast.show(context, 'Port must be between 1024 and 65535', type: ToastType.error);
      return;
    }
    await ref.read(mcpServerProvider.notifier).setPort(port);
  }

  String _snippet(McpServerState s) {
    final url = s.settings.endpoint;
    final token = s.settings.token;
    switch (_tab) {
      case _ClientTab.claudeCode:
        return 'claude mcp add --transport http cumulus $url --header "Authorization: Bearer $token"';
      case _ClientTab.claudeDesktop:
        return const JsonEncoder.withIndent('  ').convert({
          'mcpServers': {
            'cumulus': {
              'command': 'npx',
              'args': ['-y', 'mcp-remote', url, '--header', r'Authorization:${CUMULUS_AUTH}'],
              'env': {'CUMULUS_AUTH': 'Bearer $token'},
            },
          },
        });
      case _ClientTab.other:
        return 'Transport: Streamable HTTP\nURL: $url\nHeader: Authorization: Bearer $token';
    }
  }

  String get _snippetHint => switch (_tab) {
        _ClientTab.claudeCode => 'Run this once in a terminal:',
        _ClientTab.claudeDesktop => 'Add to claude_desktop_config.json (Settings → Developer → Edit Config), then restart Claude Desktop. Requires Node.js.',
        _ClientTab.other => 'Use these values in any MCP client that supports HTTP servers:',
      };

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(mcpServerProvider);
    final notifier = ref.read(mcpServerProvider.notifier);
    final settings = s.settings;

    return Dialog(
      backgroundColor: AppColors.popover,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.hub_outlined, size: 20),
                  const SizedBox(width: 10),
                  Text('MCP Server', style: Theme.of(context).textTheme.titleMedium),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 18),
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Close',
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Let AI assistants (Claude Code, Claude Desktop or any MCP client) browse, search, upload, download, '
                'rename and organize files on the server connected in Cumulus. Everything they do shows up live in '
                'the transfer panel and activity log.',
                style: TextStyle(fontSize: 12.5, color: AppColors.mutedForeground, height: 1.5),
              ),
              const SizedBox(height: 18),
              _Card(
                child: Column(
                  children: [
                    _SwitchRow(
                      title: 'Enable MCP server',
                      subtitle: 'Starts automatically with Cumulus. Only reachable from this computer.',
                      value: settings.enabled,
                      onChanged: notifier.setEnabled,
                    ),
                    const SizedBox(height: 10),
                    _StatusLine(state: s),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 80, child: Text('Port', style: TextStyle(fontSize: 12.5))),
                        SizedBox(
                          width: 110,
                          height: 32,
                          child: TextField(
                            controller: _portController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            style: const TextStyle(fontSize: 13),
                            decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                            onSubmitted: (_) => _applyPort(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(onPressed: _applyPort, child: const Text('Apply')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const SizedBox(width: 80, child: Text('Token', style: TextStyle(fontSize: 12.5))),
                        Expanded(
                          child: Container(
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            alignment: Alignment.centerLeft,
                            decoration: BoxDecoration(
                              color: AppColors.input,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: SelectableText(
                              _showToken ? settings.token : '•' * 24,
                              style: const TextStyle(fontSize: 12, fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'monospace']),
                              maxLines: 1,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => setState(() => _showToken = !_showToken),
                          icon: Icon(_showToken ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 16),
                          tooltip: _showToken ? 'Hide' : 'Show',
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          onPressed: () => _copy(settings.token, 'Token'),
                          icon: const Icon(Icons.copy, size: 15),
                          tooltip: 'Copy token',
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          onPressed: () async {
                            await notifier.regenerateToken();
                            if (context.mounted) {
                              AppToast.show(context, 'New token generated — update your MCP clients');
                            }
                          },
                          icon: const Icon(Icons.refresh, size: 16),
                          tooltip: 'Generate new token (disconnects existing clients)',
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                child: _SwitchRow(
                  title: 'Allow delete & overwrite',
                  subtitle: settings.allowDelete
                      ? 'AI clients can permanently delete files and replace existing ones.'
                      : 'Off: AI clients can add, copy, move and rename, but never delete or overwrite.',
                  value: settings.allowDelete,
                  danger: true,
                  onChanged: notifier.setAllowDelete,
                ),
              ),
              const SizedBox(height: 18),
              const Text('Connect a client', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final tab in _ClientTab.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(switch (tab) {
                          _ClientTab.claudeCode => 'Claude Code',
                          _ClientTab.claudeDesktop => 'Claude Desktop',
                          _ClientTab.other => 'Other clients',
                        }),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          color: _tab == tab ? AppColors.primaryForeground : AppColors.foreground,
                        ),
                        selected: _tab == tab,
                        showCheckmark: false,
                        selectedColor: AppColors.primary,
                        backgroundColor: AppColors.secondary,
                        side: const BorderSide(color: AppColors.border),
                        onSelected: (_) => setState(() => _tab = tab),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(_snippetHint, style: const TextStyle(fontSize: 12, color: AppColors.mutedForeground)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: SelectableText(
                        _snippet(s),
                        style: const TextStyle(fontSize: 11.5, fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'monospace'], height: 1.5),
                      ),
                    ),
                    IconButton(
                      onPressed: () => _copy(_snippet(s), 'Configuration'),
                      icon: const Icon(Icons.copy, size: 15),
                      tooltip: 'Copy',
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Available tools: get_status · list_servers · switch_server · list_files · search_files · open_folder · '
                'create_folder · rename · move · copy · delete · upload · download · transfer_status · get_public_url · '
                'read_text_file · write_text_file',
                style: TextStyle(fontSize: 11.5, color: AppColors.mutedForeground, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.danger = false,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
              const SizedBox(height: 2),
              Text(subtitle, style: const TextStyle(fontSize: 12, color: AppColors.mutedForeground)),
            ],
          ),
        ),
        Switch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: danger ? AppColors.destructive : AppColors.success,
          activeThumbColor: AppColors.foreground,
        ),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.state});
  final McpServerState state;

  @override
  Widget build(BuildContext context) {
    final Color color;
    final String text;
    if (state.error != null) {
      color = AppColors.destructive;
      text = state.error!;
    } else if (state.running) {
      color = AppColors.success;
      text = 'Running at ${state.settings.endpoint}'
          '${state.lastClient != null ? ' · last client: ${state.lastClient}' : ''}'
          '${state.callCount > 0 ? ' · ${state.callCount} tool call(s)' : ''}';
    } else {
      color = AppColors.mutedForeground;
      text = 'Stopped';
    }
    return Row(
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: color))),
      ],
    );
  }
}
