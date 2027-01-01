import 'package:cumulus_desktop/state/clipboard_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ClipboardNotifier.computeDestinationKey', () {
    test('relocates a file preserving relative path when moving between subfolders', () {
      final result = ClipboardNotifier.computeDestinationKey(
        'photos/2024/summer.jpg',
        'photos/',
        'archive/',
      );
      expect(result, 'archive/2024/summer.jpg');
    });

    test('relocates a root-level file under the destination prefix', () {
      final result = ClipboardNotifier.computeDestinationKey('readme.txt', '', 'docs/');
      expect(result, 'docs/readme.txt');
    });

    test('preserves trailing slash for folder keys with no source prefix match', () {
      final result = ClipboardNotifier.computeDestinationKey('myfolder/', '', 'archive/');
      expect(result, 'archive/myfolder/');
    });

    test('handles a folder nested under the source prefix', () {
      final result = ClipboardNotifier.computeDestinationKey(
        'projects/2024/report/',
        'projects/',
        'done/',
      );
      expect(result, 'done/2024/report/');
    });
  });
}
