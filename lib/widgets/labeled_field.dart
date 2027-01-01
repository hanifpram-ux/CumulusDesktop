import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../servers/protocol_info.dart';
import '../theme/app_theme.dart';

class LabeledField extends StatefulWidget {
  const LabeledField({
    super.key,
    required this.config,
    required this.controller,
  });

  final FieldConfig config;
  final TextEditingController controller;

  @override
  State<LabeledField> createState() => _LabeledFieldState();
}

class _LabeledFieldState extends State<LabeledField> {
  bool _obscure = true;

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(dialogTitle: 'Choose ${widget.config.label}');
    final path = result?.files.single.path;
    if (path != null) widget.controller.text = path;
  }

  Widget _buildChoice() {
    final choices = widget.config.choices;
    if (!choices.containsKey(widget.controller.text)) widget.controller.text = choices.keys.first;
    return DropdownButtonFormField<String>(
      initialValue: widget.controller.text,
      dropdownColor: AppColors.popover,
      style: const TextStyle(fontSize: 13.5, color: AppColors.foreground),
      decoration: const InputDecoration(),
      items: [
        for (final entry in choices.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      onChanged: (value) {
        if (value != null) setState(() => widget.controller.text = value);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isPassword = widget.config.type == FieldType.password;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              text: widget.config.label,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.foreground),
              children: [
                if (widget.config.required)
                  const TextSpan(text: ' *', style: TextStyle(color: AppColors.destructive)),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: AppSizes.formInputHeight,
            child: widget.config.type == FieldType.choice ? _buildChoice() : TextField(
              controller: widget.controller,
              obscureText: isPassword && _obscure,
              style: const TextStyle(fontSize: 13.5, color: AppColors.foreground),
              decoration: InputDecoration(
                hintText: widget.config.placeholder,
                suffixIcon: isPassword
                    ? IconButton(
                        icon: Icon(
                          _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                          size: 16,
                          color: AppColors.mutedForeground,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      )
                    : widget.config.type == FieldType.filePath
                        ? IconButton(
                            icon: const Icon(Icons.folder_open_outlined, size: 16, color: AppColors.mutedForeground),
                            tooltip: 'Browse',
                            onPressed: _pickFile,
                          )
                        : null,
              ),
            ),
          ),
          if (widget.config.choiceWarnings[widget.controller.text] case final warning?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(warning, style: const TextStyle(fontSize: 11.5, color: AppColors.warning)),
            ),
          if (widget.config.hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                widget.config.hint!,
                style: const TextStyle(fontSize: 11.5, color: AppColors.mutedForeground),
              ),
            ),
        ],
      ),
    );
  }
}
