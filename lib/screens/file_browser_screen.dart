import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mcp/mcp_server.dart';
import '../servers/server_providers.dart';
import '../state/activity_log_state.dart';
import '../state/clipboard_state.dart' as clip;
import '../state/file_actions.dart';
import '../state/file_manager_state.dart';
import '../state/tabs_state.dart';
import '../state/transfer_settings.dart';
import '../theme/app_theme.dart';
import '../transfers/transfer_providers.dart';
import '../widgets/activity_log_panel.dart';
import '../widgets/app_header.dart';
import '../widgets/app_toast.dart';
import '../widgets/breadcrumb_bar.dart';
import '../widgets/clipboard_bar.dart';
import '../widgets/command_palette.dart';
import '../widgets/context_menu.dart';
import '../widgets/dialogs.dart';
import '../widgets/download_history_dialog.dart';
import '../widgets/drop_zone.dart';
import '../widgets/file_grid.dart';
import '../widgets/file_preview_modal.dart';
import '../widgets/file_table.dart';
import '../widgets/file_toolbar.dart';
import '../widgets/format_utils.dart';
import '../widgets/item_interaction.dart';
import '../widgets/mcp_dialog.dart';
import '../widgets/status_bar.dart';
import '../widgets/tab_strip.dart';
import '../widgets/transfer_panel.dart';
import 'batch_rename_dialog.dart';
import 'settings_dialog.dart';

/// Main file manager screen: header / navigation / toolbar / file list /
/// transfer panels / status bar.
///
/// Every feature is reachable three ways — a visible button, a right-click
/// menu, and the Ctrl+K command palette — and most have a keyboard
/// shortcut. Files and folders can be dragged in from Explorer anywhere in
/// the window (or onto a specific folder row / breadcrumb) to upload.
///
/// The actual storage work lives in [FileActions] (shared with the MCP
/// server); this widget only handles dialogs, toasts and wiring.
class FileBrowserScreen extends ConsumerStatefulWidget {
  const FileBrowserScreen({super.key});

  @override
  ConsumerState<FileBrowserScreen> createState() => _FileBrowserScreenState();
}

class _FileBrowserScreenState extends ConsumerState<FileBrowserScreen> {
  final _screenFocus = FocusNode(debugLabel: 'fileBrowser');
  final _searchFocus = FocusNode(debugLabel: 'filter');
  final _searchController = TextEditingController();
  final _dropRegistry = FolderDropRegistry();
  final _dragging = ValueNotifier<bool>(false);
  final _dropHover = ValueNotifier<String?>(null);

  FileActions get _actions => ref.read(fileActionsProvider);
  FileManagerNotifier get _fm => ref.read(fileManagerProvider.notifier);
  FileManagerData get _data => ref.read(fileManagerProvider);

  @override
  void dispose() {
    _screenFocus.dispose();
    _searchFocus.dispose();
    _searchController.dispose();
    _dragging.dispose();
    _dropHover.dispose();
    super.dispose();
  }

  void _toast(String message, [ToastType type = ToastType.info]) {
    if (!mounted) return;
    AppToast.show(context, message, type: type);
  }

  static String _folderLabel(String prefix) => prefix.isEmpty ? '/' : '/$prefix';

  // ---------------------------------------------------------------------------
  // Upload (picker + drag-and-drop)
  // ---------------------------------------------------------------------------

  Future<void> _uploadPaths(List<String> paths, {String? targetPrefix}) async {
    if (paths.isEmpty) return;
    try {
      final batch = await _actions.uploadPaths(paths, targetPrefix: targetPrefix);
      if (batch.fileCount == 0) {
        _toast('Nothing to upload — the selection contains no files');
      } else {
        _toast(
          'Uploading ${batch.fileCount} file(s) (${formatFileSize(batch.totalBytes)}) to ${_folderLabel(batch.targetPrefix)}',
          ToastType.success,
        );
      }
    } catch (e) {
      _actions.log('Upload failed: $e', LogLevel.error);
      _toast('Upload failed: $e', ToastType.error);
    }
  }

