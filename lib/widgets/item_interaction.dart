import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../state/file_manager_state.dart';

/// Callbacks shared by the list and grid views so both behave identically:
/// Explorer-style click selection, double-click to open, right-click menus.
class ItemInteraction {
  const ItemInteraction({
    required this.onSelect,
    required this.onToggleSelect,
    required this.onOpen,
    required this.onContextMenu,
    required this.onBackgroundPointerDown,
    required this.onBackgroundContextMenu,
    required this.onOpenInNewTab,
  });

  /// Plain / Ctrl / Shift click on an item.
  final void Function(String key, {bool ctrl, bool shift}) onSelect;

  /// Checkbox toggle (always additive, like Ctrl+click).
  final void Function(String key) onToggleSelect;

  /// Double-click or Enter: open a folder / preview a file.
  final void Function(BrowserEntry entry) onOpen;

  final void Function(String key, bool isFolder, Offset globalPosition) onContextMenu;

  /// Primary click on empty space (clears the selection).
  final void Function() onBackgroundPointerDown;

  /// Right-click on empty space (upload / new folder / paste menu).
  final void Function(Offset globalPosition) onBackgroundContextMenu;

  /// Middle-click on a folder: open it in a background tab, like a browser.
  final void Function(BrowserEntry folder) onOpenInNewTab;
}

/// Detects double-clicks from raw pointer-downs so a single click can select
/// instantly (a GestureDetector with onDoubleTap would delay every single
/// tap by the double-tap timeout, making selection feel laggy).
///
/// Also records whether the current pointer-down landed on an item, so the
/// surrounding background listener — which receives the same event after
/// the item does — knows not to clear the selection.
class ClickTracker {
  String? _lastKey;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool itemHit = false;

  static const _doubleClickWindow = Duration(milliseconds: 450);

  /// Handles a primary pointer-down on [entry]. Returns true if it completed
  /// a double-click (and [ItemInteraction.onOpen] was called).
  bool handlePointerDown(PointerDownEvent event, BrowserEntry entry, ItemInteraction interaction) {
    if (event.buttons == kMiddleMouseButton) {
      itemHit = true;
      if (entry.isFolder) interaction.onOpenInNewTab(entry);
      return false;
    }
    if (event.buttons != kPrimaryMouseButton) return false;
    itemHit = true;
    final now = DateTime.now();
    if (_lastKey == entry.key && now.difference(_lastAt) < _doubleClickWindow) {
      _lastKey = null;
      interaction.onOpen(entry);
      return true;
    }
    _lastKey = entry.key;
    _lastAt = now;
    final keyboard = HardwareKeyboard.instance;
    interaction.onSelect(
      entry.key,
      ctrl: keyboard.isControlPressed || keyboard.isMetaPressed,
      shift: keyboard.isShiftPressed,
    );
    return false;
  }

  /// Called by the background listener after any item listener has run.
  void handleBackgroundPointerDown(PointerDownEvent event, ItemInteraction interaction) {
    if (event.buttons == kPrimaryMouseButton && !itemHit) {
      interaction.onBackgroundPointerDown();
    }
    itemHit = false;
  }
}
