import 'batch_rename_rule.dart';

class RenamePreview {
  const RenamePreview({required this.key, required this.name, required this.newName});
  final String key;
  final String name;
  final String newName;

  bool get changed => name != newName;
}

/// Port of batch-rename.js's BatchRename.applyRules — a pure function so it's
/// safe to call on every keystroke for the live preview and again at apply
/// time. Faithfully reproduces the original's quirk: the `extension` rule
/// type returns immediately with `baseName + newExt`, so any rule placed
/// after an extension rule in the stack never runs for that file. This is
/// preserved rather than "fixed" since changing it would be a behavior change,
/// not a straight port.
class BatchRenameEngine {
  BatchRenameEngine._();

  static List<RenamePreview> applyRules(List<({String key, String name})> files, List<BatchRenameRule> rules) {
    final results = <RenamePreview>[];

    for (var index = 0; index < files.length; index++) {
      final file = files[index];
      final name = file.name;
      final dotIndex = name.lastIndexOf('.');
      final hasExt = name.contains('.');
      final ext = hasExt ? name.substring(dotIndex) : '';
      var baseName = hasExt ? name.substring(0, dotIndex) : name;

      String? earlyReturn;

      for (final rule in rules) {
        if (!rule.enabled) continue;

        switch (rule.type) {
          case RuleType.findReplace:
            baseName = _applyFindReplace(baseName, rule);
          case RuleType.numbering:
            baseName = _applyNumbering(baseName, rule, index);
          case RuleType.caseChange:
            baseName = _applyCase(baseName, rule);
          case RuleType.trim:
            baseName = _applyTrim(baseName, rule);
          case RuleType.insert:
            baseName = _applyInsert(baseName, rule);
          case RuleType.remove:
            baseName = _applyRemove(baseName, rule);
          case RuleType.replaceSpaces:
            baseName = baseName.replaceAll(RegExp(r'\s+'), rule.str('replacement', '_'));
          case RuleType.extension:
            final result = _applyExtension(baseName, ext, rule);
            if (result != null) {
              earlyReturn = result;
            }
          case RuleType.date:
            baseName = _applyDate(baseName, rule);
        }

        if (earlyReturn != null) break;
      }

      results.add(RenamePreview(key: file.key, name: name, newName: earlyReturn ?? (baseName + ext)));
    }

    return results;
  }

  static String _applyFindReplace(String baseName, BatchRenameRule rule) {
    final find = rule.str('find');
    final replace = rule.str('replace');
    final useRegex = rule.boolVal('useRegex');
    final caseSensitive = rule.boolVal('caseSensitive');

    if (useRegex) {
      try {
        final re = RegExp(find, caseSensitive: caseSensitive);
        return baseName.replaceAll(re, replace);
      } catch (_) {
        return baseName; // invalid regex silently no-ops, matching the original
      }
    }

    // Note: an empty `find` matches JS's String.split("").join(replace) behavior
    // (inserts `replace` between every character) — preserved as-is, not "fixed",
    // since this is a faithful port of the original's (arguably buggy) logic.
    if (caseSensitive) {
      return baseName.split(find).join(replace);
    }
    if (find.isEmpty) {
      return baseName.split('').join(replace);
    }
    final escaped = RegExp.escape(find);
    final re = RegExp(escaped, caseSensitive: false);
    return baseName.replaceAll(re, replace);
  }

  static String _applyNumbering(String baseName, BatchRenameRule rule, int index) {
    final start = rule.intVal('start', 1);
    final step = rule.intVal('step', 1);
    final padding = rule.intVal('padding', 1);
    final num = start + index * step;
    final numStr = num.toString().padLeft(padding, '0');
    final separator = rule.str('separator', '_');
    final position = rule.str('position', 'prefix');

    switch (position) {
      case 'prefix':
        return '$numStr$separator$baseName';
      case 'suffix':
        return '$baseName$separator$numStr';
      case 'replace':
        return numStr;
      default:
        return baseName;
    }
  }

