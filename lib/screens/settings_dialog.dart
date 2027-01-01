import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../servers/protocol_info.dart';
import '../servers/server_config.dart';
import '../servers/server_providers.dart';
import '../state/file_manager_state.dart';
import '../theme/app_theme.dart';
import '../widgets/app_button.dart';
import '../widgets/app_toast.dart';
import '../widgets/labeled_field.dart';

/// Port of manager.js's settings modal: edit the active server's connection
/// fields (no protocol switch, no test-connection step — Save reconnects
/// immediately), mirroring #settings-modal.
class SettingsDialog extends ConsumerStatefulWidget {
  const SettingsDialog({super.key, required this.server});

  final ServerConfig server;

  static Future<void> show(BuildContext context, {required ServerConfig server}) {
    return showDialog(
      context: context,
      builder: (context) => SettingsDialog(server: server),
    );
  }

  @override
  ConsumerState<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends ConsumerState<SettingsDialog> {
  late final TextEditingController _nameController;
  final Map<String, TextEditingController> _fieldControllers = {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.server.name);
    final info = ProtocolRegistry.infoFor(widget.server.protocol);
    for (final fieldName in info.fields) {
      final value = fieldName == 'customDomain' ? widget.server.customDomain : widget.server.field(fieldName);
      _fieldControllers[fieldName] = TextEditingController(text: value);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    for (final c in _fieldControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final info = ProtocolRegistry.infoFor(widget.server.protocol);
    final fields = <String, String>{};
    for (final fieldName in info.fields) {
      if (fieldName == 'customDomain') continue;
      fields[fieldName] = _fieldControllers[fieldName]?.text.trim() ?? '';
    }

    final updated = widget.server.copyWith(
      name: _nameController.text.trim(),
      updatedAt: DateTime.now(),
      customDomain: _fieldControllers['customDomain']?.text.trim() ?? widget.server.customDomain,
      fields: fields,
    );

    await ref.read(serverListProvider.notifier).updateServer(updated);
    await ref.read(activeServerProvider.notifier).connect(updated.id);
    await ref.read(fileManagerProvider.notifier).connect(updated);

    if (!mounted) return;
    Navigator.pop(context);
    AppToast.show(context, 'Settings saved', type: ToastType.success);
  }

  @override
  Widget build(BuildContext context) {
    final info = ProtocolRegistry.infoFor(widget.server.protocol);

    return Dialog(
      backgroundColor: AppColors.popover,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Server Settings', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 16),
                LabeledField(
                  config: const FieldConfig(label: 'Server Name', type: FieldType.text, placeholder: '', required: false),
                  controller: _nameController,
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Protocol', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 6),
                      Container(
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.centerLeft,
                        decoration: BoxDecoration(
                          color: AppColors.input.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(info.name, style: const TextStyle(fontSize: 13.5, color: AppColors.mutedForeground)),
                      ),
                    ],
                  ),
                ),
                for (final fieldName in info.fields)
                  if (ProtocolRegistry.fieldConfig[fieldName] != null)
                    LabeledField(
                      config: ProtocolRegistry.fieldConfig[fieldName]!,
                      controller: _fieldControllers[fieldName]!,
                    ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                    const SizedBox(width: 8),
                    AppButton(
                      label: _saving ? 'Saving...' : 'Save',
                      variant: AppButtonVariant.primary,
                      loading: _saving,
                      onPressed: _saving ? null : _save,
                    ),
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
