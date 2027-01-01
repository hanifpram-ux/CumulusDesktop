import 'package:flutter/material.dart';

import '../state/clipboard_state.dart';
import '../theme/app_theme.dart';

/// Port of manager.html's #clipboard-bar: shown after Copy/Move, offers Paste/Cancel.
class ClipboardBar extends StatelessWidget {
  const ClipboardBar({super.key, required this.clipboard, required this.onPaste, required this.onCancel});

  final ClipboardData clipboard;
  final VoidCallback onPaste;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    if (clipboard.isEmpty) return const SizedBox.shrink();

    final verb = clipboard.mode == ClipboardMode.cut ? 'cut' : 'copied';
    final sourceLabel = clipboard.sourcePrefix.isEmpty ? '/' : '/${clipboard.sourcePrefix}';

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: AppColors.accent,
      child: Row(
        children: [
          Icon(
            clipboard.mode == ClipboardMode.cut ? Icons.content_cut : Icons.content_copy,
            size: 14,
            color: AppColors.foreground,
          ),
          const SizedBox(width: 8),
          Text(
            '${clipboard.items.length} item(s) $verb from $sourceLabel',
            style: const TextStyle(fontSize: 12.5),
          ),
          const Spacer(),
          TextButton(onPressed: onPaste, child: const Text('Paste')),
          TextButton(onPressed: onCancel, child: const Text('Cancel')),
        ],
      ),
    );
  }
}
