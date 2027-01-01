import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../state/file_manager_state.dart';
import '../theme/app_theme.dart';
import 'drop_zone.dart';
import 'format_utils.dart';
import 'item_interaction.dart';

/// List view of folders/files. Click selects (Ctrl/Shift extend), double-
/// click opens, right-click shows the context menu, and the row's quick
/// actions appear on hover. Folder rows double as drag-and-drop upload
/// targets.
class FileTable extends StatefulWidget {
  const FileTable({
    super.key,
    required this.entries,
    required this.selectedKeys,
    required this.sortField,
    required this.sortAsc,
    required this.onSort,
    required this.interaction,
    required this.onToggleSelectAll,
    required this.onDownload,
    required this.onCopyLink,
    required this.onDelete,
    required this.onRename,
    required this.emptyState,
    this.dropRegistry,
    this.dropHoverKey,
  });

  final List<BrowserEntry> entries;
  final Set<String> selectedKeys;
  final SortField sortField;
  final bool sortAsc;
  final ValueChanged<SortField> onSort;
  final ItemInteraction interaction;
  final ValueChanged<bool> onToggleSelectAll;
  final ValueChanged<String> onDownload;
  final ValueChanged<String> onCopyLink;
  final ValueChanged<String> onDelete;
  final ValueChanged<String> onRename;
  final Widget emptyState;
  final FolderDropRegistry? dropRegistry;
  final ValueListenable<String?>? dropHoverKey;

  @override
  State<FileTable> createState() => _FileTableState();
}

class _FileTableState extends State<FileTable> {
  final _clicks = ClickTracker();

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final allSelected = entries.isNotEmpty && entries.every((e) => widget.selectedKeys.contains(e.key));
    final someSelected = !allSelected && entries.any((e) => widget.selectedKeys.contains(e.key));

    return Column(
      children: [
        _HeaderRow(
          allSelected: allSelected,
          someSelected: someSelected,
          onToggleSelectAll: widget.onToggleSelectAll,
          sortField: widget.sortField,
          sortAsc: widget.sortAsc,
          onSort: widget.onSort,
        ),
        Expanded(
          child: Listener(
            onPointerDown: (e) => _clicks.handleBackgroundPointerDown(e, widget.interaction),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onSecondaryTapUp: (d) => widget.interaction.onBackgroundContextMenu(d.globalPosition),
              child: entries.isEmpty
                  ? widget.emptyState
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 48),
                      itemExtent: 38,
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        final row = _FileRow(
                          entry: entry,
                          selected: widget.selectedKeys.contains(entry.key),
                          clicks: _clicks,
                          interaction: widget.interaction,
                          onDownload: widget.onDownload,
                          onCopyLink: widget.onCopyLink,
                          onDelete: widget.onDelete,
                          onRename: widget.onRename,
                        );
                        if (!entry.isFolder) return row;
                        return FolderDropTarget(
                          folderKey: entry.key,
                          registry: widget.dropRegistry,
                          hoverKey: widget.dropHoverKey,
                          child: row,
                        );
                      },
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({
    required this.allSelected,
    required this.someSelected,
    required this.onToggleSelectAll,
    required this.sortField,
    required this.sortAsc,
    required this.onSort,
  });

  final bool allSelected;
  final bool someSelected;
  final ValueChanged<bool> onToggleSelectAll;
  final SortField sortField;
  final bool sortAsc;
  final ValueChanged<SortField> onSort;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 32,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            child: Tooltip(
              message: 'Select all (Ctrl+A)',
              child: Checkbox(
                value: allSelected ? true : (someSelected ? null : false),
                tristate: true,
                onChanged: (_) => onToggleSelectAll(!allSelected),
              ),
            ),
          ),
          Expanded(
            child: _SortableHeaderCell(label: 'Name', field: SortField.name, active: sortField, asc: sortAsc, onSort: onSort),
          ),
          SizedBox(
            width: 100,
            child: _SortableHeaderCell(
              label: 'Size',
              field: SortField.size,
              active: sortField,
              asc: sortAsc,
              onSort: onSort,
              alignRight: true,
            ),
          ),
          SizedBox(
            width: 170,
            child: _SortableHeaderCell(label: 'Modified', field: SortField.modified, active: sortField, asc: sortAsc, onSort: onSort),
          ),
          const SizedBox(width: _FileRow.actionsWidth),
        ],
      ),
    );
  }
}

