import 'package:flutter/material.dart';

import '../servers/protocol_info.dart';
import '../servers/server_config.dart';
import '../theme/app_theme.dart';

/// Top bar: server switcher on the left, a command-search box in the middle
/// (the fastest way to reach any feature), and MCP status / settings /
/// disconnect on the right.
class AppHeader extends StatelessWidget {
  const AppHeader({
    super.key,
    required this.activeServer,
    required this.servers,
    required this.onSwitchServer,
    required this.onSettings,
    required this.onDisconnect,
    required this.onOpenPalette,
    required this.onOpenMcp,
    required this.mcpRunning,
    required this.mcpError,
  });

  final ServerConfig activeServer;
  final List<ServerConfig> servers;
  final ValueChanged<String> onSwitchServer;
  final VoidCallback onSettings;
  final VoidCallback onDisconnect;
  final VoidCallback onOpenPalette;
  final VoidCallback onOpenMcp;
  final bool mcpRunning;
  final bool mcpError;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          _ServerSwitcher(
            activeServer: activeServer,
            servers: servers,
            onSwitchServer: onSwitchServer,
            onSettings: onSettings,
            onDisconnect: onDisconnect,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.center,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: _CommandSearchBox(onTap: onOpenPalette),
              ),
            ),
          ),
          const SizedBox(width: 12),
          _McpChip(running: mcpRunning, error: mcpError, onTap: onOpenMcp),
          const SizedBox(width: 6),
          _HeaderIconButton(onPressed: onSettings, icon: Icons.settings_outlined, tooltip: 'Server settings'),
          const SizedBox(width: 2),
          _HeaderIconButton(
            onPressed: onDisconnect,
            icon: Icons.power_settings_new,
            tooltip: 'Disconnect',
            color: AppColors.destructive,
            hoverColor: AppColors.destructive.withValues(alpha: 0.12),
          ),
        ],
      ),
    );
  }
}

class _ServerSwitcher extends StatelessWidget {
  const _ServerSwitcher({
    required this.activeServer,
    required this.servers,
    required this.onSwitchServer,
    required this.onSettings,
    required this.onDisconnect,
  });

  final ServerConfig activeServer;
  final List<ServerConfig> servers;
  final ValueChanged<String> onSwitchServer;
  final VoidCallback onSettings;
  final VoidCallback onDisconnect;

  static String _subtitle(ServerConfig s) {
    final bucket = s.field('bucket');
    return bucket.isNotEmpty ? bucket : s.field('serverUrl');
  }

  @override
  Widget build(BuildContext context) {
    final info = ProtocolRegistry.infoFor(activeServer.protocol);
    return PopupMenuButton<String>(
      tooltip: 'Switch server',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 4),
      onSelected: (value) {
        if (value == '__settings') {
          onSettings();
        } else if (value == '__disconnect') {
          onDisconnect();
        } else if (value != activeServer.id) {
          onSwitchServer(value);
        }
      },
      itemBuilder: (context) => [
        for (final s in servers)
          PopupMenuItem<String>(
            value: s.id,
            height: 44,
            child: Row(
              children: [
                _ProtocolBadge(info: ProtocolRegistry.infoFor(s.protocol), size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.name, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                      Text(
                        '${ProtocolRegistry.infoFor(s.protocol).name} · ${_subtitle(s)}',
                        style: const TextStyle(fontSize: 11, color: AppColors.mutedForeground),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (s.id == activeServer.id) const Icon(Icons.check, size: 16, color: AppColors.success),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: '__settings',
          height: 36,
          child: Row(children: [
            Icon(Icons.settings_outlined, size: 15),
            SizedBox(width: 10),
            Text('Server settings', style: TextStyle(fontSize: 12.5)),
          ]),
        ),
        const PopupMenuItem<String>(
          value: '__disconnect',
          height: 36,
          child: Row(children: [
            Icon(Icons.power_settings_new, size: 15, color: AppColors.destructive),
            SizedBox(width: 10),
            Text('Disconnect / add server', style: TextStyle(fontSize: 12.5, color: AppColors.destructive)),
          ]),
        ),
      ],
      child: Container(
        height: 34,
        padding: const EdgeInsets.only(left: 6, right: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ProtocolBadge(info: info, size: 22),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activeServer.name,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.2),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${info.name} · ${_subtitle(activeServer)}',
                    style: const TextStyle(fontSize: 10.5, color: AppColors.mutedForeground, height: 1.2),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.unfold_more, size: 15, color: AppColors.mutedForeground),
          ],
        ),
      ),
    );
  }
}

class _ProtocolBadge extends StatelessWidget {
  const _ProtocolBadge({required this.info, required this.size});
  final ProtocolInfo info;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: info.iconColor, borderRadius: BorderRadius.circular(AppRadius.sm)),
      child: Text(info.iconLabel, style: const TextStyle(color: Colors.white, fontSize: 8.5, fontWeight: FontWeight.w700)),
    );
  }
}

class _CommandSearchBox extends StatelessWidget {
  const _CommandSearchBox({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.secondary.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        hoverColor: AppColors.secondary,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              const Icon(Icons.search, size: 16, color: AppColors.mutedForeground),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Search commands & folders…',
                  style: TextStyle(fontSize: 12.5, color: AppColors.mutedForeground),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: AppColors.divider),
                ),
                child: const Text('Ctrl K', style: TextStyle(fontSize: 10.5, color: AppColors.mutedForeground)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _McpChip extends StatelessWidget {
  const _McpChip({required this.running, required this.error, required this.onTap});
  final bool running;
  final bool error;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = error ? AppColors.destructive : (running ? AppColors.success : AppColors.mutedForeground);
    return Tooltip(
      message: error
          ? 'MCP server failed to start — click for details'
          : running
              ? 'MCP server running — AI assistants can use Cumulus'
              : 'MCP server off — click to connect AI assistants',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: running ? color.withValues(alpha: 0.5) : AppColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Text(
                  running ? 'MCP' : 'MCP off',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: running ? AppColors.foreground : AppColors.mutedForeground),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Header icon button with an explicit hover background so it reads as a
/// distinct clickable control next to the native title bar.
class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.onPressed,
    required this.icon,
    required this.tooltip,
    this.color,
    this.hoverColor,
  });

  final VoidCallback onPressed;
  final IconData icon;
  final String tooltip;
  final Color? color;
  final Color? hoverColor;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          hoverColor: hoverColor ?? AppColors.secondary,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(icon, size: 16, color: color ?? AppColors.foreground),
          ),
        ),
      ),
    );
  }
}
