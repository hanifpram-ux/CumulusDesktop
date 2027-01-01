import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Tracks which on-screen widgets represent remote folders, so an OS
/// drag-and-drop hovering over a folder row/card (or breadcrumb segment) can
/// upload straight into that folder instead of the one currently open.
///
/// desktop_drop only reports a pointer position for the whole window, so we
/// hit-test that position against the registered widgets ourselves. Only
/// built (i.e. visible) rows are registered, which keeps this cheap.
class FolderDropRegistry {
  final Map<BuildContext, String> _targets = {};

  void register(BuildContext context, String folderKey) => _targets[context] = folderKey;

  void unregister(BuildContext context) => _targets.remove(context);

  /// Returns the folder key under [globalPosition], if any.
  String? folderAt(Offset globalPosition) {
    for (final entry in _targets.entries) {
      final box = entry.key.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.contains(globalPosition)) return entry.value;
    }
    return null;
  }
}

/// Registers [child] as a drop target for [folderKey] and highlights it while
/// a drag hovers over it.
class FolderDropTarget extends StatefulWidget {
  const FolderDropTarget({
    super.key,
    required this.folderKey,
    required this.registry,
    required this.hoverKey,
    required this.child,
    this.borderRadius = 0,
  });

  final String folderKey;
  final FolderDropRegistry? registry;
  final ValueListenable<String?>? hoverKey;
  final Widget child;
  final double borderRadius;

  @override
  State<FolderDropTarget> createState() => _FolderDropTargetState();
}

class _FolderDropTargetState extends State<FolderDropTarget> {
  @override
  void initState() {
    super.initState();
    widget.registry?.register(context, widget.folderKey);
  }

  @override
  void didUpdateWidget(covariant FolderDropTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry || oldWidget.folderKey != widget.folderKey) {
      oldWidget.registry?.unregister(context);
      widget.registry?.register(context, widget.folderKey);
    }
  }

  @override
  void dispose() {
    widget.registry?.unregister(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hoverKey = widget.hoverKey;
    if (hoverKey == null) return widget.child;
    return ValueListenableBuilder<String?>(
      valueListenable: hoverKey,
      child: widget.child,
      builder: (context, hovered, child) {
        final active = hovered == widget.folderKey;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          foregroundDecoration: active
              ? BoxDecoration(
                  color: AppColors.info.withValues(alpha: 0.14),
                  border: Border.all(color: AppColors.info, width: 1.5),
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                )
              : null,
          child: child,
        );
      },
    );
  }
}

/// Full-window overlay shown while files are dragged over Cumulus.
class DropOverlay extends StatelessWidget {
  const DropOverlay({super.key, required this.targetLabel, required this.intoFolder});

  /// Where the drop will land, e.g. "/photos/2024/".
  final String targetLabel;

  /// True when hovering a specific folder row rather than the open folder —
  /// the backdrop stays light so the highlighted row remains visible.
  final bool intoFolder;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        color: AppColors.background.withValues(alpha: intoFolder ? 0.15 : 0.72),
        padding: const EdgeInsets.all(10),
        child: CustomPaint(
          painter: _DashedBorderPainter(color: intoFolder ? AppColors.info.withValues(alpha: 0.5) : AppColors.info),
          child: Align(
            alignment: intoFolder ? Alignment.bottomCenter : Alignment.center,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                decoration: BoxDecoration(
                  color: AppColors.popover,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(color: AppColors.info),
                  boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 24, offset: Offset(0, 8))],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(intoFolder ? Icons.drive_folder_upload_outlined : Icons.cloud_upload_outlined,
                        size: intoFolder ? 22 : 30, color: AppColors.info),
                    const SizedBox(width: 14),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          intoFolder ? 'Drop to upload into this folder' : 'Drop files or folders to upload',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(targetLabel, style: const TextStyle(fontSize: 12.5, color: AppColors.mutedForeground)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(AppRadius.lg + 4));
    final path = Path()..addRRect(rrect);
    const dash = 10.0;
    const gap = 6.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dash, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance = end + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) => oldDelegate.color != color;
}

/// Big call-to-action shown in an empty folder: drop zone plus the main
/// "get content in here" buttons, so a new user never faces a blank pane.
class EmptyFolderDropZone extends StatelessWidget {
  const EmptyFolderDropZone({
    super.key,
    required this.onUploadFiles,
    required this.onUploadFolder,
    required this.onNewFolder,
    this.filtered = false,
  });

  final VoidCallback onUploadFiles;
  final VoidCallback onUploadFolder;
  final VoidCallback onNewFolder;

  /// The folder isn't empty, the filter just matches nothing.
  final bool filtered;

  @override
  Widget build(BuildContext context) {
    if (filtered) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off, size: 36, color: AppColors.mutedForeground),
            SizedBox(height: 8),
            Text('No items match the filter', style: TextStyle(color: AppColors.mutedForeground, fontSize: 13)),
          ],
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: CustomPaint(
          painter: _DashedBorderPainter(color: AppColors.divider),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 520),
            padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 36),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: AppColors.secondary, borderRadius: BorderRadius.circular(28)),
                  child: const Icon(Icons.cloud_upload_outlined, size: 28, color: AppColors.foreground),
                ),
                const SizedBox(height: 16),
                const Text('This folder is empty', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                const Text(
                  'Drag & drop files or folders here to upload them,\nor use the buttons below.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppColors.mutedForeground),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    _CtaButton(icon: Icons.upload_file_outlined, label: 'Upload files', primary: true, onTap: onUploadFiles),
                    _CtaButton(icon: Icons.drive_folder_upload_outlined, label: 'Upload folder', onTap: onUploadFolder),
                    _CtaButton(icon: Icons.create_new_folder_outlined, label: 'New folder', onTap: onNewFolder),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CtaButton extends StatelessWidget {
  const _CtaButton({required this.icon, required this.label, required this.onTap, this.primary = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? AppColors.primaryForeground : AppColors.foreground;
    return Material(
      color: primary ? AppColors.primary : AppColors.secondary,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 8),
              Text(label, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }
}
