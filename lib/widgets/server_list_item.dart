import 'package:flutter/material.dart';

import '../servers/protocol_info.dart';
import '../servers/server_config.dart';
import '../theme/app_theme.dart';

class ServerListItem extends StatelessWidget {
  const ServerListItem({
    super.key,
    required this.server,
    required this.onConnect,
    required this.onEdit,
    required this.onDelete,
  });

  final ServerConfig server;
  final VoidCallback onConnect;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final info = ProtocolRegistry.infoFor(server.protocol);
    final bucket = server.field('bucket');
    final host = server.field('serverUrl') + server.field('host');
    final detailParts = [
      info.name,
      if (bucket.isNotEmpty) bucket,
      if (host.isNotEmpty) host,
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: info.iconColor,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              info.iconLabel,
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  server.name.isNotEmpty ? server.name : 'Unnamed',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  detailParts.join(' • '),
                  style: const TextStyle(fontSize: 11.5, color: AppColors.mutedForeground),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _SmallButton(label: 'Connect', primary: true, onTap: onConnect),
          const SizedBox(width: 6),
          _SmallButton(label: 'Edit', onTap: onEdit),
          const SizedBox(width: 6),
          IconButton(
            onPressed: onDelete,
            icon: const Icon(Icons.close, size: 16, color: AppColors.destructive),
            tooltip: 'Delete',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.label, required this.onTap, this.primary = false});

  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSizes.smallControlHeight,
      child: Material(
        color: primary ? AppColors.primary : AppColors.secondary,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: primary ? AppColors.primaryForeground : AppColors.foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