  static String _applyCase(String baseName, BatchRenameRule rule) {
    switch (rule.str('caseType')) {
      case 'lower':
        return baseName.toLowerCase();
      case 'upper':
        return baseName.toUpperCase();
      case 'title':
        return baseName.replaceAllMapped(RegExp(r'\w\S*'), (m) {
          final word = m.group(0)!;
          return word[0].toUpperCase() + word.substring(1).toLowerCase();
        });
      case 'sentence':
        if (baseName.isEmpty) return baseName;
        return baseName[0].toUpperCase() + baseName.substring(1).toLowerCase();
      default:
        return baseName;
    }
  }

  static String _applyTrim(String baseName, BatchRenameRule rule) {
    switch (rule.str('trimType')) {
      case 'spaces':
        return baseName.trim().replaceAll(RegExp(r'\s+'), ' ');
      case 'leading':
        return baseName.replaceFirst(RegExp(r'^\s+'), '');
      case 'trailing':
        return baseName.replaceFirst(RegExp(r'\s+$'), '');
      case 'all-spaces':
        return baseName.replaceAll(RegExp(r'\s+'), '');
      case 'custom':
        final chars = rule.str('chars');
        if (chars.isEmpty) return baseName;
        final escaped = RegExp.escape(chars);
        return baseName.replaceAll(RegExp('[$escaped]'), '');
      default:
        return baseName;
    }
  }

  static String _applyInsert(String baseName, BatchRenameRule rule) {
    final pos = rule.intVal('position', 0);
    final text = rule.str('text');
    final fromEnd = rule.boolVal('fromEnd');

    if (fromEnd) {
      final insertAt = (baseName.length - pos).clamp(0, baseName.length);
      return baseName.substring(0, insertAt) + text + baseName.substring(insertAt);
    }
    final insertAt = pos.clamp(0, baseName.length);
    return baseName.substring(0, insertAt) + text + baseName.substring(insertAt);
  }

  static String _applyRemove(String baseName, BatchRenameRule rule) {
    final from = rule.intVal('from', 0);
    final count = rule.intVal('count', 0);
    if (count > 0 && from < baseName.length) {
      final end = (from + count).clamp(0, baseName.length);
      return baseName.substring(0, from) + baseName.substring(end);
    }
    return baseName;
  }

  /// Returns the full new name (baseName + new extension) if the extension
  /// rule applies, or null if extAction is unrecognized (falls through).
  static String? _applyExtension(String baseName, String ext, BatchRenameRule rule) {
    switch (rule.str('extAction')) {
      case 'change':
        final newExt = rule.str('newExt');
        if (newExt.isEmpty) return null;
        final normalized = newExt.startsWith('.') ? newExt : '.$newExt';
        return baseName + normalized;
      case 'remove':
        return baseName;
      case 'lower':
        return baseName + ext.toLowerCase();
      case 'upper':
        return baseName + ext.toUpperCase();
      default:
        return null;
    }
  }

  static String _applyDate(String baseName, BatchRenameRule rule) {
    final now = DateTime.now();
    String pad(int n) => n.toString().padLeft(2, '0');
    var dateStr = rule.str('format', 'YYYY-MM-DD');
    dateStr = dateStr.replaceFirst('YYYY', now.year.toString());
    dateStr = dateStr.replaceFirst('MM', pad(now.month));
    dateStr = dateStr.replaceFirst('DD', pad(now.day));
    dateStr = dateStr.replaceFirst('hh', pad(now.hour));
    dateStr = dateStr.replaceFirst('mm', pad(now.minute));
    dateStr = dateStr.replaceFirst('ss', pad(now.second));

    final sep = rule.str('separator', '_');
    if (rule.str('position', 'prefix') == 'prefix') {
      return '$dateStr$sep$baseName';
    }
    return '$baseName$sep$dateStr';
  }
}
