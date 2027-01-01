import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum ToastType { info, success, error }

/// Centralized toast helper, replacing manager.js's toast() (3s auto-dismiss
/// bubble). Wraps ScaffoldMessenger so every call site gets consistent
/// styling instead of constructing SnackBars ad hoc.
class AppToast {
  AppToast._();

  /// Attached to MaterialApp so code without a BuildContext (transfer
  /// completion, MCP-initiated work) can still show a toast.
  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  static void showGlobal(String message, {ToastType type = ToastType.info}) {
    final messenger = messengerKey.currentState;
    if (messenger != null) messenger.showSnackBar(_snackBar(message, type));
  }

  static void show(BuildContext context, String message, {ToastType type = ToastType.info}) {
    ScaffoldMessenger.of(context).showSnackBar(_snackBar(message, type));
  }

  static SnackBar _snackBar(String message, ToastType type) {
    Color background;
    switch (type) {
      case ToastType.success:
        background = AppColors.success;
      case ToastType.error:
        background = AppColors.destructive;
      case ToastType.info:
        background = AppColors.secondary;
    }

    return SnackBar(
        content: Text(
          message,
          style: TextStyle(
            color: type == ToastType.info ? AppColors.foreground : AppColors.primaryForeground,
            fontSize: 13,
          ),
        ),
        backgroundColor: background,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      );
  }
}
