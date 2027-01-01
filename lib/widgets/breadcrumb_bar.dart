import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'drop_zone.dart';

/// Navigation row: up / refresh, clickable breadcrumb (each segment is also
/// a drop target, so files can be dropped straight into a parent folder),
/// and the filter box on the right.
class BreadcrumbBar extends StatelessWidget {
  const BreadcrumbBar({
    super.key,
    required this.segments,
    required this.onSegmentTap,
    required this.onUp,
    required this.onRefresh,
    required this.searchFocusNode,
    required this.searchController,
    required this.onSearchChanged,
    this.canGoUp = false,
    this.dropRegistry,
    this.dropHoverKey,
  });

  final List<(String label, String prefix)> segments;
  final ValueChanged<String> onSegmentTap;
  final VoidCallback onUp;
  final VoidCallback onRefresh;
  final FocusNode searchFocusNode;
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final bool canGoUp;
  final FolderDropRegistry? dropRegistry;
  final ValueListenable<String?>? dropHoverKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          _NavButton(icon: Icons.arrow_upward, tooltip: 'Up one level (Backspace)', onPressed: canGoUp ? onUp : null),
          _NavButton(icon: Icons.refresh, tooltip: 'Refresh (F5)', onPressed: onRefresh),
          const SizedBox(width: 6),
          Expanded(
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: AppColors.secondary.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: AppColors.border),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true, // keep the deepest segment visible on long paths
                child: Row(
                  children: [
                    for (var i = 0; i < segments.length; i++) ...[
                      if (i > 0) const Icon(Icons.chevron_right, size: 14, color: AppColors.mutedForeground),
                      FolderDropTarget(
                        folderKey: segments[i].$2,
                        registry: dropRegistry,
                        hoverKey: dropHoverKey,
                        borderRadius: AppRadius.sm,
                        child: _Segment(
                          label: segments[i].$1,
                          isRoot: i == 0,
                          isLast: i == segments.length - 1,
                          onTap: () => onSegmentTap(segments[i].$2),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 220,
            height: 30,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: searchController,
              builder: (context, value, _) => TextField(
                controller: searchController,
                focusNode: searchFocusNode,
                onChanged: onSearchChanged,
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  hintText: 'Filter this folder  (Ctrl+F)',
                  hintStyle: const TextStyle(fontSize: 12, color: AppColors.mutedForeground),
                  prefixIcon: const Icon(Icons.filter_list, size: 15, color: AppColors.mutedForeground),
                  prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 0),
                  suffixIcon: value.text.isEmpty
                      ? null
                      : InkWell(
                          onTap: () {
                            searchController.clear();
                            onSearchChanged('');
                          },
                          child: const Icon(Icons.close, size: 14, color: AppColors.mutedForeground),
                        ),
                  suffixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 0),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.label, required this.isRoot, required this.isLast, required this.onTap});
  final String label;
  final bool isRoot;
  final bool isLast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = isLast ? AppColors.foreground : AppColors.mutedForeground;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: isRoot
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.home_outlined, size: 15, color: color),
                  const SizedBox(width: 4),
                  Text('Root', style: TextStyle(fontSize: 12.5, color: color, fontWeight: isLast ? FontWeight.w500 : FontWeight.normal)),
                ],
              )
            : Text(
                label,
                style: TextStyle(fontSize: 12.5, color: color, fontWeight: isLast ? FontWeight.w500 : FontWeight.normal),
              ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      splashRadius: 16,
    );
  }
}
