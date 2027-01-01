import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class ContextMenuAction {
  const ContextMenuAction({
    required this.label,
    required this.onTap,
    this.icon,
    this.danger = false,
    this.shortcut,
  }) : isDivider = false;

  const ContextMenuAction.divider()
      : label = '',
        onTap = _noop,
        icon = null,
        danger = false,
        shortcut = null,
        isDivider = true;

  static void _noop() {}

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool danger;

  /// Shortcut hint shown right-aligned, e.g. "F2".
  final String? shortcut;
  final bool isDivider;
}

/// Right-click context menu built on Flutter's menu primitives.
Future<void> showFileContextMenu(
  BuildContext context, {
  required Offset position,
  required List<ContextMenuAction> actions,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final selected = await showMenu<VoidCallback>(
    context: context,
    color: AppColors.popover,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      side: const BorderSide(color: AppColors.border),
    ),
    constraints: const BoxConstraints(minWidth: 220),
    position: RelativeRect.fromRect(
      position & const Size(1, 1),
      Offset.zero & overlay.size,
    ),
    items: [
      for (final action in actions)
        if (action.isDivider)
          const PopupMenuDivider(height: 8)
        else
          PopupMenuItem<VoidCallback>(
            value: action.onTap,
            height: 34,
            child: Row(
              children: [
                if (action.icon != null) ...[
                  Icon(action.icon, size: 15, color: action.danger ? AppColors.destructive : AppColors.foreground),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    action.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: action.danger ? AppColors.destructive : AppColors.foreground,
                    ),
                  ),
                ),
                if (action.shortcut != null) ...[
                  const SizedBox(width: 16),
                  Text(action.shortcut!, style: const TextStyle(fontSize: 11, color: AppColors.mutedForeground)),
                ],
              ],
            ),
          ),
    ],
  );
  selected?.call();
}
