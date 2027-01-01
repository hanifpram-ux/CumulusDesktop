import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../servers/server_config.dart';
import '../storage/storage_client.dart';
import '../storage/storage_client_factory.dart';
import '../storage/storage_models.dart';

const _viewModePrefsKey = 'cumulus_view_mode';

enum SortField { name, size, modified }

enum ViewMode { list, grid }

/// A folder or file entry as displayed in the browser, unifying storage-client.js's
/// separate folders (string prefixes) and files ({key,size,lastModified}) into one
/// renderable shape, mirroring what renderFileTable() builds on every render.
class BrowserEntry {
  const BrowserEntry({
    required this.key,
    required this.name,
    required this.isFolder,
    required this.size,
    required this.lastModified,
  });

  final String key;
  final String name;
  final bool isFolder;
  final int size; // -1 for folders
  final String lastModified; // "" for folders

  factory BrowserEntry.folder(String prefixKey) {
    final trimmed = prefixKey.endsWith('/') ? prefixKey.substring(0, prefixKey.length - 1) : prefixKey;
    final name = trimmed.split('/').isEmpty ? trimmed : trimmed.split('/').last;
    return BrowserEntry(key: prefixKey, name: name, isFolder: true, size: -1, lastModified: '');
  }

  factory BrowserEntry.file(StorageFile file) {
    final trimmed = file.key.endsWith('/') ? file.key.substring(0, file.key.length - 1) : file.key;
    final name = trimmed.split('/').isEmpty ? trimmed : trimmed.split('/').last;
    return BrowserEntry(key: file.key, name: name, isFolder: false, size: file.size, lastModified: file.lastModified);
  }
}

class FileManagerData {
  const FileManagerData({
    required this.currentPrefix,
    required this.folders,
    required this.files,
    required this.selectedKeys,
    required this.sortField,
    required this.sortAsc,
    required this.viewMode,
    required this.searchFilter,
    required this.loading,
    required this.errorMessage,
    required this.customDomain,
    required this.serverName,
  });

  final String currentPrefix;
  final List<String> folders; // raw folder prefixes from listObjects
  final List<StorageFile> files;
  final Set<String> selectedKeys;
  final SortField sortField;
  final bool sortAsc;
  final ViewMode viewMode;
  final String searchFilter;
  final bool loading;
  final String? errorMessage;
  final String customDomain;
  final String serverName;

  factory FileManagerData.initial() => const FileManagerData(
        currentPrefix: '',
        folders: [],
        files: [],
        selectedKeys: {},
        sortField: SortField.name,
        sortAsc: true,
        viewMode: ViewMode.list,
        searchFilter: '',
        loading: false,
        errorMessage: null,
        customDomain: '',
        serverName: '',
      );

  FileManagerData copyWith({
    String? currentPrefix,
    List<String>? folders,
    List<StorageFile>? files,
    Set<String>? selectedKeys,
    SortField? sortField,
    bool? sortAsc,
    ViewMode? viewMode,
    String? searchFilter,
    bool? loading,
    Object? errorMessage = _unset,
    String? customDomain,
    String? serverName,
  }) {
    return FileManagerData(
      currentPrefix: currentPrefix ?? this.currentPrefix,
      folders: folders ?? this.folders,
      files: files ?? this.files,
      selectedKeys: selectedKeys ?? this.selectedKeys,
      sortField: sortField ?? this.sortField,
      sortAsc: sortAsc ?? this.sortAsc,
      viewMode: viewMode ?? this.viewMode,
      searchFilter: searchFilter ?? this.searchFilter,
      loading: loading ?? this.loading,
      errorMessage: identical(errorMessage, _unset) ? this.errorMessage : errorMessage as String?,
      customDomain: customDomain ?? this.customDomain,
      serverName: serverName ?? this.serverName,
    );
  }

