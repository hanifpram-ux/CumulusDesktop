import 'package:flutter/material.dart';

import '../batch_rename/batch_rename_engine.dart';
import '../batch_rename/batch_rename_rule.dart';
import '../batch_rename/batch_rename_state.dart';
import '../state/file_manager_state.dart';
import '../storage/storage_client.dart';
import '../storage/storage_models.dart';
import '../theme/app_theme.dart';
import '../widgets/app_button.dart';
import '../widgets/batch_rename_rule_editor.dart';

class BatchRenameApplyResult {
  const BatchRenameApplyResult({required this.renamed, required this.failed});
  final int renamed;
  final int failed;
}

/// Port of manager.js's batch-rename modal + apply flow: scope selector,
/// stackable rule list (add/reorder/toggle/remove), live preview table
/// (capped display, matches applyRules exactly since it's the same pure
/// function), and Apply performing renameObject sequentially.
class BatchRenameDialog extends StatefulWidget {
  const BatchRenameDialog({super.key, required this.data, required this.client});

  final FileManagerData data;
  final StorageClient client;

  @override
  State<BatchRenameDialog> createState() => _BatchRenameDialogState();

  static Future<BatchRenameApplyResult?> show(
    BuildContext context, {
    required FileManagerData data,
    required StorageClient client,
  }) {
    return showDialog<BatchRenameApplyResult>(
      context: context,
      builder: (context) => BatchRenameDialog(data: data, client: client),
    );
  }
}

class _BatchRenameDialogState extends State<BatchRenameDialog> {
  BatchRenameScope _scope = BatchRenameScope.selected;
  final List<BatchRenameRule> _rules = [];
  int _nextRuleId = 0;
  bool _applying = false;

  List<({String key, String name})> get _scopedFiles {
    final data = widget.data;
    Iterable<StorageFile> files;
    if (_scope == BatchRenameScope.selected && data.selectedKeys.isNotEmpty) {
      files = data.files.where((f) => data.selectedKeys.contains(f.key));
    } else {
      files = data.files;
    }
    return files.map((f) => (key: f.key, name: _nameOf(f.key))).toList();
  }

  String _nameOf(String key) {
    final trimmed = key.endsWith('/') ? key.substring(0, key.length - 1) : key;
    final parts = trimmed.split('/');
    return parts.isEmpty ? trimmed : parts.last;
  }

  void _addRule(RuleType type) {
    final info = ruleTypeInfo(type);
    setState(() {
      _rules.add(BatchRenameRule(id: _nextRuleId++, type: type, fields: Map.of(info.defaults)));
    });
  }

  void _removeRule(int id) {
    setState(() => _rules.removeWhere((r) => r.id == id));
  }

  void _moveRule(int index, int delta) {
    final newIndex = index + delta;
    if (newIndex < 0 || newIndex >= _rules.length) return;
    setState(() {
      final rule = _rules.removeAt(index);
      _rules.insert(newIndex, rule);
    });
  }

  Future<void> _apply() async {
    final files = _scopedFiles;
    final preview = BatchRenameEngine.applyRules(files, _rules).where((p) => p.changed).toList();
    if (preview.isEmpty) {
      Navigator.pop(context, const BatchRenameApplyResult(renamed: 0, failed: 0));
      return;
    }

    setState(() => _applying = true);
    var renamed = 0;
    var failed = 0;
    for (final item in preview) {
      final parentEnd = item.key.length - item.name.length;
      final parentPrefix = parentEnd > 0 ? item.key.substring(0, parentEnd) : '';
      final newKey = '$parentPrefix${item.newName}';
      try {
        await widget.client.renameObject(item.key, newKey);
        renamed++;
      } catch (_) {
        failed++;
      }
    }

    if (!mounted) return;
    Navigator.pop(context, BatchRenameApplyResult(renamed: renamed, failed: failed));
  }

