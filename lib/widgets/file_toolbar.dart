import 'package:flutter/material.dart';

import '../state/file_manager_state.dart';
import '../theme/app_theme.dart';

/// Action toolbar with two modes:
///  * nothing selected → "add content" actions (upload files/folder, new
///    folder, batch rename) plus view/transfer options;
///  * items selected → a contextual action bar for that selection (open,
///    download, rename, copy, move, copy link, delete), so the actions that
///    apply are always one click away and the ones that don't are hidden
///    rather than greyed out.
class FileToolbar extends StatelessWidget {
  const FileToolbar({
    super.key,
    required this.selectionCount,
    required this.totalCount,
    required this.canOpenSelection,
    required this.viewMode,
    required this.concurrentUploads,
    required this.concurrentDownloads,
    required this.onConcurrentUploadsChanged,
    required this.onConcurrentDownloadsChanged,
    required this.onUploadFiles,
    required this.onUploadFolder,
    required this.onNewFolder,
    required this.onBatchRename,
    required this.onOpenSelection,
    required this.onOpenSelectionInNewTab,
    required this.onDownloadSelected,
    required this.onRenameSelected,
    required this.onCopySelected,
    required this.onMoveSelected,
    required this.onCopyLinksSelected,
    required this.onDeleteSelected,
    required this.onClearSelection,
    required this.onSelectAll,
    required this.onViewModeChanged,
    required this.onDownloadHistory,
  });

  final int selectionCount;
  final int totalCount;
  final bool canOpenSelection;
  final ViewMode viewMode;
  final int concurrentUploads;
  final int concurrentDownloads;
  final ValueChanged<int> onConcurrentUploadsChanged;
  final ValueChanged<int> onConcurrentDownloadsChanged;
  final VoidCallback onUploadFiles;
  final VoidCallback onUploadFolder;
  final VoidCallback onNewFolder;
  final VoidCallback onBatchRename;
  final VoidCallback onOpenSelection;
  final VoidCallback onOpenSelectionInNewTab;
  final VoidCallback onDownloadSelected;
  final VoidCallback onRenameSelected;
  final VoidCallback onCopySelected;
  final VoidCallback onMoveSelected;
  final VoidCallback onCopyLinksSelected;
  final VoidCallback onDeleteSelected;
  final VoidCallback onClearSelection;
  final VoidCallback onSelectAll;
  final ValueChanged<ViewMode> onViewModeChanged;
  final VoidCallback onDownloadHistory;