  /// Breadcrumb segments as (label, cumulative prefix) pairs, mirroring updateBreadcrumb().
  List<(String label, String prefix)> get breadcrumbSegments {
    final parts = currentPrefix.split('/').where((p) => p.isNotEmpty).toList();
    final segments = <(String, String)>[('/', '')];
    var cumulative = '';
    for (final part in parts) {
      cumulative = '$cumulative$part/';
      segments.add((part, cumulative));
    }
    return segments;
  }

  /// Filtered + sorted entries ready to render, mirroring renderFileTable()'s logic:
  /// folders always first (in listing order), files sorted by the active field.
  List<BrowserEntry> get visibleEntries {
    final filterLower = searchFilter.toLowerCase();

    var folderEntries = folders.map(BrowserEntry.folder).toList();
    var fileEntries = files.map(BrowserEntry.file).toList();

    if (filterLower.isNotEmpty) {
      folderEntries = folderEntries.where((f) => f.name.toLowerCase().contains(filterLower)).toList();
      fileEntries = fileEntries.where((f) => f.name.toLowerCase().contains(filterLower)).toList();
    }

    fileEntries.sort((a, b) {
      int cmp;
      switch (sortField) {
        case SortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case SortField.size:
          cmp = a.size.compareTo(b.size);
        case SortField.modified:
          cmp = a.lastModified.compareTo(b.lastModified);
      }
      return sortAsc ? cmp : -cmp;
    });

    return [...folderEntries, ...fileEntries];
  }
}

const _unset = Object();

/// Port of manager.js's module state + loadFolder/renderFileTable logic, adapted
/// to Riverpod. Owns the active StorageClient and drives folder navigation.
class FileManagerNotifier extends Notifier<FileManagerData> {
  StorageClient? _client;

  /// Anchor for Shift+click range selection — the last item clicked without
  /// Shift, like Explorer's selection anchor.
  String? _selectionAnchor;

  bool get isConnected => _client != null;

  StorageClient get client {
    final c = _client;
    if (c == null) throw StateError('No active storage client — connect to a server first');
    return c;
  }

  @override
  FileManagerData build() {
    _loadPersistedViewMode();
    return FileManagerData.initial();
  }

