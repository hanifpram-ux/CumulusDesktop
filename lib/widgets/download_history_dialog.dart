import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_theme.dart';
import '../transfers/download_history.dart';
import '../transfers/download_history_providers.dart';
import 'format_utils.dart';

/// Cross-session download record: what TransferPanel is for the current
/// session's live queue, this is for everything downloaded (or half
/// downloaded) across every session — including files an app close or crash
/// interrupted, which show up here as "Incomplete" with a Resume button.
class DownloadHistoryDialog extends ConsumerWidget {
  const DownloadHistoryDialog({
    super.key,
    required this.onResume,
    required this.onReplace,
    required this.onClone,
  });

  final void Function(DownloadHistoryEntry entry) onResume;
  final void Function(DownloadHistoryEntry entry) onReplace;
  final void Function(DownloadHistoryEntry entry) onClone;

  static Future<void> show(
    BuildContext context, {
    required void Function(DownloadHistoryEntry entry) onResume,
    required void Function(DownloadHistoryEntry entry) onReplace,
    required void Function(DownloadHistoryEntry entry) onClone,
  }) {
    return showDialog(
      context: context,
      builder: (context) => DownloadHistoryDialog(onResume: onResume, onReplace: onReplace, onClone: onClone),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyAsync = ref.watch(downloadHistoryProvider);

    return Dialog(
      backgroundColor: AppColors.popover,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: SizedBox(
        width: 620,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  const Text('Download History', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  TextButton(
                    onPressed: () => ref.read(downloadHistoryProvider.notifier).clearCompleted(),
                    child: const Text('Clear Completed', style: TextStyle(fontSize: 12)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: historyAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error: $e', style: const TextStyle(color: AppColors.destructive))),
                data: (entries) {
                  if (entries.isEmpty) {
                    return const Center(
                      child: Text('No downloads yet', style: TextStyle(color: AppColors.mutedForeground, fontSize: 13)),
                    );
                  }
                  final sorted = [...entries]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
                  return ListView.separated(
                    itemCount: sorted.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.border),
                    itemBuilder: (context, index) => _HistoryRow(
                      entry: sorted[index],
                      onResume: onResume,
                      onReplace: onReplace,
                      onClone: onClone,
                      onRemove: (id) => ref.read(downloadHistoryProvider.notifier).remove(id),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.entry,
    required this.onResume,
    required this.onReplace,
    required this.onClone,
    required this.onRemove,
  });

  final DownloadHistoryEntry entry;
  final void Function(DownloadHistoryEntry entry) onResume;
  final void Function(DownloadHistoryEntry entry) onReplace;
  final void Function(DownloadHistoryEntry entry) onClone;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final name = entry.remoteKey.split('/').isEmpty ? entry.remoteKey : entry.remoteKey.split('/').last;
    final pct = entry.remoteSize > 0 ? (entry.downloadedBytes / entry.remoteSize * 100).clamp(0, 100).round() : 0;

    Color statusColor;
    String statusLabel;
    switch (entry.status) {
      case DownloadHistoryStatus.completed:
        statusColor = AppColors.success;
        statusLabel = 'Completed';
      case DownloadHistoryStatus.incomplete:
        statusColor = AppColors.warning;
        statusLabel = '$pct% downloaded';
      case DownloadHistoryStatus.failed:
        statusColor = AppColors.destructive;
        statusLabel = 'Failed';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  '${formatFileSize(entry.remoteSize)} — $statusLabel — ${formatFileDate(entry.updatedAt.toIso8601String())}',
                  style: TextStyle(fontSize: 11, color: statusColor),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (entry.status == DownloadHistoryStatus.incomplete || entry.status == DownloadHistoryStatus.failed)
            TextButton(
              onPressed: () => onResume(entry),
              child: const Text('Resume', style: TextStyle(fontSize: 12)),
            ),
          TextButton(
            onPressed: () => onReplace(entry),
            child: const Text('Replace', style: TextStyle(fontSize: 12)),
          ),
          TextButton(
            onPressed: () => onClone(entry),
            child: const Text('Clone', style: TextStyle(fontSize: 12)),
          ),
          IconButton(
            onPressed: () => onRemove(entry.id),
            icon: const Icon(Icons.delete_outline, size: 16),
            tooltip: 'Remove from history',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
