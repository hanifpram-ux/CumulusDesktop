import 'package:flutter/material.dart';

/// Zinc dark palette matching the original Cumulus extension's shadcn/ui theme.
class AppColors {
  AppColors._();

  static const background = Color(0xFF09090B);
  static const foreground = Color(0xFFFAFAFA);
  static const card = Color(0xFF09090B);
  static const cardForeground = Color(0xFFFAFAFA);
  static const popover = Color(0xFF09090B);
  static const popoverForeground = Color(0xFFFAFAFA);
  static const primary = Color(0xFFFAFAFA);
  static const primaryForeground = Color(0xFF18181B);
  static const primaryHover = Color(0xFFE4E4E7);
  static const secondary = Color(0xFF27272A);
  static const secondaryForeground = Color(0xFFFAFAFA);
  static const muted = Color(0xFF27272A);
  static const mutedForeground = Color(0xFFA1A1AA);
  static const accent = Color(0xFF27272A);
  static const accentForeground = Color(0xFFFAFAFA);
  static const destructive = Color(0xFFEF4444);
  static const destructiveForeground = Color(0xFFFAFAFA);
  static const border = Color(0xFF27272A);
  static const divider = Color(0xFF3F3F46);
  static const input = Color(0xFF27272A);
  static const ring = Color(0xFFD4D4D8);

  static const success = Color(0xFF22C55E);
  static const successForeground = Color(0xFF09090B);
  static const warning = Color(0xFFF59E0B);
  static const warningForeground = Color(0xFF09090B);
  static const info = Color(0xFF3B82F6);
  static const infoForeground = Color(0xFFFAFAFA);

  static const scrollbarThumb = Color(0xFF27272A);
  static const scrollbarThumbHover = Color(0xFF3F3F46);
  static const modalBackdrop = Color(0xCC000000);
}

/// Spacing / radius scale matching --radius: 0.5rem (8px).
class AppRadius {
  AppRadius._();

  static const lg = 8.0;
  static const md = 6.0;
  static const sm = 4.0;
  static const pill = 9999.0;
}

class AppSizes {
  AppSizes._();

  static const controlHeight = 32.0;
  static const formInputHeight = 36.0;
  static const smallControlHeight = 28.0;
  static const iconButtonSize = 24.0;
}

ThemeData buildCumulusTheme() {
  const colorScheme = ColorScheme.dark(
    surface: AppColors.background,
    onSurface: AppColors.foreground,
    primary: AppColors.primary,
    onPrimary: AppColors.primaryForeground,
    secondary: AppColors.secondary,
    onSecondary: AppColors.secondaryForeground,
    error: AppColors.destructive,
    onError: AppColors.destructiveForeground,
    outline: AppColors.border,
  );

  const fontFamily = 'Segoe UI';
  const fontFamilyFallback = [
    'Noto Sans',
    'Helvetica',
    'Arial',
    'sans-serif',
  ];

  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: AppColors.background,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    canvasColor: AppColors.background,
    dividerColor: AppColors.border,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: AppColors.foreground, fontSize: 14, height: 1.5),
      bodySmall: TextStyle(color: AppColors.mutedForeground, fontSize: 12.5, height: 1.4),
      titleMedium: TextStyle(
        color: AppColors.foreground,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.025,
      ),
      titleLarge: TextStyle(
        color: AppColors.foreground,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.025,
      ),
    ),
    iconTheme: const IconThemeData(color: AppColors.foreground, size: 18),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.popover,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
    ),
    cardTheme: CardThemeData(
      color: AppColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: const BorderSide(color: AppColors.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.input,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      hintStyle: const TextStyle(color: AppColors.mutedForeground, fontSize: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: const BorderSide(color: AppColors.ring, width: 1.5),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.primaryForeground,
        disabledBackgroundColor: AppColors.primary.withValues(alpha: 0.5),
        disabledForegroundColor: AppColors.primaryForeground.withValues(alpha: 0.7),
        elevation: 0,
        minimumSize: const Size(0, AppSizes.controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, letterSpacing: -0.01),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.foreground,
        side: const BorderSide(color: AppColors.border),
        minimumSize: const Size(0, AppSizes.controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, letterSpacing: -0.01),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.foreground,
        minimumSize: const Size(0, AppSizes.controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(AppColors.scrollbarThumb),
      thickness: WidgetStateProperty.all(6),
      radius: const Radius.circular(AppRadius.pill),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return AppColors.primary;
        return Colors.transparent;
      }),
      checkColor: WidgetStateProperty.all(AppColors.primaryForeground),
      side: const BorderSide(color: AppColors.border, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStateProperty.all(AppColors.popover),
        surfaceTintColor: WidgetStateProperty.all(Colors.transparent),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            side: const BorderSide(color: AppColors.border),
          ),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.popover,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: const BorderSide(color: AppColors.border),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: AppColors.secondary,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      textStyle: const TextStyle(color: AppColors.foreground, fontSize: 12),
    ),
  );
}
