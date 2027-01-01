import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'file_manager_state.dart';

/// One browser tab: a folder on the connected server. [snapshot] is the
/// tab's last listing/selection/filter, captured when it was switched away
/// from, so switching back is instant instead of re-listing first.
class BrowserTab {
  const BrowserTab({required this.id, required this.prefix, this.snapshot});

  final int id;
  final String prefix;
  final FileManagerData? snapshot;

  String get label {
    if (prefix.isEmpty) return 'Root';
    final parts = prefix.split('/').where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? 'Root' : parts.last;
  }

  BrowserTab copyWith({String? prefix, FileManagerData? snapshot}) =>
      BrowserTab(id: id, prefix: prefix ?? this.prefix, snapshot: snapshot ?? this.snapshot);
}

class TabsState {
  const TabsState({required this.tabs, required this.activeIndex});

  final List<BrowserTab> tabs;
  final int activeIndex;

  BrowserTab get active => tabs[activeIndex];
}

/// Desktop counterpart of the extension's "Open in New Tab" (which opened
/// manager.html?prefix=... in a new browser tab): several folders open at
/// once, one shown at a time through the shared [fileManagerProvider].
///
/// Tabs belong to the connected server; switching servers resets them.
class TabsNotifier extends Notifier<TabsState> {
  int _nextId = 1;

  @override
  TabsState build() => const TabsState(tabs: [BrowserTab(id: 0, prefix: '')], activeIndex: 0);

  FileManagerNotifier get _fileManager => ref.read(fileManagerProvider.notifier);

  /// Keeps the active tab's folder in step with in-tab navigation.
  void syncActivePrefix(String prefix) {
    if (state.active.prefix == prefix) return;
    final tabs = [...state.tabs];
    tabs[state.activeIndex] = state.active.copyWith(prefix: prefix);
    state = TabsState(tabs: tabs, activeIndex: state.activeIndex);
  }

  /// Opens [prefix] (default: root) in a new tab right after the active one.
  /// With [activate] false it opens in the background, like a middle-click
  /// in a browser.
  void newTab({String prefix = '', bool activate = true}) {
    final tabs = [...state.tabs];
    final insertAt = state.activeIndex + 1;
    tabs.insert(insertAt, BrowserTab(id: _nextId++, prefix: prefix));
    state = TabsState(tabs: tabs, activeIndex: state.activeIndex);
    if (activate) this.activate(insertAt);
  }

  void activate(int index) {
    if (index == state.activeIndex || index < 0 || index >= state.tabs.length) return;
    final tabs = [...state.tabs];
    final current = ref.read(fileManagerProvider);
    tabs[state.activeIndex] = state.active.copyWith(prefix: current.currentPrefix, snapshot: current);
    state = TabsState(tabs: tabs, activeIndex: index);
    _show(tabs[index]);
  }

  void activateNext() => activate((state.activeIndex + 1) % state.tabs.length);

  void activatePrevious() => activate((state.activeIndex - 1 + state.tabs.length) % state.tabs.length);

  /// Closes the tab at [index]; the last remaining tab can't be closed.
  void closeTab(int index) {
    if (state.tabs.length <= 1 || index < 0 || index >= state.tabs.length) return;
    final tabs = [...state.tabs]..removeAt(index);
    if (index == state.activeIndex) {
      final next = index >= tabs.length ? tabs.length - 1 : index;
      state = TabsState(tabs: tabs, activeIndex: next);
      _show(tabs[next]);
    } else {
      state = TabsState(tabs: tabs, activeIndex: index < state.activeIndex ? state.activeIndex - 1 : state.activeIndex);
    }
  }

  void closeOthers(int index) {
    if (index < 0 || index >= state.tabs.length) return;
    if (index != state.activeIndex) activate(index);
    state = TabsState(tabs: [state.active], activeIndex: 0);
  }

  /// Back to a single root tab (after switching or reconnecting servers).
  void reset() {
    state = TabsState(tabs: [BrowserTab(id: _nextId++, prefix: '')], activeIndex: 0);
  }

  void _show(BrowserTab tab) {
    final snapshot = tab.snapshot;
    if (snapshot != null) {
      _fileManager.restore(snapshot);
      _fileManager.refresh();
    } else {
      // A fresh tab starts clean rather than inheriting the previous tab's filter.
      _fileManager.setSearchFilter('');
      _fileManager.loadFolder(tab.prefix);
    }
  }
}

final tabsProvider = NotifierProvider<TabsNotifier, TabsState>(TabsNotifier.new);
