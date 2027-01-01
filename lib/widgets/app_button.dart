import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum AppButtonVariant { primary, secondary, danger, ghost }

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = AppButtonVariant.secondary,
    this.loading = false,
    this.icon,
    this.expand = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final bool loading;
  final IconData? icon;
  final bool expand;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null || loading;

    Color bg;
    Color fg;
    Color? border;
    switch (variant) {
      case AppButtonVariant.primary:
        bg = AppColors.primary;
        fg = AppColors.primaryForeground;
        border = null;
      case AppButtonVariant.secondary:
        bg = AppColors.secondary;
        fg = AppColors.foreground;
        border = AppColors.border;
      case AppButtonVariant.danger:
        bg = AppColors.destructive;
        fg = AppColors.destructiveForeground;
        border = null;
      case AppButtonVariant.ghost:
        bg = Colors.transparent;
        fg = AppColors.foreground;
        border = AppColors.border;
    }

    final iconSize = compact ? 13.0 : 15.0;
    final fontSize = compact ? 12.5 : 13.5;
    final height = compact ? AppSizes.smallControlHeight : AppSizes.controlHeight;
    final hPad = compact ? 10.0 : 14.0;
    final gap = compact ? 6.0 : 8.0;

    final child = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (loading)
          SizedBox(
            width: iconSize,
            height: iconSize,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        else if (icon != null)
          Icon(icon, size: iconSize, color: fg),
        if (loading || icon != null) SizedBox(width: gap),
        Text(label, style: TextStyle(color: fg, fontSize: fontSize, fontWeight: FontWeight.w500)),
      ],
    );

    final button = Material(
      color: disabled ? bg.withValues(alpha: 0.5) : bg,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        onTap: disabled ? null : onPressed,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Container(
          height: height,
          padding: EdgeInsets.symmetric(horizontal: hPad),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: border != null ? Border.all(color: border) : null,
          ),
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );

    if (expand) {
      return SizedBox(width: double.infinity, height: height, child: button);
    }
    return IntrinsicWidth(child: button);
  }
}
