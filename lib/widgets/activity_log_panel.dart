import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../state/activity_log_state.dart';
import '../theme/app_theme.dart';

/// Port of manager.html's collapsible log panel: header with a rotating
/// chevron + entry count, scrollable timestamped entries color-coded by level.
class ActivityLogPanel extends StatefulWidget {
  const ActivityLogPanel({super.key, required this.entries});

  final List<LogEntry> entries;

  @override
  State<ActivityLogPanel> createState() => _ActivityLogPanelState();
}

class _ActivityLogPanelState extends State<ActivityLogPanel> {
  bool _open = false;
  final _scrollController = ScrollController();

  @override
  void didUpdateWidget(covariant ActivityLogPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_open && widget.entries.length != oldWidget.entries.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  AnimatedRotation(
                    turns: _open ? 0.25 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.chevron_right, size: 14, color: AppColors.mutedForeground),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Activity Log (${widget.entries.length})',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.mutedForeground, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            SizedBox(
              height: 140,
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                itemCount: widget.entries.length,
                itemBuilder: (context, index) {
                  final entry = widget.entries[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    child: RichText(
                      text: TextSpan(
                        style: const TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'monospace'], fontSize: 11),
                        children: [
                          TextSpan(
                            text: '[${DateFormat('HH:mm:ss').format(entry.timestamp)}] ',
                            style: const TextStyle(color: AppColors.divider),
                          ),
                          TextSpan(
                            text: entry.message,
                            style: TextStyle(color: _colorFor(entry.level)),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Color _colorFor(LogLevel level) {
    switch (level) {
      case LogLevel.success:
        return AppColors.success;
      case LogLevel.error:
        return AppColors.destructive;
      case LogLevel.warning:
        return AppColors.warning;
      case LogLevel.info:
        return AppColors.mutedForeground;
    }
  }
}
