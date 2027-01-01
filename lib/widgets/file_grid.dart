import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../state/file_manager_state.dart';
import '../storage/storage_client.dart';
import '../theme/app_theme.dart';
import 'drop_zone.dart';
import 'format_utils.dart';
import 'item_interaction.dart';

/// Grid of cards with lazy-loaded image thumbnails. Same interaction model
/// as the list view: click selects (Ctrl/Shift extend), double-click opens,
/// right-click for the menu; folder cards accept drag-and-drop uploads.
class FileGrid extends StatefulWidget {
  const FileGrid({
    super.key,
    required this.entries,
    required this.selectedKeys,
    required this.client,
    required this.interaction,
    required this.emptyState,
    this.dropRegistry,
    this.dropHoverKey,
  });

  final List<BrowserEntry> entries;
  final Set<String> selectedKeys;
  final StorageClient client;
  final ItemInteraction interaction;
  final Widget emptyState;
  final FolderDropRegistry? dropRegistry;
  final ValueListenable<String?>? dropHoverKey;

  @override
  State<FileGrid> createState() => _FileGridState();
}

class _FileGridState extends State<FileGrid> {
  final _clicks = ClickTracker();

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) => _clicks.handleBackgroundPointerDown(e, widget.interaction),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (d) => widget.interaction.onBackgroundContextMenu(d.globalPosition),
        child: widget.entries.isEmpty
            ? widget.emptyState
            : GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 48),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 156,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.85,
                ),
                itemCount: widget.entries.length,
                itemBuilder: (context, index) {
                  final entry = widget.entries[index];
                  final card = _GridCard(
                    key: ValueKey(entry.key),
                    entry: entry,
                    selected: widget.selectedKeys.contains(entry.key),
                    client: widget.client,
                    clicks: _clicks,
                    interaction: widget.interaction,
                  );
                  if (!entry.isFolder) return card;
                  return FolderDropTarget(
                    folderKey: entry.key,
                    registry: widget.dropRegistry,
                    hoverKey: widget.dropHoverKey,
                    borderRadius: AppRadius.md,
                    child: card,
                  );
                },
              ),
      ),
    );
  }
}

class _GridCard extends StatefulWidget {
  const _GridCard({
    super.key,
    required this.entry,
    required this.selected,
    required this.client,
    required this.clicks,
    required this.interaction,
  });

  final BrowserEntry entry;
  final bool selected;
  final StorageClient client;
  final ClickTracker clicks;
  final ItemInteraction interaction;

  @override
  State<_GridCard> createState() => _GridCardState();
}

class _GridCardState extends State<_GridCard> {
  Uint8List? _thumbnailBytes;
  bool _loadFailed = false;
  bool _hovered = false;

  bool get _isThumbnailable => !widget.entry.isFolder && _isImage(widget.entry.name);

  static bool _isImage(String name) => RegExp(r'\.(jpg|jpeg|png|gif|webp|bmp)$', caseSensitive: false).hasMatch(name);

  @override
  void initState() {
    super.initState();
    if (_isThumbnailable) _loadThumbnail();
  }

  Future<void> _loadThumbnail() async {
    try {
      final bytes = await widget.client.downloadBytes(widget.entry.key);
      if (mounted) setState(() => _thumbnailBytes = bytes);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final selected = widget.selected;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        onPointerDown: (_) => widget.clicks.itemHit = true,
        child: GestureDetector(
          onSecondaryTapUp: (d) => widget.interaction.onContextMenu(entry.key, entry.isFolder, d.globalPosition),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            decoration: BoxDecoration(
              color: selected
                  ? AppColors.info.withValues(alpha: 0.14)
                  : (_hovered ? AppColors.secondary.withValues(alpha: 0.5) : AppColors.card),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: selected ? AppColors.info : (_hovered ? AppColors.divider : AppColors.border),
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => widget.clicks.handlePointerDown(e, entry, widget.interaction),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
                      child: Column(
                        children: [
                          Expanded(child: _buildThumbnail(entry)),
                          const SizedBox(height: 6),
                          Text(
                            entry.name,
                            style: TextStyle(fontSize: 11.5, fontWeight: entry.isFolder ? FontWeight.w500 : FontWeight.normal),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            entry.isFolder ? 'Folder' : formatFileSize(entry.size),
                            style: const TextStyle(fontSize: 10, color: AppColors.mutedForeground),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_hovered || selected)
                  Positioned(
                    top: 2,
                    left: 2,
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: Checkbox(
                        value: selected,
                        onChanged: (_) => widget.interaction.onToggleSelect(entry.key),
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

  Widget _buildThumbnail(BrowserEntry entry) {
    if (entry.isFolder) {
      return const Center(child: Text('📁', style: TextStyle(fontSize: 36)));
    }
    if (_isThumbnailable && _thumbnailBytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Image.memory(_thumbnailBytes!, fit: BoxFit.cover, width: double.infinity),
      );
    }
    if (_isThumbnailable && !_loadFailed) {
      return const Center(
        child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return Center(child: Text(getFileEmoji(entry.name), style: const TextStyle(fontSize: 34)));
  }
}
