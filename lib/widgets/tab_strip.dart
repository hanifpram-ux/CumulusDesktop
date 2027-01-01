import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../state/tabs_state.dart';
import '../theme/app_theme.dart';
import 'drop_zone.dart';

/// Browser-style tab row. Click to switch, middle-click or × to close, "+"
/// for a new tab, right-click for close-others. Each tab is also a
/// drag-and-drop target that uploads into that tab's folder.
class TabStrip extends StatelessWidget {
  const TabStrip({
    super.key,
    required this.state,
    required this.onActivate,
    required this.onClose,
    required this.onCloseOthers,
    required this.onNewTab,
    this.dropRegistry,
    this.dropHoverKey,
  });

  final TabsState state;
  final ValueChanged<int> onActivate;
  final ValueChanged<int> onClose;
  final ValueChanged<int> onCloseOthers;
  final VoidCallback onNewTab;
  final FolderDropRegistry? dropRegistry;
  final ValueListenable<String?>? dropHoverKey;

  @override
  Widget build(BuildContext context) {
    final canClose = state.tabs.length > 1;
    return Container(
      height: 34,
      padding: const EdgeInsets.only(left: 6, top: 4),
      decoration: const BoxDecoration(
        color: Color(0xFF0C0C0F),
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < state.tabs.length; i++)
                    FolderDropTarget(
                      folderKey: state.tabs[i].prefix,
                      registry: dropRegistry,
                      hoverKey: dropHoverKey,
                      borderRadius: AppRadius.md,
                      child: _Tab(
                        tab: state.tabs[i],
                        active: i == state.activeIndex,
                        canClose: canClose,
                        onTap: () => onActivate(i),
                        onClose: () => onClose(i),
                        onCloseOthers: () => onCloseOthers(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 4),
            child: Tooltip(
              message: 'New tab (Ctrl+T)',
              child: InkWell(
                onTap: onNewTab,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: const SizedBox(width: 26, height: 26, child: Icon(Icons.add, size: 16, color: AppColors.mutedForeground)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tab extends StatefulWidget {
  const _Tab({
    required this.tab,
    required this.active,
    required this.canClose,
    required this.onTap,
    required this.onClose,
    required this.onCloseOthers,
  });

  final BrowserTab tab;
  final bool active;
  final bool canClose;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final VoidCallback onCloseOthers;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  bool _hovered = false;

  Future<void> _showMenu(Offset position) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        PopupMenuItem(value: 'close', enabled: widget.canClose, height: 34, child: const Text('Close tab', style: TextStyle(fontSize: 12.5))),
        PopupMenuItem(value: 'others', enabled: widget.canClose, height: 34, child: const Text('Close other tabs', style: TextStyle(fontSize: 12.5))),
      ],
    );
    if (choice == 'close') widget.onClose();
    if (choice == 'others') widget.onCloseOthers();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final showClose = widget.canClose && (active || _hovered);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        onPointerDown: (e) {
          if (e.buttons == kMiddleMouseButton && widget.canClose) widget.onClose();
        },
        child: GestureDetector(
          onTap: widget.onTap,
          onSecondaryTapUp: (d) => _showMenu(d.globalPosition),
          child: Tooltip(
            message: widget.tab.prefix.isEmpty ? '/' : '/${widget.tab.prefix}',
            waitDuration: const Duration(milliseconds: 600),
            child: Container(
              height: 30,
              constraints: const BoxConstraints(minWidth: 90, maxWidth: 200),
              margin: const EdgeInsets.only(right: 2),
              padding: const EdgeInsets.only(left: 10, right: 4),
              decoration: BoxDecoration(
                color: active ? AppColors.background : (_hovered ? AppColors.secondary.withValues(alpha: 0.5) : Colors.transparent),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.md)),
                border: active ? const Border(top: BorderSide(color: AppColors.info, width: 2)) : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.tab.prefix.isEmpty ? Icons.home_outlined : Icons.folder_outlined,
                    size: 14,
                    color: active ? AppColors.foreground : AppColors.mutedForeground,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      widget.tab.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w500 : FontWeight.normal,
                        color: active ? AppColors.foreground : AppColors.mutedForeground,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: showClose
                        ? Tooltip(
                            message: 'Close tab (Ctrl+W)',
                            child: InkWell(
                              onTap: widget.onClose,
                              borderRadius: BorderRadius.circular(AppRadius.sm),
                              child: const Icon(Icons.close, size: 13, color: AppColors.mutedForeground),
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