  @override
  Widget build(BuildContext context) {
    final hasSelection = selectionCount > 0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: hasSelection ? AppColors.info.withValues(alpha: 0.08) : Colors.transparent,
        border: const Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ScrollConfiguration(
              behavior: const _NoGlowScrollBehavior(),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  child: hasSelection ? _selectionActions() : _defaultActions(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (!hasSelection) ...[
            _TransferSettingsButton(
              uploads: concurrentUploads,
              downloads: concurrentDownloads,
              onUploadsChanged: onConcurrentUploadsChanged,
              onDownloadsChanged: onConcurrentDownloadsChanged,
            ),
            _ToolIcon(icon: Icons.history, tooltip: 'Download history (Ctrl+H)', onPressed: onDownloadHistory),
            const SizedBox(width: 4),
          ],
          _ViewToggle(mode: viewMode, onChanged: onViewModeChanged),
        ],
      ),
    );
  }

  Widget _defaultActions() {
    return Row(
      key: const ValueKey('default'),
      children: [
        _ToolButton(
          label: 'Upload files',
          icon: Icons.upload_file_outlined,
          tooltip: 'Upload files (Ctrl+U) — or drag & drop anywhere',
          primary: true,
          onPressed: onUploadFiles,
        ),
        const SizedBox(width: 6),
        _ToolButton(
          label: 'Upload folder',
          icon: Icons.drive_folder_upload_outlined,
          tooltip: 'Upload a whole folder (Ctrl+Shift+U)',
          onPressed: onUploadFolder,
        ),
        const SizedBox(width: 6),
        _ToolButton(
          label: 'New folder',
          icon: Icons.create_new_folder_outlined,
          tooltip: 'New folder (Ctrl+Shift+N)',
          onPressed: onNewFolder,
        ),
        const _Divider(),
        _ToolButton(
          label: 'Batch rename',
          icon: Icons.drive_file_rename_outline,
          tooltip: 'Rename many files with rules',
          ghost: true,
          onPressed: onBatchRename,
        ),
        if (totalCount > 0) ...[
          const SizedBox(width: 6),
          _ToolButton(label: 'Select all', icon: Icons.select_all, tooltip: 'Select all (Ctrl+A)', ghost: true, onPressed: onSelectAll),
        ],
      ],
    );
  }

  Widget _selectionActions() {
    final single = selectionCount == 1;
    return Row(
      key: const ValueKey('selection'),
      children: [
        Tooltip(
          message: 'Clear selection (Esc)',
          child: InkWell(
            onTap: onClearSelection,
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: AppColors.info.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                children: [
                  const Icon(Icons.close, size: 14),
                  const SizedBox(width: 6),
                  Text('$selectionCount selected', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
        const _Divider(),
        if (canOpenSelection) ...[
          _ToolButton(label: 'Open', icon: Icons.folder_open_outlined, tooltip: 'Open (Enter)', ghost: true, onPressed: onOpenSelection),
          const SizedBox(width: 4),
          _ToolButton(
            label: 'New tab',
            icon: Icons.open_in_new,
            tooltip: 'Open in new tab (Ctrl+Enter, or middle-click the folder)',
            ghost: true,
            onPressed: onOpenSelectionInNewTab,
          ),
          const SizedBox(width: 4),
        ],
        _ToolButton(label: 'Download', icon: Icons.download_outlined, tooltip: 'Download (Ctrl+D)', ghost: true, onPressed: onDownloadSelected),
        const SizedBox(width: 4),
        if (single) ...[
          _ToolButton(label: 'Rename', icon: Icons.edit_outlined, tooltip: 'Rename (F2)', ghost: true, onPressed: onRenameSelected),
          const SizedBox(width: 4),
        ],
        _ToolButton(label: 'Copy', icon: Icons.copy_outlined, tooltip: 'Copy (Ctrl+C), then paste in another folder', ghost: true, onPressed: onCopySelected),
        const SizedBox(width: 4),
        _ToolButton(label: 'Move', icon: Icons.drive_file_move_outline, tooltip: 'Cut (Ctrl+X), then paste in another folder', ghost: true, onPressed: onMoveSelected),
        const SizedBox(width: 4),
        _ToolButton(label: single ? 'Copy link' : 'Copy links', icon: Icons.link, tooltip: 'Copy public link(s) (Ctrl+L)', ghost: true, onPressed: onCopyLinksSelected),
        const _Divider(),
        _ToolButton(label: 'Delete', icon: Icons.delete_outline, tooltip: 'Delete (Del)', danger: true, onPressed: onDeleteSelected),
        if (selectionCount < totalCount) ...[
          const SizedBox(width: 10),
          TextButton(onPressed: onSelectAll, child: Text('Select all $totalCount', style: const TextStyle(fontSize: 12))),
        ],
      ],
    );
  }
}

class _NoGlowScrollBehavior extends ScrollBehavior {
  const _NoGlowScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        height: 20,
        margin: const EdgeInsets.symmetric(horizontal: 8),
        color: AppColors.border,
      );
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.label,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.primary = false,
    this.ghost = false,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool primary;
  final bool ghost;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    final Color? border;
    if (primary) {
      bg = AppColors.primary;
      fg = AppColors.primaryForeground;
      border = null;
    } else if (danger) {
      bg = AppColors.destructive.withValues(alpha: 0.12);
      fg = AppColors.destructive;
      border = AppColors.destructive.withValues(alpha: 0.4);
    } else if (ghost) {
      bg = Colors.transparent;
      fg = AppColors.foreground;
      border = null;
    } else {
      bg = AppColors.secondary;
      fg = AppColors.foreground;
      border = AppColors.border;
    }
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(AppRadius.md),
          hoverColor: primary ? AppColors.primaryHover : (danger ? AppColors.destructive.withValues(alpha: 0.2) : AppColors.secondary),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: border != null ? Border.all(color: border) : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(color: fg, fontSize: 12.5, fontWeight: FontWeight.w500)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolIcon extends StatelessWidget {
  const _ToolIcon({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
    );
  }
}

/// Parallel transfer counts tucked into a popover — rarely changed, so they
/// no longer take permanent toolbar space.
class _TransferSettingsButton extends StatelessWidget {
  const _TransferSettingsButton({
    required this.uploads,
    required this.downloads,
    required this.onUploadsChanged,
    required this.onDownloadsChanged,
  });

  final int uploads;
  final int downloads;
  final ValueChanged<int> onUploadsChanged;
  final ValueChanged<int> onDownloadsChanged;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<void>(
      tooltip: 'Transfer settings',
      position: PopupMenuPosition.under,
      icon: const Icon(Icons.tune, size: 17),
      itemBuilder: (context) => [
        _StaticMenuEntry(
          child: _TransferSettingsBody(
            uploads: uploads,
            downloads: downloads,
            onUploadsChanged: onUploadsChanged,
            onDownloadsChanged: onDownloadsChanged,
          ),
        ),
      ],
    );
  }
}

/// A non-selectable popup menu entry hosting interactive content (a plain
/// disabled PopupMenuItem would fade its icons and swallow nothing useful).
class _StaticMenuEntry extends PopupMenuEntry<void> {
  const _StaticMenuEntry({required this.child});
  final Widget child;

  @override
  double get height => 150;

  @override
  bool represents(void value) => false;

  @override
  State<_StaticMenuEntry> createState() => _StaticMenuEntryState();
}

class _StaticMenuEntryState extends State<_StaticMenuEntry> {
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.fromLTRB(16, 12, 12, 12), child: widget.child);
}

class _TransferSettingsBody extends StatefulWidget {
  const _TransferSettingsBody({
    required this.uploads,
    required this.downloads,
    required this.onUploadsChanged,
    required this.onDownloadsChanged,
  });

  final int uploads;
  final int downloads;
  final ValueChanged<int> onUploadsChanged;
  final ValueChanged<int> onDownloadsChanged;

  @override
  State<_TransferSettingsBody> createState() => _TransferSettingsBodyState();
}

class _TransferSettingsBodyState extends State<_TransferSettingsBody> {
  late int _up = widget.uploads;
  late int _down = widget.downloads;

  @override
  Widget build(BuildContext context) {
    return DefaultTextStyle(
      style: const TextStyle(color: AppColors.foreground, fontSize: 12.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Parallel transfers', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          _Stepper(
            label: 'Uploads',
            value: _up,
            onChanged: (v) {
              setState(() => _up = v);
              widget.onUploadsChanged(v);
            },
          ),
          const SizedBox(height: 8),
          _Stepper(
            label: 'Downloads',
            value: _down,
            onChanged: (v) {
              setState(() => _down = v);
              widget.onDownloadsChanged(v);
            },
          ),
          const SizedBox(height: 8),
          const Text('Applies to new transfers.', style: TextStyle(fontSize: 11, color: AppColors.mutedForeground)),
        ],
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.onChanged});

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 80, child: Text(label)),
        IconButton(
          onPressed: value > 1 ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove, size: 14),
          visualDensity: VisualDensity.compact,
        ),
        SizedBox(width: 28, child: Text('$value', textAlign: TextAlign.center)),
        IconButton(
          onPressed: value < 50 ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add, size: 14),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }
}

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.mode, required this.onChanged});

  final ViewMode mode;
  final ValueChanged<ViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppColors.secondary,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          _ViewToggleButton(
            icon: Icons.view_list_outlined,
            tooltip: 'List view (Ctrl+1)',
            active: mode == ViewMode.list,
            onTap: () => onChanged(ViewMode.list),
          ),
          _ViewToggleButton(
            icon: Icons.grid_view_outlined,
            tooltip: 'Grid view (Ctrl+2)',
            active: mode == ViewMode.grid,
            onTap: () => onChanged(ViewMode.grid),
          ),
        ],
      ),
    );
  }
}

class _ViewToggleButton extends StatelessWidget {
  const _ViewToggleButton({required this.icon, required this.tooltip, required this.active, required this.onTap});

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? AppColors.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Icon(icon, size: 16, color: active ? AppColors.primaryForeground : AppColors.mutedForeground),
          ),
        ),
      ),
    );
  }
}
