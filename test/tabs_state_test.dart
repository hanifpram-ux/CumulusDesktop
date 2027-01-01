import 'package:cumulus_desktop/state/file_manager_state.dart';
import 'package:cumulus_desktop/state/tabs_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ProviderContainer container;
  TabsNotifier tabs() => container.read(tabsProvider.notifier);
  TabsState state() => container.read(tabsProvider);
  FileManagerData files() => container.read(fileManagerProvider);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    container = ProviderContainer();
  });

  tearDown(() => container.dispose());

  test('starts with a single root tab', () {
    expect(state().tabs, hasLength(1));
    expect(state().active.label, 'Root');
  });

  test('new tab opens next to the active one and switches to it', () {
    tabs().newTab(prefix: 'photos/2024/');
    expect(state().tabs.map((t) => t.prefix), ['', 'photos/2024/']);
    expect(state().activeIndex, 1);
    expect(state().active.label, '2024');
    expect(files().currentPrefix, 'photos/2024/');
  });

  test('background tab does not change the visible folder', () {
    tabs().newTab(prefix: 'docs/', activate: false);
    expect(state().tabs, hasLength(2));
    expect(state().activeIndex, 0);
    expect(files().currentPrefix, '');
  });

  test('switching back restores the tab\'s folder and filter instantly', () {
    container.read(fileManagerProvider.notifier).setSearchFilter('invoice');
    tabs().newTab(prefix: 'docs/');
    expect(files().searchFilter, '');

    tabs().activate(0);
    expect(files().currentPrefix, '');
    expect(files().searchFilter, 'invoice');
  });

  test('closing the active tab shows its neighbour; the last tab stays', () {
    tabs().newTab(prefix: 'a/');
    tabs().newTab(prefix: 'b/'); // order: '', a/, b/ — active b/
    expect(state().tabs.map((t) => t.prefix), ['', 'a/', 'b/']);

    tabs().closeTab(2);
    expect(state().active.prefix, 'a/');
    expect(files().currentPrefix, 'a/');

    tabs().closeTab(0);
    expect(state().tabs.map((t) => t.prefix), ['a/']);
    expect(state().activeIndex, 0);

    tabs().closeTab(0);
    expect(state().tabs, hasLength(1), reason: 'the last tab cannot be closed');
  });

  test('navigation inside a tab updates its folder; next/previous wrap around', () {
    tabs().newTab(prefix: 'a/');
    container.read(fileManagerProvider.notifier).loadFolder('a/b/');
    tabs().syncActivePrefix('a/b/');
    expect(state().active.label, 'b');

    tabs().activateNext();
    expect(state().activeIndex, 0);
    tabs().activatePrevious();
    expect(state().activeIndex, 1);
    expect(files().currentPrefix, 'a/b/');
  });

  test('close others and reset leave a single tab', () {
    tabs().newTab(prefix: 'a/');
    tabs().newTab(prefix: 'b/');
    tabs().closeOthers(1);
    expect(state().tabs.map((t) => t.prefix), ['a/']);

    tabs().newTab(prefix: 'c/');
    tabs().reset();
    expect(state().tabs.map((t) => t.prefix), ['']);
  });
}