  @override
  Widget build(BuildContext context) {
    final files = _scopedFiles;
    final preview = BatchRenameEngine.applyRules(files, _rules);
    final changedCount = preview.where((p) => p.changed).length;
    final displayed = preview.take(50).toList();

    return Dialog(
      backgroundColor: AppColors.popover,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Batch Rename', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Scope:', style: TextStyle(fontSize: 12.5, color: AppColors.mutedForeground)),
                  const SizedBox(width: 8),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<BatchRenameScope>(
                      value: _scope,
                      dropdownColor: AppColors.popover,
                      style: const TextStyle(fontSize: 12.5, color: AppColors.foreground),
                      items: [
                        DropdownMenuItem(
                          value: BatchRenameScope.selected,
                          child: Text('Selected (${widget.data.selectedKeys.length})'),
                        ),
                        DropdownMenuItem(
                          value: BatchRenameScope.current,
                          child: Text('Current folder (${widget.data.files.length})'),
                        ),
                      ],
                      onChanged: (v) => setState(() => _scope = v ?? _scope),
                    ),
                  ),
                  const Spacer(),
                  Text('$changedCount will be renamed', style: const TextStyle(fontSize: 12, color: AppColors.mutedForeground)),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                flex: 3,
                child: ListView(
                  children: [
                    for (var i = 0; i < _rules.length; i++) _ruleCard(i),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<RuleType>(
                        isExpanded: true,
                        hint: const Text('+ Add rule...', style: TextStyle(fontSize: 12.5)),
                        dropdownColor: AppColors.popover,
                        style: const TextStyle(fontSize: 12.5, color: AppColors.foreground),
                        items: [
                          for (final info in availableRuleTypes)
                            DropdownMenuItem(value: info.type, child: Text('${info.icon}  ${info.label}')),
                        ],
                        onChanged: (v) {
                          if (v != null) _addRule(v);
                        },
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 8),
              Text('Preview', style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Expanded(
                flex: 2,
                child: ListView.builder(
                  itemCount: displayed.length + (preview.length > 50 ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index >= displayed.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('...and ${preview.length - 50} more', style: const TextStyle(fontSize: 11.5, color: AppColors.mutedForeground)),
                      );
                    }
                    final p = displayed[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(child: Text(p.name, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis)),
                          const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward, size: 12, color: AppColors.mutedForeground)),
                          Expanded(
                            child: Text(
                              p.newName,
                              style: TextStyle(
                                fontSize: 12,
                                color: p.changed ? AppColors.success : AppColors.mutedForeground,
                                fontWeight: p.changed ? FontWeight.w600 : FontWeight.normal,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  AppButton(
                    label: _applying ? 'Applying...' : 'Apply',
                    variant: AppButtonVariant.primary,
                    loading: _applying,
                    onPressed: (_applying || changedCount == 0) ? null : _apply,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ruleCard(int index) {
    final rule = _rules[index];
    final info = ruleTypeInfo(rule.type);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Checkbox(
                value: rule.enabled,
                onChanged: (v) => setState(() => rule.enabled = v ?? true),
              ),
              Text(info.icon, style: const TextStyle(fontSize: 13)),
              const SizedBox(width: 6),
              Text(info.label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
              const Spacer(),
              IconButton(
                onPressed: index == 0 ? null : () => _moveRule(index, -1),
                icon: const Icon(Icons.arrow_upward, size: 14),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: index == _rules.length - 1 ? null : () => _moveRule(index, 1),
                icon: const Icon(Icons.arrow_downward, size: 14),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => _removeRule(rule.id),
                icon: const Icon(Icons.close, size: 14, color: AppColors.destructive),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          if (rule.enabled)
            Padding(
              padding: const EdgeInsets.only(left: 34, top: 4),
              child: BatchRenameRuleEditor(rule: rule, onChanged: () => setState(() {})),
            ),
        ],
      ),
    );
  }
}
