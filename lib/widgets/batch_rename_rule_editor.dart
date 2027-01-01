import 'package:flutter/material.dart';

import '../batch_rename/batch_rename_rule.dart';
import '../theme/app_theme.dart';

/// Port of batch-rename.js's renderRuleEditor(rule) — one inline editor per
/// rule type, wired directly against the rule's field map so edits mutate it
/// in place (the parent dialog just calls setState after each onChanged).
class BatchRenameRuleEditor extends StatelessWidget {
  const BatchRenameRuleEditor({super.key, required this.rule, required this.onChanged});

  final BatchRenameRule rule;
  final VoidCallback onChanged;

  void _set(String key, dynamic value) {
    rule.fields[key] = value;
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    switch (rule.type) {
      case RuleType.findReplace:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row([
              _labeled('Find', _text(rule.str('find'), (v) => _set('find', v))),
              _labeled('Replace', _text(rule.str('replace'), (v) => _set('replace', v))),
            ]),
            _row([
              _checkbox('Regex', rule.boolVal('useRegex'), (v) => _set('useRegex', v)),
              _checkbox('Case sensitive', rule.boolVal('caseSensitive'), (v) => _set('caseSensitive', v)),
            ]),
          ],
        );

      case RuleType.numbering:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row([
              _labeled('Start', _number(rule.intVal('start', 1), (v) => _set('start', v), width: 60)),
              _labeled('Step', _number(rule.intVal('step', 1), (v) => _set('step', v), width: 60)),
              _labeled('Padding', _number(rule.intVal('padding', 3), (v) => _set('padding', v), width: 60)),
            ]),
            _row([
              _labeled('Position', _dropdown(rule.str('position', 'prefix'), const {
                'prefix': 'Prefix',
                'suffix': 'Suffix',
                'replace': 'Replace name',
              }, (v) => _set('position', v))),
              _labeled('Separator', _text(rule.str('separator', '_'), (v) => _set('separator', v), width: 60)),
            ]),
          ],
        );

      case RuleType.caseChange:
        return _row([
          _labeled('Type', _dropdown(rule.str('caseType', 'lower'), const {
            'lower': 'lowercase',
            'upper': 'UPPERCASE',
            'title': 'Title Case',
            'sentence': 'Sentence case',
          }, (v) => _set('caseType', v))),
        ]);

      case RuleType.trim:
        final trimType = rule.str('trimType', 'spaces');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row([
              _labeled('Type', _dropdown(trimType, const {
                'spaces': 'Normalize spaces',
                'leading': 'Leading spaces',
                'trailing': 'Trailing spaces',
                'all-spaces': 'All spaces',
                'custom': 'Custom characters',
              }, (v) => _set('trimType', v))),
            ]),
            if (trimType == 'custom')
              _row([
                _labeled('Characters', _text(rule.str('chars'), (v) => _set('chars', v), hint: 'e.g. _-#')),
              ]),
          ],
        );

      case RuleType.insert:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row([_labeled('Text', _text(rule.str('text'), (v) => _set('text', v)))]),
            _row([
              _labeled('Position', _number(rule.intVal('position', 0), (v) => _set('position', v), width: 60)),
              _checkbox('From end', rule.boolVal('fromEnd'), (v) => _set('fromEnd', v)),
            ]),
          ],
        );

      case RuleType.remove:
        return _row([
          _labeled('From position', _number(rule.intVal('from', 0), (v) => _set('from', v), width: 60)),
          _labeled('Count', _number(rule.intVal('count', 0), (v) => _set('count', v), width: 60)),
        ]);

      case RuleType.replaceSpaces:
        return _row([
          _labeled('Replace with', _text(rule.str('replacement', '_'), (v) => _set('replacement', v), width: 60)),
        ]);

      case RuleType.extension:
        final extAction = rule.str('extAction', 'change');
        return _row([
          _labeled('Action', _dropdown(extAction, const {
            'change': 'Change to',
            'remove': 'Remove',
            'lower': 'Lowercase',
            'upper': 'Uppercase',
          }, (v) => _set('extAction', v))),
          if (extAction == 'change')
            _text(rule.str('newExt'), (v) => _set('newExt', v), hint: '.txt', width: 80),
        ]);

      case RuleType.date:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row([
              _labeled('Format', _text(rule.str('format', 'YYYY-MM-DD'), (v) => _set('format', v))),
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Text('YYYY, MM, DD, hh, mm, ss', style: TextStyle(fontSize: 10.5, color: AppColors.mutedForeground)),
              ),
            ]),
            _row([
              _labeled('Position', _dropdown(rule.str('position', 'prefix'), const {
                'prefix': 'Prefix',
                'suffix': 'Suffix',
              }, (v) => _set('position', v))),
              _labeled('Separator', _text(rule.str('separator', '_'), (v) => _set('separator', v), width: 60)),
            ]),
          ],
        );
    }
  }

  Widget _row(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: children),
      );

  Widget _labeled(String label, Widget field) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.mutedForeground)),
          const SizedBox(width: 6),
          field,
        ],
      );

  Widget _text(String value, ValueChanged<String> onChanged, {String? hint, double width = 140}) {
    return SizedBox(
      width: width,
      height: 28,
      child: TextFormField(
        initialValue: value,
        style: const TextStyle(fontSize: 12.5),
        decoration: InputDecoration(hintText: hint, contentPadding: const EdgeInsets.symmetric(horizontal: 8)),
        onChanged: onChanged,
      ),
    );
  }

  Widget _number(int value, ValueChanged<int> onChanged, {double width = 60}) {
    return SizedBox(
      width: width,
      height: 28,
      child: TextFormField(
        initialValue: value.toString(),
        style: const TextStyle(fontSize: 12.5),
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 8)),
        onChanged: (v) => onChanged(int.tryParse(v) ?? 0),
      ),
    );
  }

  Widget _checkbox(String label, bool value, ValueChanged<bool> onChanged) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 18,
          height: 18,
          child: Checkbox(value: value, onChanged: (v) => onChanged(v ?? false)),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11.5)),
      ],
    );
  }

  Widget _dropdown(String value, Map<String, String> options, ValueChanged<String> onChanged) {
    return SizedBox(
      height: 28,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          dropdownColor: AppColors.popover,
          style: const TextStyle(fontSize: 12.5, color: AppColors.foreground),
          items: [
            for (final entry in options.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}
