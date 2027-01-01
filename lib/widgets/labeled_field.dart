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
            child: TextField(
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
                    : null,
              ),
            ),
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