  Future<void> _loadPersistedViewMode() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_viewModePrefsKey);
    if (saved == 'grid') {
      state = state.copyWith(viewMode: ViewMode.grid);
    }
  }

  Future<void> connect(ServerConfig server) async {
    _client = createStorageClient(server);
    state = FileManagerData.initial().copyWith(
      customDomain: server.customDomain,
      serverName: server.name,
      viewMode: state.viewMode,
    );
    await loadFolder('');
  }

  void disconnect() {
    _client = null;
    state = FileManagerData.initial();
  }

  Future<void> loadFolder(String prefix) async {
    _selectionAnchor = null;
    state = state.copyWith(
      currentPrefix: prefix,
      selectedKeys: {},
      loading: true,
      errorMessage: null,
    );
    await _fetch(prefix);
  }

  /// Shows a previously captured folder state instantly (used when switching
  /// tabs), keeping the global view mode. Callers usually follow up with
  /// [refresh] to pick up changes made while the tab was in the background.
  void restore(FileManagerData snapshot) {
    _selectionAnchor = null;
    state = snapshot.copyWith(viewMode: state.viewMode, loading: false);
  }

  /// Re-lists the current folder in place: no full-screen spinner and the
  /// selection survives (minus anything that no longer exists), so a refresh
  /// after an upload/rename doesn't make the list flash or lose context.
  Future<void> refresh() async {
    if (_client == null) return;
    await _fetch(state.currentPrefix, keepSelection: true);
  }

  Future<void> _fetch(String prefix, {bool keepSelection = false}) async {
    try {
      final folders = <String>[];
      final files = <StorageFile>[];
      String? token;

      do {
        final result = await client.listObjects(prefix: prefix, delimiter: '/', continuationToken: token);
        folders.addAll(result.folders);
        files.addAll(result.files);
        token = result.isTruncated ? result.nextToken : null;
      } while (token != null);

      // The user may have navigated elsewhere while this listing was in flight.
      if (state.currentPrefix != prefix) return;
      final existing = {...folders, ...files.map((f) => f.key)};
      state = state.copyWith(
        folders: folders,
        files: files,
        loading: false,
        errorMessage: null,
        selectedKeys: keepSelection ? state.selectedKeys.where(existing.contains).toSet() : null,
      );
    } catch (e) {
      if (state.currentPrefix != prefix) return;
      state = state.copyWith(loading: false, errorMessage: e.toString());
    }
  }

  void goUp() {
    if (state.currentPrefix.isEmpty) return;
    final parts = state.currentPrefix.replaceAll(RegExp(r'/$'), '').split('/');
    parts.removeLast();
    loadFolder(parts.isNotEmpty ? '${parts.join('/')}/' : '');
  }

  void setSort(SortField field) {
    if (state.sortField == field) {
      state = state.copyWith(sortAsc: !state.sortAsc);
    } else {
      state = state.copyWith(sortField: field, sortAsc: true);
    }
  }

  void setSearchFilter(String filter) {
    state = state.copyWith(searchFilter: filter);
  }

  Future<void> setViewMode(ViewMode mode) async {
    state = state.copyWith(viewMode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_viewModePrefsKey, mode == ViewMode.grid ? 'grid' : 'list');
  }

  void toggleSelection(String key) {
    final selected = {...state.selectedKeys};
    if (selected.contains(key)) {
      selected.remove(key);
    } else {
      selected.add(key);
    }
    state = state.copyWith(selectedKeys: selected);
  }

  void selectAll(bool selected) {
    if (!selected) {
      state = state.copyWith(selectedKeys: {});
      return;
    }
    final keys = state.visibleEntries.map((e) => e.key).toSet();
    state = state.copyWith(selectedKeys: keys);
  }

  void clearSelection() {
    _selectionAnchor = null;
    state = state.copyWith(selectedKeys: {});
  }

  /// Explorer-style click selection: plain click selects only [key], Ctrl
  /// toggles it, Shift selects the visible range from the anchor to [key].
  void selectWithModifiers(String key, {bool ctrl = false, bool shift = false}) {
    final visible = state.visibleEntries.map((e) => e.key).toList();
    if (shift && _selectionAnchor != null && visible.contains(_selectionAnchor)) {
      final a = visible.indexOf(_selectionAnchor!);
      final b = visible.indexOf(key);
      if (b != -1) {
        final range = visible.sublist(a < b ? a : b, (a < b ? b : a) + 1);
        state = state.copyWith(selectedKeys: ctrl ? {...state.selectedKeys, ...range} : range.toSet());
        return;
      }
    }
    _selectionAnchor = key;
    if (ctrl) {
      toggleSelection(key);
    } else {
      state = state.copyWith(selectedKeys: {key});
    }
  }

  /// Moves a single-item selection up/down the visible list (arrow keys).
  void moveSelection(int delta, {bool extend = false}) {
    final visible = state.visibleEntries.map((e) => e.key).toList();
    if (visible.isEmpty) return;
    final current = _selectionAnchor != null && state.selectedKeys.contains(_selectionAnchor)
        ? visible.indexOf(_selectionAnchor!)
        : -1;
    final next = current == -1 ? (delta > 0 ? 0 : visible.length - 1) : (current + delta).clamp(0, visible.length - 1);
    if (extend && current != -1) {
      state = state.copyWith(selectedKeys: {...state.selectedKeys, visible[next]});
      _selectionAnchor = visible[next];
    } else {
      _selectionAnchor = visible[next];
      state = state.copyWith(selectedKeys: {visible[next]});
    }
  }
}

final fileManagerProvider = NotifierProvider<FileManagerNotifier, FileManagerData>(
  FileManagerNotifier.new,
);
