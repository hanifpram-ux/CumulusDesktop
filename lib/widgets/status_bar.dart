import 'package:flutter/material.dart';

import '../state/file_manager_state.dart';
import '../theme/app_theme.dart';
import 'format_utils.dart';

/// Bottom status line: item counts, selection size, and a standing hint that
/// drag-and-drop and the command palette exist.
class StatusBar extends StatelessWidget {
  const StatusBar({super.key, required this.data, required this.onOpenPalette});

  final FileManagerData data;
  final VoidCallback onOpenPalette;

  @override
  Widget build(BuildContext context) {
    final folderCount = data.folders.length;
    final fileCount = data.files.length;
    final selected = data.selectedKeys;
    final selectedBytes = data.files.where((f) => selected.contains(f.key)).fold<int>(0, (sum, f) => sum + f.size);
    final selectedHasFolder = selected.any((k) => k.endsWith('/'));

    const muted = TextStyle(fontSize: 11.5, color: AppColors.mutedForeground);
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  style: muted,
                  children: [
                    TextSpan(text: '$folderCount folder${folderCount == 1 ? '' : 's'}, $fileCount file${fileCount == 1 ? '' : 's'}'),
                    if (data.searchFilter.isNotEmpty) TextSpan(text: '  ·  ${data.visibleEntries.length} match filter'),
                    if (selected.isNotEmpty)
                      TextSpan(
                        text: '  ·  ${selected.length} selected'
                            '${selectedBytes > 0 ? ' (${formatFileSize(selectedBytes)}${selectedHasFolder ? ' + folders' : ''})' : ''}',
                        style: const TextStyle(color: AppColors.foreground),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // The drag-and-drop hint is the first thing to go on a narrow window.
            if (constraints.maxWidth > 1000) ...[
              const Icon(Icons.file_upload_outlined, size: 12, color: AppColors.mutedForeground),
              const SizedBox(width: 4),
              const Text('Drag & drop files or folders anywhere to upload', style: muted),
              const SizedBox(width: 14),
            ],
            InkWell(
              onTap: onOpenPalette,
              child: const Text('Ctrl+K  all commands', style: muted),
            ),
          ],
        ),
      ),
    );
  }
}
