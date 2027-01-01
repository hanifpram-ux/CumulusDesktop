import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

class PaletteCommand {
  const PaletteCommand({
    required this.label,
    required this.icon,
    required this.run,
    this.group = 'Actions',
    this.shortcut,
    this.enabled = true,
    this.keywords = '',
  });

  final String label;
  final IconData icon;
  final VoidCallback run;
  final String group;

  /// Human-readable shortcut hint, e.g. "Ctrl+U".
  final String? shortcut;
  final bool enabled;

  /// Extra search terms that don't appear in [label] (e.g. "unggah" for upload).
  final String keywords;
}

/// VS Code-style command palette (Ctrl+K): type to filter every action the
/// app offers, ↑/↓ to choose, Enter to run. Doubles as the keyboard-shortcut
/// reference, since each entry shows its shortcut.
Future<void> showCommandPalette(BuildContext context, List<PaletteCommand> commands) async {
  final chosen = await showGeneralDialog<PaletteCommand>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close command palette',
    barrierColor: const Color(0x99000000),
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (context, _, _) => _CommandPalette(commands: commands),
    transitionBuilder: (context, animation, _, child) => FadeTransition(opacity: animation, child: child),
  );
  // Run after the dialog route is gone so commands that open their own
  // dialogs (rename, new folder, ...) aren't stacked on top of the palette.
  chosen?.run();
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.commands});
  final List<PaletteCommand> commands;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  String _query = '';
  int _highlight = 0;

  static const _rowHeight = 38.0;

  List<PaletteCommand> get _filtered {
    final words = _query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final matches = widget.commands.where((c) {
      final hay = '${c.label} ${c.group} ${c.keywords}'.toLowerCase();
      return words.every(hay.contains);
    }).toList();
    // Disabled commands stay listed (so users learn they exist) but sink to the bottom.
    matches.sort((a, b) => (a.enabled == b.enabled) ? 0 : (a.enabled ? -1 : 1));
    return matches;
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _move(int delta, int count) {
    if (count == 0) return;
    setState(() => _highlight = (_highlight + delta) % count);
    if (_highlight < 0) _highlight += count;
    final target = _highlight * _rowHeight;
    if (_scrollController.hasClients) {
      final pos = _scrollController.position;
      if (target < pos.pixels) {
        _scrollController.jumpTo(target);
      } else if (target + _rowHeight > pos.pixels + pos.viewportDimension) {
        _scrollController.jumpTo(target + _rowHeight - pos.viewportDimension);
      }
    }
  }

  void _run(PaletteCommand command) {
    if (!command.enabled) return;
    Navigator.of(context).pop(command);
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    if (_highlight >= items.length) _highlight = items.isEmpty ? 0 : items.length - 1;

    return Align(
      alignment: const Alignment(0, -0.6),
      child: Material(
        color: AppColors.popover,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Container(
          width: 580,
          constraints: const BoxConstraints(maxHeight: 460),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.divider),
            boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 32, offset: Offset(0, 12))],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Focus(
                onKeyEvent: (node, event) {
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
                  if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                    _move(1, items.length);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    _move(-1, items.length);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter) {
                    if (items.isNotEmpty) _run(items[_highlight]);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  onChanged: (v) => setState(() {
                    _query = v;
                    _highlight = 0;
                  }),
                  style: const TextStyle(fontSize: 14),
                  decoration: const InputDecoration(
                    filled: false,
                    hintText: 'Type a command — upload, rename, delete, MCP…',
                    prefixIcon: Icon(Icons.search, size: 18, color: AppColors.mutedForeground),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const Divider(height: 1, color: AppColors.border),
              Flexible(
                child: items.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('No matching commands', style: TextStyle(color: AppColors.mutedForeground, fontSize: 13)),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        shrinkWrap: true,
                        itemExtent: _rowHeight,
                        itemCount: items.length,
                        itemBuilder: (context, i) => _PaletteRow(
                          command: items[i],
                          highlighted: i == _highlight,
                          onHover: () => setState(() => _highlight = i),
                          onTap: () => _run(items[i]),
                        ),
                      ),
              ),
              const Divider(height: 1, color: AppColors.border),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Row(
                  children: [
                    _KeyCap('↑↓'),
                    SizedBox(width: 6),
                    Text('navigate', style: TextStyle(fontSize: 11, color: AppColors.mutedForeground)),
                    SizedBox(width: 14),
                    _KeyCap('Enter'),
                    SizedBox(width: 6),
                    Text('run', style: TextStyle(fontSize: 11, color: AppColors.mutedForeground)),
                    SizedBox(width: 14),
                    _KeyCap('Esc'),
                    SizedBox(width: 6),
                    Text('close', style: TextStyle(fontSize: 11, color: AppColors.mutedForeground)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaletteRow extends StatelessWidget {
  const _PaletteRow({required this.command, required this.highlighted, required this.onHover, required this.onTap});

  final PaletteCommand command;
  final bool highlighted;
  final VoidCallback onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = command.enabled ? AppColors.foreground : AppColors.mutedForeground.withValues(alpha: 0.6);
    return MouseRegion(
      onHover: (_) => onHover(),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: highlighted ? AppColors.secondary : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(
            children: [
              Icon(command.icon, size: 16, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(command.label, style: TextStyle(fontSize: 13, color: color), overflow: TextOverflow.ellipsis),
              ),
              Text(command.group, style: const TextStyle(fontSize: 11, color: AppColors.mutedForeground)),
              if (command.shortcut != null) ...[
                const SizedBox(width: 10),
                _KeyCap(command.shortcut!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.divider),
      ),
      child: Text(label, style: const TextStyle(fontSize: 10.5, color: AppColors.mutedForeground, fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'monospace'])),
    );
  }
}