  Future<void> _pickAndUploadFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true, withReadStream: false);
    if (result == null) return;
    await _uploadPaths([for (final f in result.files) if (f.path != null) f.path!]);
  }

  Future<void> _pickAndUploadFolder() async {
    final dirPath = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose a folder to upload');
    if (dirPath == null) return;
    await _uploadPaths([dirPath]);
  }

  void _onDragMove(Offset globalPosition) {
    _dragging.value = true;
    _dropHover.value = _dropRegistry.folderAt(globalPosition);
  }

  void _onDragEnd() {
    _dragging.value = false;
    _dropHover.value = null;
  }

  void _onDrop(DropDoneDetails details) {
    final target = _dropRegistry.folderAt(details.globalPosition);
    _onDragEnd();
    _uploadPaths([for (final f in details.files) f.path], targetPrefix: target);
  }

  // ---------------------------------------------------------------------------
  // Download
  // ---------------------------------------------------------------------------

  Future<void> _downloadKeys(List<String> keys) async {
    if (keys.isEmpty) return;
    final destDir = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose download destination');
    if (destDir == null) return;
    try {
      final queued = await _actions.downloadKeys(keys, destDir: destDir);
      _toast(queued == 0 ? 'Already downloaded — nothing to do' : 'Downloading $queued file(s) to $destDir',
          queued == 0 ? ToastType.info : ToastType.success);
    } catch (e) {
      _actions.log('Download failed: $e', LogLevel.error);
      _toast('Download failed: $e', ToastType.error);
    }
  }

  void _openDownloadHistory() {
    DownloadHistoryDialog.show(
      context,
      onResume: (entry) {
        Navigator.of(context).pop();
        _actions.resumeHistoryEntry(entry);
      },
      onReplace: (entry) {
        Navigator.of(context).pop();
        _actions.replaceHistoryEntry(entry);
      },
      onClone: (entry) {
        Navigator.of(context).pop();
        _actions.cloneHistoryEntry(entry);
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Organize
  // ---------------------------------------------------------------------------

  Future<void> _copyLinks(List<String> keys) async {
    if (keys.isEmpty) return;
    final urls = keys.map(_actions.publicUrl).join('\n');
    await Clipboard.setData(ClipboardData(text: urls));
    _actions.log(keys.length == 1 ? 'Copied: $urls' : 'Copied ${keys.length} links', LogLevel.success);
    _toast(keys.length == 1 ? 'Link copied: $urls' : '${keys.length} links copied', ToastType.success);
  }

  Future<void> _rename(String key) async {
    final isFolder = key.endsWith('/');
    final oldName = FileActions.nameOf(key);
    final newName = await showTextInputDialog(
      context,
      title: isFolder ? 'Rename folder' : 'Rename file',
      initialValue: oldName,
      confirmLabel: 'Rename',
      selectBaseName: !isFolder,
    );
    if (newName == null || newName.isEmpty || newName == oldName) return;
    try {
      final newKey = await _actions.rename(key, newName);
      _fm.selectWithModifiers(newKey);
      _toast('Renamed to ${FileActions.nameOf(newKey)}', ToastType.success);
    } catch (e) {
      _toast('Rename failed: $e', ToastType.error);
    }
  }

  Future<void> _deleteKeys(List<String> keys) async {
    if (keys.isEmpty) return;
    final hasFolder = keys.any((k) => k.endsWith('/'));
    final String title;
    final String message;
    if (keys.length == 1 && !hasFolder) {
      title = 'Delete file';
      message = 'Delete "${FileActions.nameOf(keys.first)}"? This cannot be undone.';
    } else if (keys.length == 1) {
      title = 'Delete folder';
      message = 'Delete folder "${FileActions.nameOf(keys.first)}" and ALL its contents? This cannot be undone.';
    } else {
      title = 'Delete ${keys.length} items';
      message = 'Delete ${keys.length} items${hasFolder ? ' (including folders and their contents)' : ''}? This cannot be undone.';
    }
    if (!await showConfirmDialog(context, title: title, message: message)) return;
    try {
      final count = await _actions.delete(keys);
      _fm.clearSelection();
      _toast('Deleted $count item(s)', ToastType.success);
    } catch (e) {
      _toast('Delete failed: $e', ToastType.error);
    }
  }

  Future<void> _createFolder() async {
    final name = await showTextInputDialog(
      context,
      title: 'New folder',
      initialValue: '',
      hint: 'Folder name',
      confirmLabel: 'Create',
    );
    if (name == null || name.trim().isEmpty) return;
    try {
      final key = await _actions.createFolder(name);
      _fm.selectWithModifiers(key);
      _toast('Folder "${FileActions.nameOf(key)}" created', ToastType.success);
    } catch (e) {
      _toast('Failed to create folder: $e', ToastType.error);
    }
  }

  void _setClipboard(clip.ClipboardMode mode) {
    final data = _data;
    if (data.selectedKeys.isEmpty) return;
    ref.read(clip.clipboardProvider.notifier).setFromSelection(
          mode: mode,
          selectedKeys: data.selectedKeys,
          knownFolderKeys: data.folders.toSet(),
          currentPrefix: data.currentPrefix,
        );
    _toast(
      '${data.selectedKeys.length} item(s) ${mode == clip.ClipboardMode.cut ? 'cut' : 'copied'} — '
      'open the destination folder and press Ctrl+V',
    );
  }

  Future<void> _pasteClipboard() async {
    if (ref.read(clip.clipboardProvider).isEmpty) return;
    try {
      final result = await ref.read(clip.clipboardProvider.notifier).paste(
            client: _actions.client,
            currentFolder: _data,
            resolveConflict: (key, isFolder) =>
                showConflictDialog(context, conflictingName: FileActions.nameOf(key), isFolder: isFolder),
            log: (msg) => _actions.log(msg, LogLevel.error),
          );
      _toast(
        'Pasted: ${result.succeeded} succeeded, ${result.failed} failed, ${result.skipped} skipped',
        result.failed > 0 ? ToastType.error : ToastType.success,
      );
    } catch (e) {
      _actions.log('Paste failed: $e', LogLevel.error);
      _toast('Paste failed: $e', ToastType.error);
    } finally {
      await _fm.refresh();
    }
  }

  Future<void> _openBatchRename() async {
    final result = await BatchRenameDialog.show(context, data: _data, client: _actions.client);
    if (result == null) return;
    _actions.log(
      'Batch rename complete: ${result.renamed} renamed${result.failed > 0 ? ', ${result.failed} failed' : ''}',
      result.failed > 0 ? LogLevel.warning : LogLevel.success,
    );
    _toast(
      'Renamed ${result.renamed} file(s)${result.failed > 0 ? ', ${result.failed} failed' : ''}',
      result.failed > 0 ? ToastType.error : ToastType.success,
    );
    await _fm.refresh();
  }

  Future<void> _openSettings() async {
    final server = ref.read(activeServerProvider).value;
    if (server == null) return;
    await SettingsDialog.show(context, server: server);
  }

  void _openEntry(BrowserEntry entry) {
    if (entry.isFolder) {
      _fm.loadFolder(entry.key);
    } else if (isPreviewable(entry.name)) {
      FilePreviewModal.show(context, storageKey: entry.key, client: _actions.client, customDomain: _data.customDomain);
    } else {
      _downloadKeys([entry.key]);
    }
  }

  void _openSelection() {
    final data = _data;
    if (data.selectedKeys.length != 1) return;
    final entry = data.visibleEntries.where((e) => e.key == data.selectedKeys.first).firstOrNull;
    if (entry != null) _openEntry(entry);
  }

  TabsNotifier get _tabs => ref.read(tabsProvider.notifier);

  /// Opens [prefix] in a new tab — in the foreground, or in the background
  /// (middle-click) like a browser, with a toast so it isn't missed.
  void _openInNewTab(String prefix, {bool background = false}) {
    _tabs.newTab(prefix: prefix, activate: !background);
    if (background) _toast('Opened "${FileActions.nameOf(prefix)}" in a new tab');
  }

  void _openSelectionInNewTab() {
    final folders = _data.selectedKeys.where((k) => k.endsWith('/')).toList();
    if (folders.isEmpty) return;
    // Several folders: open the rest in background tabs, then show the first.
    for (final f in folders.skip(1)) {
      _tabs.newTab(prefix: f, activate: false);
    }
    _tabs.newTab(prefix: folders.first);
  }

  void _clearFilter() {
    _searchController.clear();
    _fm.setSearchFilter('');
  }

  // ---------------------------------------------------------------------------
  // Menus & palette
  // ---------------------------------------------------------------------------

  Future<void> _showItemMenu(String key, bool isFolder, Offset position) async {
    _screenFocus.requestFocus();
    if (!_data.selectedKeys.contains(key)) _fm.selectWithModifiers(key);
    final keys = _data.selectedKeys.toList();
    final multi = keys.length > 1;
    final name = FileActions.nameOf(key);
    final clipboard = ref.read(clip.clipboardProvider);

    await showFileContextMenu(
      context,
      position: position,
      actions: [
        if (!multi) ...[
          if (isFolder)
            ...[
              ContextMenuAction(label: 'Open', icon: Icons.folder_open_outlined, shortcut: 'Enter', onTap: () => _fm.loadFolder(key)),
              ContextMenuAction(
                label: 'Open in new tab',
                icon: Icons.open_in_new,
                shortcut: 'Ctrl+Enter',
                onTap: () => _openInNewTab(key),
              ),
            ]
          else if (isPreviewable(name))
            ContextMenuAction(
              label: 'Preview',
              icon: Icons.visibility_outlined,
              shortcut: 'Enter',
              onTap: () => _openEntry(BrowserEntry(key: key, name: name, isFolder: false, size: 0, lastModified: '')),
            ),
          ContextMenuAction(
            label: isFolder ? 'Download folder' : 'Download',
            icon: Icons.download_outlined,
            shortcut: 'Ctrl+D',
            onTap: () => _downloadKeys([key]),
          ),
          ContextMenuAction(label: 'Rename', icon: Icons.edit_outlined, shortcut: 'F2', onTap: () => _rename(key)),
          ContextMenuAction(label: 'Copy link', icon: Icons.link, shortcut: 'Ctrl+L', onTap: () => _copyLinks([key])),
        ] else ...[
          ContextMenuAction(
            label: 'Download ${keys.length} items',
            icon: Icons.download_outlined,
            shortcut: 'Ctrl+D',
            onTap: () => _downloadKeys(keys),
          ),
          ContextMenuAction(label: 'Copy ${keys.length} links', icon: Icons.link, shortcut: 'Ctrl+L', onTap: () => _copyLinks(keys)),
        ],
        const ContextMenuAction.divider(),
        ContextMenuAction(label: 'Copy', icon: Icons.copy_outlined, shortcut: 'Ctrl+C', onTap: () => _setClipboard(clip.ClipboardMode.copy)),
        ContextMenuAction(label: 'Cut (move)', icon: Icons.content_cut, shortcut: 'Ctrl+X', onTap: () => _setClipboard(clip.ClipboardMode.cut)),
        if (!clipboard.isEmpty)
          ContextMenuAction(label: 'Paste here', icon: Icons.content_paste, shortcut: 'Ctrl+V', onTap: _pasteClipboard),
        const ContextMenuAction.divider(),
        ContextMenuAction(
          label: multi ? 'Delete ${keys.length} items' : 'Delete',
          icon: Icons.delete_outline,
          danger: true,
          shortcut: 'Del',
          onTap: () => _deleteKeys(keys),
        ),
      ],
    );
  }

  Future<void> _showBackgroundMenu(Offset position) async {
    _screenFocus.requestFocus();
    final clipboard = ref.read(clip.clipboardProvider);
    await showFileContextMenu(
      context,
      position: position,
      actions: [
        ContextMenuAction(label: 'Upload files…', icon: Icons.upload_file_outlined, shortcut: 'Ctrl+U', onTap: _pickAndUploadFiles),
        ContextMenuAction(
          label: 'Upload folder…',
          icon: Icons.drive_folder_upload_outlined,
          shortcut: 'Ctrl+Shift+U',
          onTap: _pickAndUploadFolder,
        ),
        ContextMenuAction(label: 'New folder', icon: Icons.create_new_folder_outlined, shortcut: 'Ctrl+Shift+N', onTap: _createFolder),
        if (!clipboard.isEmpty) ...[
          const ContextMenuAction.divider(),
          ContextMenuAction(
            label: 'Paste ${clipboard.items.length} item(s)',
            icon: Icons.content_paste,
            shortcut: 'Ctrl+V',
            onTap: _pasteClipboard,
          ),
        ],
        const ContextMenuAction.divider(),
        ContextMenuAction(label: 'Select all', icon: Icons.select_all, shortcut: 'Ctrl+A', onTap: () => _fm.selectAll(true)),
        ContextMenuAction(label: 'Refresh', icon: Icons.refresh, shortcut: 'F5', onTap: _fm.refresh),
        ContextMenuAction(label: 'Batch rename…', icon: Icons.drive_file_rename_outline, onTap: _openBatchRename),
      ],
    );
  }

  List<PaletteCommand> _commands() {
    final data = _data;
    final selection = data.selectedKeys.toList();
    final hasSel = selection.isNotEmpty;
    final clipboard = ref.read(clip.clipboardProvider);
    final servers = ref.read(serverListProvider).value ?? const [];
    final activeId = ref.read(activeServerProvider).value?.id;
    final tabs = ref.read(tabsProvider);

    return [
      PaletteCommand(label: 'Upload files…', icon: Icons.upload_file_outlined, group: 'Upload', shortcut: 'Ctrl+U', keywords: 'add unggah', run: _pickAndUploadFiles),
      PaletteCommand(label: 'Upload folder…', icon: Icons.drive_folder_upload_outlined, group: 'Upload', shortcut: 'Ctrl+Shift+U', keywords: 'directory unggah', run: _pickAndUploadFolder),
      PaletteCommand(label: 'New folder', icon: Icons.create_new_folder_outlined, group: 'Organize', shortcut: 'Ctrl+Shift+N', keywords: 'create mkdir buat', run: _createFolder),
      PaletteCommand(label: 'Open selected', icon: Icons.folder_open_outlined, group: 'Selection', shortcut: 'Enter', enabled: selection.length == 1, run: _openSelection),
      PaletteCommand(label: 'Open selected folder in new tab', icon: Icons.open_in_new, group: 'Tabs', shortcut: 'Ctrl+Enter', enabled: selection.any((k) => k.endsWith('/')), run: _openSelectionInNewTab),
      PaletteCommand(label: 'New tab', icon: Icons.add, group: 'Tabs', shortcut: 'Ctrl+T', keywords: 'tab baru', run: () => _tabs.newTab()),
      PaletteCommand(label: 'Duplicate tab', icon: Icons.copy_all_outlined, group: 'Tabs', run: () => _tabs.newTab(prefix: data.currentPrefix)),
      PaletteCommand(label: 'Close tab', icon: Icons.close, group: 'Tabs', shortcut: 'Ctrl+W', enabled: tabs.tabs.length > 1, run: () => _tabs.closeTab(tabs.activeIndex)),
      PaletteCommand(label: 'Next tab', icon: Icons.keyboard_tab, group: 'Tabs', shortcut: 'Ctrl+Tab', enabled: tabs.tabs.length > 1, run: _tabs.activateNext),
      PaletteCommand(label: 'Previous tab', icon: Icons.keyboard_tab_rounded, group: 'Tabs', shortcut: 'Ctrl+Shift+Tab', enabled: tabs.tabs.length > 1, run: _tabs.activatePrevious),
      for (var i = 0; i < tabs.tabs.length; i++)
        if (i != tabs.activeIndex)
          PaletteCommand(label: 'Go to tab: ${tabs.tabs[i].label}', icon: Icons.tab_outlined, group: 'Tabs', run: () => _tabs.activate(i)),
      PaletteCommand(label: 'Download selected', icon: Icons.download_outlined, group: 'Selection', shortcut: 'Ctrl+D', enabled: hasSel, keywords: 'unduh save', run: () => _downloadKeys(selection)),
      PaletteCommand(label: 'Rename selected', icon: Icons.edit_outlined, group: 'Selection', shortcut: 'F2', enabled: selection.length == 1, keywords: 'ganti nama', run: () => _rename(selection.first)),
      PaletteCommand(label: 'Batch rename…', icon: Icons.drive_file_rename_outline, group: 'Organize', keywords: 'bulk rules ganti nama', run: _openBatchRename),
      PaletteCommand(label: 'Copy selected', icon: Icons.copy_outlined, group: 'Selection', shortcut: 'Ctrl+C', enabled: hasSel, run: () => _setClipboard(clip.ClipboardMode.copy)),
      PaletteCommand(label: 'Cut / move selected', icon: Icons.content_cut, group: 'Selection', shortcut: 'Ctrl+X', enabled: hasSel, keywords: 'pindah', run: () => _setClipboard(clip.ClipboardMode.cut)),
      PaletteCommand(label: 'Paste here', icon: Icons.content_paste, group: 'Organize', shortcut: 'Ctrl+V', enabled: !clipboard.isEmpty, run: _pasteClipboard),
      PaletteCommand(label: 'Copy link(s)', icon: Icons.link, group: 'Selection', shortcut: 'Ctrl+L', enabled: hasSel, keywords: 'url share', run: () => _copyLinks(selection)),
      PaletteCommand(label: 'Delete selected', icon: Icons.delete_outline, group: 'Selection', shortcut: 'Del', enabled: hasSel, keywords: 'remove hapus', run: () => _deleteKeys(selection)),
      PaletteCommand(label: 'Select all', icon: Icons.select_all, group: 'Selection', shortcut: 'Ctrl+A', run: () => _fm.selectAll(true)),
      PaletteCommand(label: 'Clear selection', icon: Icons.deselect, group: 'Selection', shortcut: 'Esc', enabled: hasSel, run: _fm.clearSelection),
      PaletteCommand(label: 'Go up one level', icon: Icons.arrow_upward, group: 'Navigate', shortcut: 'Backspace', enabled: data.currentPrefix.isNotEmpty, run: _fm.goUp),
      PaletteCommand(label: 'Go to root', icon: Icons.home_outlined, group: 'Navigate', enabled: data.currentPrefix.isNotEmpty, run: () => _fm.loadFolder('')),
      PaletteCommand(label: 'Refresh', icon: Icons.refresh, group: 'Navigate', shortcut: 'F5', keywords: 'reload', run: _fm.refresh),
      PaletteCommand(label: 'Filter this folder', icon: Icons.filter_list, group: 'Navigate', shortcut: 'Ctrl+F', keywords: 'search find cari', run: () => _searchFocus.requestFocus()),
      PaletteCommand(label: 'List view', icon: Icons.view_list_outlined, group: 'View', shortcut: 'Ctrl+1', run: () => _fm.setViewMode(ViewMode.list)),
      PaletteCommand(label: 'Grid view', icon: Icons.grid_view_outlined, group: 'View', shortcut: 'Ctrl+2', keywords: 'thumbnails', run: () => _fm.setViewMode(ViewMode.grid)),
      PaletteCommand(label: 'Download history', icon: Icons.history, group: 'Transfers', shortcut: 'Ctrl+H', keywords: 'resume', run: _openDownloadHistory),
      PaletteCommand(label: 'MCP server settings', icon: Icons.hub_outlined, group: 'Settings', keywords: 'ai claude agent model context protocol', run: () => McpDialog.show(context)),
      PaletteCommand(label: 'Server settings', icon: Icons.settings_outlined, group: 'Settings', keywords: 'credentials bucket endpoint', run: _openSettings),
      PaletteCommand(label: 'Disconnect', icon: Icons.power_settings_new, group: 'Settings', keywords: 'logout add server', run: () => ref.read(activeServerProvider.notifier).disconnect()),
      for (final folder in data.folders)
        PaletteCommand(label: 'Open ${FileActions.nameOf(folder)}/', icon: Icons.folder_outlined, group: 'Folders', run: () => _fm.loadFolder(folder)),
      for (final s in servers)
        if (s.id != activeId)
          PaletteCommand(label: 'Switch to ${s.name}', icon: Icons.swap_horiz, group: 'Servers', run: () => ref.read(activeServerProvider.notifier).connect(s.id)),
    ];
  }

  void _openPalette() => showCommandPalette(context, _commands());

  // ---------------------------------------------------------------------------
  // Keyboard
  // ---------------------------------------------------------------------------

  bool get _isTyping {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText || ctx.findAncestorStateOfType<EditableTextState>() != null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final isDown = event is KeyDownEvent;
    if (!isDown && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final hw = HardwareKeyboard.instance;
    final ctrl = hw.isControlPressed || hw.isMetaPressed;
    final shift = hw.isShiftPressed;
    final alt = hw.isAltPressed;

    // Arrow navigation is the only thing that should auto-repeat.
    if (!_isTyping && !ctrl && !alt) {
      if (key == LogicalKeyboardKey.arrowDown) return _run(() => _fm.moveSelection(1, extend: shift));
      if (key == LogicalKeyboardKey.arrowUp) return _run(() => _fm.moveSelection(-1, extend: shift));
    }
    if (!isDown) return KeyEventResult.ignored;

    // Shortcuts that work even while typing in the filter box.
    if (ctrl && (key == LogicalKeyboardKey.keyK || (shift && key == LogicalKeyboardKey.keyP))) return _run(_openPalette);
    if (ctrl && key == LogicalKeyboardKey.keyF) return _run(() => _searchFocus.requestFocus());
    if (key == LogicalKeyboardKey.f5 || (ctrl && key == LogicalKeyboardKey.keyR)) return _run(_fm.refresh);
    if (ctrl && key == LogicalKeyboardKey.keyU) return _run(shift ? _pickAndUploadFolder : _pickAndUploadFiles);
    if (ctrl && shift && key == LogicalKeyboardKey.keyN) return _run(_createFolder);
    if (ctrl && key == LogicalKeyboardKey.keyH) return _run(_openDownloadHistory);
    if (ctrl && key == LogicalKeyboardKey.keyT) return _run(() => _tabs.newTab());
    if (ctrl && key == LogicalKeyboardKey.keyW) return _run(() => _tabs.closeTab(ref.read(tabsProvider).activeIndex));
    if (ctrl && key == LogicalKeyboardKey.tab) return _run(shift ? _tabs.activatePrevious : _tabs.activateNext);
    if (ctrl && key == LogicalKeyboardKey.digit1) return _run(() => _fm.setViewMode(ViewMode.list));
    if (ctrl && key == LogicalKeyboardKey.digit2) return _run(() => _fm.setViewMode(ViewMode.grid));
    if (key == LogicalKeyboardKey.escape) {
      if (_isTyping) return _run(() => _screenFocus.requestFocus());
      if (_data.selectedKeys.isNotEmpty) return _run(_fm.clearSelection);
      if (_data.searchFilter.isNotEmpty) return _run(_clearFilter);
      return KeyEventResult.ignored;
    }

    // Everything below would clash with text editing.
    if (_isTyping) return KeyEventResult.ignored;
    final selection = _data.selectedKeys.toList();

    if (key == LogicalKeyboardKey.f2 && selection.length == 1) return _run(() => _rename(selection.first));
    if (key == LogicalKeyboardKey.delete && selection.isNotEmpty) return _run(() => _deleteKeys(selection));
    if (ctrl && key == LogicalKeyboardKey.keyA) return _run(() => _fm.selectAll(true));
    if (ctrl && key == LogicalKeyboardKey.keyC && selection.isNotEmpty) return _run(() => _setClipboard(clip.ClipboardMode.copy));
    if (ctrl && key == LogicalKeyboardKey.keyX && selection.isNotEmpty) return _run(() => _setClipboard(clip.ClipboardMode.cut));
    if (ctrl && key == LogicalKeyboardKey.keyV) return _run(_pasteClipboard);
    if (ctrl && key == LogicalKeyboardKey.keyD && selection.isNotEmpty) return _run(() => _downloadKeys(selection));
    if (ctrl && key == LogicalKeyboardKey.keyL && selection.isNotEmpty) return _run(() => _copyLinks(selection));
    if (ctrl && (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) return _run(_openSelectionInNewTab);
    if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && selection.length == 1) {
      return _run(_openSelection);
    }
    if (key == LogicalKeyboardKey.backspace || (alt && key == LogicalKeyboardKey.arrowUp)) return _run(_fm.goUp);
    return KeyEventResult.ignored;
  }

  static KeyEventResult _run(void Function() action) {
    action();
    return KeyEventResult.handled;
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  ItemInteraction get _interaction => ItemInteraction(
        onSelect: (key, {ctrl = false, shift = false}) {
          _screenFocus.requestFocus();
          _fm.selectWithModifiers(key, ctrl: ctrl, shift: shift);
        },
        onToggleSelect: (key) {
          _screenFocus.requestFocus();
          _fm.toggleSelection(key);
        },
        onOpen: _openEntry,
        onContextMenu: _showItemMenu,
        onBackgroundPointerDown: () {
          _screenFocus.requestFocus();
          _fm.clearSelection();
        },
        onBackgroundContextMenu: _showBackgroundMenu,
        onOpenInNewTab: (folder) => _openInNewTab(folder.key, background: true),
      );

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(fileManagerProvider);
    final activeServerAsync = ref.watch(activeServerProvider);
    final serversAsync = ref.watch(serverListProvider);
    final uploadQueue = ref.watch(activeUploadQueueProvider);
    final downloadQueue = ref.watch(activeDownloadQueueProvider);
    final clipboard = ref.watch(clip.clipboardProvider);
    final logEntries = ref.watch(activityLogProvider);
    final transferSettings = ref.watch(transferSettingsProvider);
    final mcp = ref.watch(mcpServerProvider);
    final tabs = ref.watch(tabsProvider);

    // Keep the active tab pointed at wherever the user navigates, keep the
    // filter box in step when a tab switch restores another tab's filter,
    // and start over with one tab when the server changes.
    ref.listen(fileManagerProvider.select((d) => d.currentPrefix), (_, prefix) => _tabs.syncActivePrefix(prefix));
    ref.listen(fileManagerProvider.select((d) => d.searchFilter), (_, filter) {
      if (_searchController.text != filter) _searchController.text = filter;
    });
    ref.listen(activeServerProvider.select((s) => s.valueOrNull?.id), (prev, next) {
      if (prev != null && prev != next) _tabs.reset();
    });

    // desktop_drop keeps delivering events to targets hidden behind dialogs,
    // so only accept drops while this screen's route is on top.
    final isTopRoute = ModalRoute.of(context)?.isCurrent ?? true;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: activeServerAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error: $err')),
        data: (activeServer) {
          if (activeServer == null) {
            return const Center(child: Text('Not connected', style: TextStyle(color: AppColors.mutedForeground)));
          }

          final visible = data.visibleEntries;
          final selection = data.selectedKeys;
          final emptyState = EmptyFolderDropZone(
            filtered: data.searchFilter.isNotEmpty && (data.folders.isNotEmpty || data.files.isNotEmpty),
            onUploadFiles: _pickAndUploadFiles,
            onUploadFolder: _pickAndUploadFolder,
            onNewFolder: _createFolder,
          );

          Widget content;
          if (data.loading) {
            content = const Center(child: CircularProgressIndicator());
          } else if (data.errorMessage != null) {
            content = Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 32, color: AppColors.destructive),
                  const SizedBox(height: 8),
                  Text('Could not load this folder', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Text(
                      data.errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.mutedForeground, fontSize: 12.5),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton.icon(onPressed: _fm.refresh, icon: const Icon(Icons.refresh, size: 16), label: const Text('Try again')),
                ],
              ),
            );
          } else if (data.viewMode == ViewMode.grid) {
            content = FileGrid(
              entries: visible,
              selectedKeys: selection,
              client: _fm.client,
              interaction: _interaction,
              emptyState: emptyState,
              dropRegistry: _dropRegistry,
              dropHoverKey: _dropHover,
            );
          } else {
            content = FileTable(
              entries: visible,
              selectedKeys: selection,
              sortField: data.sortField,
              sortAsc: data.sortAsc,
              onSort: _fm.setSort,
              interaction: _interaction,
              onToggleSelectAll: _fm.selectAll,
              onDownload: (key) => _downloadKeys([key]),
              onCopyLink: (key) => _copyLinks([key]),
              onDelete: (key) => _deleteKeys([key]),
              onRename: _rename,
              emptyState: emptyState,
              dropRegistry: _dropRegistry,
              dropHoverKey: _dropHover,
            );
          }

          final singleSelected = selection.length == 1 ? selection.first : null;

          return Focus(
            focusNode: _screenFocus,
            autofocus: true,
            onKeyEvent: _onKey,
            child: DropTarget(
              enable: isTopRoute,
              onDragEntered: (d) => _onDragMove(d.globalPosition),
              onDragUpdated: (d) => _onDragMove(d.globalPosition),
              onDragExited: (_) => _onDragEnd(),
              onDragDone: _onDrop,
              child: Stack(
                children: [
                  Column(
                    children: [
                      AppHeader(
                        activeServer: activeServer,
                        servers: serversAsync.value ?? [activeServer],
                        onSwitchServer: (id) => ref.read(activeServerProvider.notifier).connect(id),
                        onSettings: _openSettings,
                        onDisconnect: () => ref.read(activeServerProvider.notifier).disconnect(),
                        onOpenPalette: _openPalette,
                        onOpenMcp: () => McpDialog.show(context),
                        mcpRunning: mcp.running,
                        mcpError: mcp.error != null,
                      ),
                      TabStrip(
                        state: tabs,
                        onActivate: _tabs.activate,
                        onClose: _tabs.closeTab,
                        onCloseOthers: _tabs.closeOthers,
                        onNewTab: () => _tabs.newTab(),
                        dropRegistry: _dropRegistry,
                        dropHoverKey: _dropHover,
                      ),
                      BreadcrumbBar(
                        segments: data.breadcrumbSegments,
                        onSegmentTap: _fm.loadFolder,
                        onUp: _fm.goUp,
                        onRefresh: _fm.refresh,
                        canGoUp: data.currentPrefix.isNotEmpty,
                        searchFocusNode: _searchFocus,
                        searchController: _searchController,
                        onSearchChanged: _fm.setSearchFilter,
                        dropRegistry: _dropRegistry,
                        dropHoverKey: _dropHover,
                      ),
                      FileToolbar(
                        selectionCount: selection.length,
                        totalCount: visible.length,
                        canOpenSelection: singleSelected != null && singleSelected.endsWith('/'),
                        viewMode: data.viewMode,
                        concurrentUploads: transferSettings.concurrentUploads,
                        concurrentDownloads: transferSettings.concurrentDownloads,
                        onConcurrentUploadsChanged: ref.read(transferSettingsProvider.notifier).setUploads,
                        onConcurrentDownloadsChanged: ref.read(transferSettingsProvider.notifier).setDownloads,
                        onUploadFiles: _pickAndUploadFiles,
                        onUploadFolder: _pickAndUploadFolder,
                        onNewFolder: _createFolder,
                        onBatchRename: _openBatchRename,
                        onOpenSelection: _openSelection,
                        onOpenSelectionInNewTab: _openSelectionInNewTab,
                        onDownloadSelected: () => _downloadKeys(selection.toList()),
                        onRenameSelected: () {
                          if (singleSelected != null) _rename(singleSelected);
                        },
                        onCopySelected: () => _setClipboard(clip.ClipboardMode.copy),
                        onMoveSelected: () => _setClipboard(clip.ClipboardMode.cut),
                        onCopyLinksSelected: () => _copyLinks(selection.toList()),
                        onDeleteSelected: () => _deleteKeys(selection.toList()),
                        onClearSelection: _fm.clearSelection,
                        onSelectAll: () => _fm.selectAll(true),
                        onViewModeChanged: _fm.setViewMode,
                        onDownloadHistory: _openDownloadHistory,
                      ),
                      ClipboardBar(
                        clipboard: clipboard,
                        onPaste: _pasteClipboard,
                        onCancel: () => ref.read(clip.clipboardProvider.notifier).clear(),
                      ),
                      Expanded(child: content),
                      if (uploadQueue != null)
                        TransferPanel(
                          queue: uploadQueue,
                          onClose: () => ref.read(activeUploadQueueProvider.notifier).closeAndClear(),
                        ),
                      if (downloadQueue != null)
                        TransferPanel(
                          queue: downloadQueue,
                          onClose: () => ref.read(activeDownloadQueueProvider.notifier).closeAndClear(),
                        ),
                      StatusBar(data: data, onOpenPalette: _openPalette),
                      ActivityLogPanel(entries: logEntries),
                    ],
                  ),
                  Positioned.fill(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _dragging,
                      builder: (context, dragging, _) {
                        if (!dragging) return const SizedBox.shrink();
                        return ValueListenableBuilder<String?>(
                          valueListenable: _dropHover,
                          builder: (context, hover, _) => DropOverlay(
                            targetLabel: _folderLabel(hover ?? data.currentPrefix),
                            intoFolder: hover != null && hover != data.currentPrefix,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
