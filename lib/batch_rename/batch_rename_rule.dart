enum RuleType {
  findReplace,
  numbering,
  caseChange,
  trim,
  insert,
  remove,
  replaceSpaces,
  extension,
  date,
}

/// One configured rule instance. Fields are a loose bag (mirroring the JS
/// rule object's dynamic shape) since each rule type only reads a subset.
class BatchRenameRule {
  BatchRenameRule({
    required this.id,
    required this.type,
    this.enabled = true,
    Map<String, dynamic>? fields,
  }) : fields = fields ?? {};

  final int id;
  final RuleType type;
  bool enabled;
  final Map<String, dynamic> fields;

  String str(String key, [String fallback = '']) => (fields[key] as String?) ?? fallback;
  int intVal(String key, [int fallback = 0]) {
    final v = fields[key];
    if (v is int) return v;
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }

  bool boolVal(String key, [bool fallback = false]) => (fields[key] as bool?) ?? fallback;

  BatchRenameRule copyWith({bool? enabled}) {
    return BatchRenameRule(id: id, type: type, enabled: enabled ?? this.enabled, fields: fields);
  }
}

class RuleTypeInfo {
  const RuleTypeInfo({required this.type, required this.label, required this.icon, required this.defaults});
  final RuleType type;
  final String label;
  final String icon;
  final Map<String, dynamic> defaults;
}

/// Port of batch-rename.js's getAvailableRules().
const List<RuleTypeInfo> availableRuleTypes = [
  RuleTypeInfo(
    type: RuleType.findReplace,
    label: 'Find & Replace',
    icon: '🔍',
    defaults: {'find': '', 'replace': '', 'useRegex': false, 'caseSensitive': false},
  ),
  RuleTypeInfo(
    type: RuleType.numbering,
    label: 'Add Numbering',
    icon: '#️⃣',
    defaults: {'start': 1, 'step': 1, 'padding': 3, 'position': 'prefix', 'separator': '_'},
  ),
  RuleTypeInfo(
    type: RuleType.caseChange,
    label: 'Change Case',
    icon: 'Aa',
    defaults: {'caseType': 'lower'},
  ),
  RuleTypeInfo(
    type: RuleType.trim,
    label: 'Trim / Clean',
    icon: '✂️',
    defaults: {'trimType': 'spaces', 'chars': ''},
  ),
  RuleTypeInfo(
    type: RuleType.insert,
    label: 'Insert Text',
    icon: '📝',
    defaults: {'text': '', 'position': 0, 'fromEnd': false},
  ),
  RuleTypeInfo(
    type: RuleType.remove,
    label: 'Remove Characters',
    icon: '🗑️',
    defaults: {'from': 0, 'count': 0},
  ),
  RuleTypeInfo(
    type: RuleType.replaceSpaces,
    label: 'Replace Spaces',
    icon: '⎵',
    defaults: {'replacement': '_'},
  ),
  RuleTypeInfo(
    type: RuleType.extension,
    label: 'Change Extension',
    icon: '📎',
    defaults: {'extAction': 'change', 'newExt': ''},
  ),
  RuleTypeInfo(
    type: RuleType.date,
    label: 'Add Date/Time',
    icon: '📅',
    defaults: {'format': 'YYYY-MM-DD', 'position': 'prefix', 'separator': '_'},
  ),
];

RuleTypeInfo ruleTypeInfo(RuleType type) => availableRuleTypes.firstWhere((r) => r.type == type);
