import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../transfers/transfer_models.dart';
import '../transfers/transfer_queue.dart';

/// Port of the transfer progress panel built inline by uploadEntries()/
/// downloadMultiple() in manager.js: summary line, All/Pending/Success/Failed
/// tabs, per-item progress rows with individual retry, and Retry All Failed.
class TransferPanel extends StatefulWidget {
  const TransferPanel({super.key, required this.queue, required this.onClose});

  final TransferQueue queue;
  final VoidCallback onClose;

  @override
  State<TransferPanel> createState() => _TransferPanelState();
}

class _TransferPanelState extends State<TransferPanel> {
  TransferTab _activeTab = TransferTab.all;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.queue,
      builder: (context, _) {
        final queue = widget.queue;
        final visibleItems = queue.itemsForTab(_activeTab);
        final pendingCount = queue.itemsForTab(TransferTab.pending).length;
        final successCount = queue.successCount;
        final failCount = queue.failCount;

        return Container(
          constraints: const BoxConstraints(maxHeight: 280),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text(
                  queue.completed
                      ? 'Done! ✅ $successCount ❌ $failCount / ${queue.totalCount} — ${queue.elapsedSeconds.toStringAsFixed(1)}s'
                      : '${queue.doneCount} / ${queue.totalCount} — ✅ $successCount ❌ $failCount — ${queue.speedLabel} — ${queue.etaLabel}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    _Tab(label: 'All (${queue.totalCount})', tab: TransferTab.all, active: _activeTab, onTap: _setTab),
                    _Tab(label: 'Pending ($pendingCount)', tab: TransferTab.pending, active: _activeTab, onTap: _setTab),
                    _Tab(label: 'Success ($successCount)', tab: TransferTab.success, active: _activeTab, onTap: _setTab),
                    _Tab(label: 'Failed ($failCount)', tab: TransferTab.failed, active: _activeTab, onTap: _setTab),
                    const Spacer(),
                    if (failCount > 0)
                      TextButton(
                        onPressed: queue.retryAllFailed,
                        child: const Text('Retry All Failed', style: TextStyle(color: AppColors.destructive, fontSize: 12)),
                      ),
                    if (queue.completed)
                      IconButton(
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.close, size: 16),
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Close',
                      ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.border),
              Expanded(
                child: ListView.builder(
                  itemCount: visibleItems.length,
                  itemBuilder: (context, index) => _TransferRow(item: visibleItems[index], queue: queue),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _setTab(TransferTab tab) => setState(() => _activeTab = tab);
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.tab, required this.active, required this.onTap});

  final String label;
  final TransferTab tab;
  final TransferTab active;
  final ValueChanged<TransferTab> onTap;

  @override
  Widget build(BuildContext context) {
    final isActive = tab == active;
    return InkWell(
      onTap: () => onTap(tab),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
            color: isActive ? AppColors.foreground : AppColors.mutedForeground,
          ),
        ),
      ),
    );
  }
}

class _TransferRow extends StatelessWidget {
  const _TransferRow({required this.item, required this.queue});

  final TransferItem item;
  final TransferQueue queue;

  @override
  Widget build(BuildContext context) {
    final pct = item.total > 0 ? (item.loaded / item.total * 100).round().clamp(0, 100) : 0;
    Color barColor;
    String pctLabel;
    switch (item.status) {
      case TransferStatus.success:
        barColor = AppColors.success;
        pctLabel = '✓';
      case TransferStatus.failed:
      case TransferStatus.cancelled:
        barColor = AppColors.destructive;
        pctLabel = '✗';
      case TransferStatus.paused:
        barColor = AppColors.mutedForeground;
        pctLabel = '⏸ $pct%';
      default:
        barColor = AppColors.foreground;
        pctLabel = '$pct%';
    }

    final canPause = item.status == TransferStatus.running && queue.direction == TransferDirection.download;
    final canResume = item.status == TransferStatus.paused;
    final canCancel = item.status == TransferStatus.running || item.status == TransferStatus.paused;
    final canRetry = item.status == TransferStatus.failed || item.status == TransferStatus.cancelled;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              item.displayName,
              style: const TextStyle(fontSize: 12),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: LinearProgressIndicator(
                value: item.status == TransferStatus.success ? 1 : (item.total > 0 ? item.loaded / item.total : 0),
                minHeight: 4,
                backgroundColor: AppColors.secondary,
                valueColor: AlwaysStoppedAnimation(barColor),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 50,
            child: Text(pctLabel, textAlign: TextAlign.right, style: const TextStyle(fontSize: 11.5)),
          ),
          if (canPause)
            IconButton(
              onPressed: () => queue.pause(item.id),
              icon: const Icon(Icons.pause, size: 14),
              visualDensity: VisualDensity.compact,
              tooltip: 'Pause',
            )
          else if (canResume)
            IconButton(
              onPressed: () => queue.resume(item.id),
              icon: const Icon(Icons.play_arrow, size: 14),
              visualDensity: VisualDensity.compact,
              tooltip: 'Resume',
            )
          else
            const SizedBox(width: 32),
          if (canCancel)
            IconButton(
              onPressed: () => queue.cancel(item.id),
              icon: const Icon(Icons.close, size: 14),
              visualDensity: VisualDensity.compact,
              tooltip: 'Cancel',
            )
          else if (canRetry)
            IconButton(
              onPressed: () => queue.retry(item.id),
              icon: const Icon(Icons.refresh, size: 14),
              visualDensity: VisualDensity.compact,
              tooltip: item.errorMessage,
            )
          else
            const SizedBox(width: 32),
        ],
      ),
    );
  }
}
