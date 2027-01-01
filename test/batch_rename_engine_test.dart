import 'package:cumulus_desktop/batch_rename/batch_rename_engine.dart';
import 'package:cumulus_desktop/batch_rename/batch_rename_rule.dart';
import 'package:flutter_test/flutter_test.dart';

BatchRenameRule _rule(RuleType type, Map<String, dynamic> fields, {bool enabled = true}) {
  return BatchRenameRule(id: 0, type: type, enabled: enabled, fields: fields);
}

void main() {
  group('BatchRenameEngine.applyRules', () {
    test('find & replace (case-insensitive, literal)', () {
      final files = [(key: 'a', name: 'MyPhoto.jpg')];
      final rules = [_rule(RuleType.findReplace, {'find': 'photo', 'replace': 'pic'})];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'Mypic.jpg');
    });

    test('find & replace with regex', () {
      final files = [(key: 'a', name: 'IMG_1234.jpg')];
      final rules = [
        _rule(RuleType.findReplace, {'find': r'\d+', 'replace': 'X', 'useRegex': true}),
      ];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'IMG_X.jpg');
    });

    test('numbering prefix increments per file index', () {
      final files = [
        (key: 'a', name: 'a.txt'),
        (key: 'b', name: 'b.txt'),
        (key: 'c', name: 'c.txt'),
      ];
      final rules = [
        _rule(RuleType.numbering, {'start': 1, 'step': 1, 'padding': 2, 'position': 'prefix', 'separator': '-'}),
      ];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.map((r) => r.newName).toList(), ['01-a.txt', '02-b.txt', '03-c.txt']);
    });

    test('case change: title case', () {
      final files = [(key: 'a', name: 'hello world file.txt')];
      final rules = [_rule(RuleType.caseChange, {'caseType': 'title'})];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'Hello World File.txt');
    });

    test('trim: normalize spaces (extension is split off before trimming)', () {
      final files = [(key: 'a', name: '  my   file  .txt')];
      final rules = [_rule(RuleType.trim, {'trimType': 'spaces'})];
      final result = BatchRenameEngine.applyRules(files, rules);
      // baseName is "  my   file  " (extension ".txt" is split off first), so
      // trim() removes the trailing spaces too, then internal runs collapse to one.
      expect(result.single.newName, 'my file.txt');
    });

    test('insert text at position', () {
      final files = [(key: 'a', name: 'report.pdf')];
      final rules = [
        _rule(RuleType.insert, {'text': '-FINAL', 'position': 6, 'fromEnd': false}),
      ];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'report-FINAL.pdf');
    });

    test('remove characters', () {
      final files = [(key: 'a', name: 'abcdef.txt')];
      final rules = [
        _rule(RuleType.remove, {'from': 1, 'count': 2}),
      ];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'adef.txt');
    });

    test('replace spaces with underscore', () {
      final files = [(key: 'a', name: 'my file name.txt')];
      final rules = [_rule(RuleType.replaceSpaces, {'replacement': '_'})];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'my_file_name.txt');
    });

    test('extension change short-circuits remaining rules (quirk preserved)', () {
      final files = [(key: 'a', name: 'photo.jpg')];
      final rules = [
        _rule(RuleType.extension, {'extAction': 'change', 'newExt': 'png'}),
        // This rule comes after extension in the stack; the original never runs it
        // because extension does an early return, and this port preserves that.
        _rule(RuleType.caseChange, {'caseType': 'upper'}),
      ];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'photo.png'); // NOT "PHOTO.png"
    });

    test('extension remove strips the extension entirely', () {
      final files = [(key: 'a', name: 'archive.tar.gz')];
      final rules = [_rule(RuleType.extension, {'extAction': 'remove'})];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'archive.tar');
    });

    test('disabled rules are skipped', () {
      final files = [(key: 'a', name: 'file.txt')];
      final rules = [_rule(RuleType.caseChange, {'caseType': 'upper'}, enabled: false)];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'file.txt');
      expect(result.single.changed, isFalse);
    });

    test('stacked rules apply in array order', () {
      final files = [(key: 'a', name: 'My File.TXT')];
      final rules = [
        _rule(RuleType.caseChange, {'caseType': 'lower'}),
        _rule(RuleType.replaceSpaces, {'replacement': '-'}),
      ];
      final result = BatchRenameEngine.applyRules(files, rules);
      expect(result.single.newName, 'my-file.TXT');
    });
  });
}