class _SortableHeaderCell extends StatelessWidget {
  const _SortableHeaderCell({
    required this.label,
    required this.field,
    required this.active,
    required this.asc,
    required this.onSort,
    this.alignRight = false,
  });

  final String label;
  final SortField field;
  final SortField active;
  final bool asc;
  final ValueChanged<SortField> onSort;
  final bool alignRight;

  @override
  Widget build(BuildContext context) {
    final isActive = active == field;
    return InkWell(
      onTap: () => onSort(field),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisAlignment: alignRight ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: isActive ? AppColors.foreground : AppColors.mutedForeground,
              ),
            ),
            if (isActive) ...[
              const SizedBox(width: 3),
              Icon(asc ? Icons.arrow_upward : Icons.arrow_downward, size: 11, color: AppColors.foreground),
            ],
          ],
        ),
      ),
    );
  }
}

class _FileRow extends StatefulWidget {
  const _FileRow({
    required this.entry,
    required this.selected,
    required this.clicks,
    required this.interaction,
    required this.onDownload,
    required this.onCopyLink,
    required this.onDelete,
    required this.onRename,
  });

  static const actionsWidth = 170.0;

  final BrowserEntry entry;
  final bool selected;
  final ClickTracker clicks;
  final ItemInteraction interaction;
  final ValueChanged<String> onDownload;
  final ValueChanged<String> onCopyLink;
  final ValueChanged<String> onDelete;
  final ValueChanged<String> onRename;

  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final selected = widget.selected;
    final Color background;
    if (selected) {
      background = AppColors.info.withValues(alpha: _hovered ? 0.22 : 0.16);
    } else {
      background = _hovered ? AppColors.secondary.withValues(alpha: 0.6) : Colors.transparent;
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        // Any pointer-down on the row (checkbox and quick actions included)
        // counts as an item hit so the background doesn't clear the selection.
        onPointerDown: (_) => widget.clicks.itemHit = true,
        child: GestureDetector(
          onSecondaryTapUp: (d) => widget.interaction.onContextMenu(entry.key, entry.isFolder, d.globalPosition),
          child: Container(
            decoration: BoxDecoration(
              color: background,
              border: const Border(bottom: BorderSide(color: AppColors.border, width: 0.5)),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Checkbox(
                    value: selected,
                    onChanged: (_) => widget.interaction.onToggleSelect(entry.key),
                  ),
                ),
                Expanded(
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => widget.clicks.handlePointerDown(e, entry, widget.interaction),
                    child: Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Text(entry.isFolder ? '📁' : getFileEmoji(entry.name), style: const TextStyle(fontSize: 15)),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  entry.name,
                                  style: TextStyle(fontSize: 13, fontWeight: entry.isFolder ? FontWeight.w500 : FontWeight.normal),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 100,
                          child: Text(
                            entry.isFolder ? '—' : formatFileSize(entry.size),
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 12.5, color: AppColors.mutedForeground),
                          ),
                        ),
                        const SizedBox(width: 16),
                        SizedBox(
                          width: 154,
                          child: Text(
                            entry.isFolder ? '—' : formatFileDate(entry.lastModified),
                            style: const TextStyle(fontSize: 12.5, color: AppColors.mutedForeground),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: _FileRow.actionsWidth,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 100),
                    opacity: _hovered || selected ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !(_hovered || selected),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (!entry.isFolder) _RowAction(icon: Icons.download_outlined, tooltip: 'Download', onTap: () => widget.onDownload(entry.key)),
                          _RowAction(icon: Icons.edit_outlined, tooltip: 'Rename (F2)', onTap: () => widget.onRename(entry.key)),
                          _RowAction(icon: Icons.link, tooltip: 'Copy link', onTap: () => widget.onCopyLink(entry.key)),
                          _RowAction(
                            icon: Icons.delete_outline,
                            tooltip: 'Delete',
                            color: AppColors.destructive,
                            onTap: () => widget.onDelete(entry.key),
                          ),
                          Builder(
                            builder: (context) => _RowAction(
                              icon: Icons.more_horiz,
                              tooltip: 'More actions',
                              onTap: () {
                                final box = context.findRenderObject() as RenderBox;
                                widget.interaction.onContextMenu(
                                  entry.key,
                                  entry.isFolder,
                                  box.localToGlobal(Offset(0, box.size.height)),
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RowAction extends StatelessWidget {
  const _RowAction({required this.icon, required this.tooltip, required this.onTap, this.color});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: SizedBox(width: 28, height: 28, child: Icon(icon, size: 15, color: color ?? AppColors.mutedForeground)),
      ),
    );
  }
}
