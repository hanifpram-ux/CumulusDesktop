import 'package:cumulus_desktop/servers/protocol_info.dart';
import 'package:cumulus_desktop/servers/server_config.dart';
import 'package:cumulus_desktop/state/file_manager_state.dart';
import 'package:cumulus_desktop/storage/storage_models.dart';
import 'package:cumulus_desktop/theme/app_theme.dart';
import 'package:cumulus_desktop/widgets/app_header.dart';
import 'package:cumulus_desktop/widgets/breadcrumb_bar.dart';
import 'package:cumulus_desktop/widgets/command_palette.dart';
import 'package:cumulus_desktop/widgets/drop_zone.dart';
import 'package:cumulus_desktop/widgets/file_table.dart';
import 'package:cumulus_desktop/widgets/file_toolbar.dart';
import 'package:cumulus_desktop/widgets/item_interaction.dart';
import 'package:cumulus_desktop/widgets/status_bar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Renders the reworked browser chrome at the window's minimum width (900px)
/// to catch layout overflows, and checks the core interactions.
void main() {
  Future<void> pumpAt900(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildCumulusTheme(), home: Scaffold(body: child)));
  }

  final server = ServerConfig(
    id: 's1',
    name: 'My very long production bucket name',
    protocol: StorageProtocol.r2,
    createdAt: DateTime(2025),
    updatedAt: DateTime(2025),
    fields: {'bucket': 'assets-bucket-with-a-long-name'},
  );

  FileToolbar toolbar({int selection = 0, VoidCallback? onUpload}) => FileToolbar(
        selectionCount: selection,
        totalCount: 10,
        canOpenSelection: selection == 1,
        viewMode: ViewMode.list,
        concurrentUploads: 20,
        concurrentDownloads: 20,
        onConcurrentUploadsChanged: (_) {},
        onConcurrentDownloadsChanged: (_) {},
        onUploadFiles: onUpload ?? () {},
        onUploadFolder: () {},
        onNewFolder: () {},
        onBatchRename: () {},
        onOpenSelection: () {},
        onOpenSelectionInNewTab: () {},
        onDownloadSelected: () {},
        onRenameSelected: () {},
        onCopySelected: () {},
        onMoveSelected: () {},
        onCopyLinksSelected: () {},
        onDeleteSelected: () {},
        onClearSelection: () {},
        onSelectAll: () {},
        onViewModeChanged: (_) {},
        onDownloadHistory: () {},
      );

  testWidgets('header, breadcrumb, toolbar and status bar fit at 900px', (tester) async {
    final data = FileManagerData.initial().copyWith(
      currentPrefix: 'photos/2024/summer/',
      folders: ['photos/2024/summer/a/'],
      files: const [StorageFile(key: 'photos/2024/summer/x.jpg', size: 2048, lastModified: '2025-01-01T00:00:00Z')],
      selectedKeys: {'photos/2024/summer/x.jpg'},
    );
    await pumpAt900(
      tester,
      Column(
        children: [
          AppHeader(
            activeServer: server,
            servers: [server],
            onSwitchServer: (_) {},
            onSettings: () {},
            onDisconnect: () {},
            onOpenPalette: () {},
            onOpenMcp: () {},
            mcpRunning: true,
            mcpError: false,
          ),
          BreadcrumbBar(
            segments: data.breadcrumbSegments,
            onSegmentTap: (_) {},
            onUp: () {},
            onRefresh: () {},
            searchFocusNode: FocusNode(),
            searchController: TextEditingController(),
            onSearchChanged: (_) {},
            canGoUp: true,
          ),
          toolbar(),
          toolbar(selection: 1),
          const Spacer(),
          StatusBar(data: data, onOpenPalette: () {}),
        ],
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Upload files'), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('MCP'), findsOneWidget);
  });

  testWidgets('file table: click selects, Ctrl+click toggles, double-click opens', (tester) async {
    final entries = [
      BrowserEntry.folder('docs/'),
      BrowserEntry.file(const StorageFile(key: 'a.txt', size: 10, lastModified: '')),
      BrowserEntry.file(const StorageFile(key: 'b.txt', size: 20, lastModified: '')),
    ];
    var selected = <String>{};
    BrowserEntry? opened;
    BrowserEntry? openedInTab;
    var cleared = 0;

    late StateSetter rebuild;
    await pumpAt900(
      tester,
      StatefulBuilder(builder: (context, setState) {
        rebuild = setState;
        return FileTable(
          entries: entries,
          selectedKeys: selected,
          sortField: SortField.name,
          sortAsc: true,
          onSort: (_) {},
          interaction: ItemInteraction(
            onSelect: (key, {ctrl = false, shift = false}) => rebuild(() {
              if (!ctrl) {
                selected = {key};
              } else if (selected.contains(key)) {
                selected = {...selected}..remove(key);
              } else {
                selected = {...selected, key};
              }
            }),
            onToggleSelect: (key) {},
            onOpen: (e) => opened = e,
            onContextMenu: (_, _, _) {},
            onBackgroundPointerDown: () => rebuild(() {
              cleared++;
              selected = {};
            }),
            onBackgroundContextMenu: (_) {},
            onOpenInNewTab: (e) => openedInTab = e,
          ),
          onToggleSelectAll: (_) {},
          onDownload: (_) {},
          onCopyLink: (_) {},
          onDelete: (_) {},
          onRename: (_) {},
          emptyState: const SizedBox(),
        );
      }),
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('a.txt'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(selected, {'a.txt'});
    expect(cleared, 0, reason: 'clicking an item must not count as a background click');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('b.txt'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 600));
    expect(selected, {'a.txt', 'b.txt'});

    await tester.tap(find.text('docs'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('docs'));
    await tester.pump();
    expect(opened?.key, 'docs/');

    // Middle-click on a folder opens it in a new tab.
    await tester.tap(find.text('docs'), buttons: kMiddleMouseButton);
    await tester.pump();
    expect(openedInTab?.key, 'docs/');

    // Empty space below the rows clears the selection.
    await tester.tapAt(const Offset(450, 500));
    await tester.pump();
    expect(cleared, 1);
    expect(selected, isEmpty);
  });

  testWidgets('empty folder shows the drop zone with upload buttons', (tester) async {
    var uploads = 0;
    await pumpAt900(
      tester,
      EmptyFolderDropZone(onUploadFiles: () => uploads++, onUploadFolder: () {}, onNewFolder: () {}),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Drag & drop'), findsOneWidget);
    await tester.tap(find.text('Upload files'));
    expect(uploads, 1);
  });

  testWidgets('command palette filters and runs a command with Enter', (tester) async {
    var ran = '';
    await pumpAt900(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showCommandPalette(context, [
            PaletteCommand(label: 'Upload files…', icon: Icons.upload, run: () => ran = 'upload'),
            PaletteCommand(label: 'New folder', icon: Icons.folder, run: () => ran = 'folder'),
            PaletteCommand(label: 'Delete selected', icon: Icons.delete, enabled: false, run: () => ran = 'delete'),
          ]),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('New folder'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'fold');
    await tester.pump();
    expect(find.text('Upload files…'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, 'folder');
  });

  test('drop registry is empty-safe', () {
    expect(FolderDropRegistry().folderAt(Offset.zero), isNull);
  });
}
