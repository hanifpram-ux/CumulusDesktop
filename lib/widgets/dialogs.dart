import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Reusable single-line text-input dialog for rename / new folder, replacing
/// manager.js's native prompt()/inline-rename-input with a proper dialog.
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  required String initialValue,
  String? hint,
  String confirmLabel = 'OK',
  bool selectBaseName = false,
}) async {
  final controller = TextEditingController(text: initialValue);
  // For renames, pre-select the name without its extension (like Explorer),
  // so typing replaces "report" but keeps ".pdf".
  final dot = initialValue.lastIndexOf('.');
  controller.selection = TextSelection(
    baseOffset: 0,
    extentOffset: selectBaseName && dot > 0 ? dot : initialValue.length,
  );
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppColors.popover,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      title: Text(title, style: const TextStyle(fontSize: 15)),
      content: SizedBox(
        width: 320,
        child: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
}

/// Confirm/delete dialog, mirroring #confirm-modal.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  bool danger = true,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppColors.popover,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      title: Text(title, style: const TextStyle(fontSize: 15)),
      content: Text(message, style: const TextStyle(color: AppColors.mutedForeground, fontSize: 13)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel, style: TextStyle(color: danger ? AppColors.destructive : AppColors.foreground)),
        ),
      ],
    ),
  );
  return result ?? false;
}

enum ConflictAction { skip, rename, replace }

class ConflictResolution {
  const ConflictResolution({required this.action, this.newName, required this.applyToAll});
  final ConflictAction action;
  final String? newName;
  final bool applyToAll;
}

/// Skip/Rename/Replace conflict dialog, mirroring #conflict-modal's
/// resolveConflictViaModal — used by the clipboard paste flow (stage 7).
Future<ConflictResolution?> showConflictDialog(
  BuildContext context, {
  required String conflictingName,
  required bool isFolder,
}) async {
  final ext = conflictingName.contains('.') ? '.${conflictingName.split('.').last}' : '';
  final base = ext.isNotEmpty ? conflictingName.substring(0, conflictingName.length - ext.length) : conflictingName;
  final renameController = TextEditingController(text: '$base (1)$ext');
  var showRenameField = false;
  var applyToAll = false;

  return showDialog<ConflictResolution>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        return AlertDialog(
          backgroundColor: AppColors.popover,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
          title: const Text('Item already exists', style: TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('"$conflictingName" already exists in this folder.', style: const TextStyle(fontSize: 13)),
                if (showRenameField) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: renameController,
                    autofocus: true,
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Checkbox(
                      value: applyToAll,
                      onChanged: (v) => setState(() => applyToAll = v ?? false),
                    ),
                    const Text('Apply to all remaining conflicts', style: TextStyle(fontSize: 12.5)),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(
                context,
                ConflictResolution(action: ConflictAction.skip, applyToAll: applyToAll),
              ),
              child: const Text('Skip'),
            ),
            TextButton(
              onPressed: () {
                if (!showRenameField) {
                  setState(() => showRenameField = true);
                  return;
                }
                Navigator.pop(
                  context,
                  ConflictResolution(
                    action: ConflictAction.rename,
                    newName: renameController.text.trim().isEmpty ? conflictingName : renameController.text.trim(),
                    applyToAll: applyToAll,
                  ),
                );
              },
              child: const Text('Rename'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(
                context,
                ConflictResolution(action: ConflictAction.replace, applyToAll: applyToAll),
              ),
              child: const Text('Replace', style: TextStyle(color: AppColors.destructive)),
            ),
          ],
        );
      },
    ),
  );
}
