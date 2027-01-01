import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'mcp/mcp_server.dart';
import 'screens/root_screen.dart';
import 'theme/app_theme.dart';
import 'transfers/download_history_providers.dart';
import 'widgets/app_toast.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  const windowOptions = WindowOptions(
    size: Size(1280, 800),
    minimumSize: Size(900, 600),
    center: true,
    backgroundColor: Colors.transparent,
    titleBarStyle: TitleBarStyle.normal,
    title: 'Cumulus',
  );
  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });
  // Intercept the close button so onWindowClose (below) gets a chance to
  // flush pending download-history writes before the process actually exits
  // — otherwise a download interrupted by closing the app could lose its
  // last few progress updates to the write debounce and resume further back
  // than necessary next launch.
  await windowManager.setPreventClose(true);

  runApp(const ProviderScope(child: CumulusApp()));
}

class CumulusApp extends StatelessWidget {
  const CumulusApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Cumulus',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: AppToast.messengerKey,
      theme: buildCumulusTheme(),
      home: const _WindowCloseFlusher(child: RootScreen()),
    );
  }
}

/// Flushes the download-history debounce to disk before letting the window
/// actually close, so an in-progress download interrupted by quitting the
/// app resumes from its true last-written byte count next launch instead of
/// whatever was on disk up to 500ms earlier.
class _WindowCloseFlusher extends ConsumerStatefulWidget {
  const _WindowCloseFlusher({required this.child});
  final Widget child;

  @override
  ConsumerState<_WindowCloseFlusher> createState() => _WindowCloseFlusherState();
}

class _WindowCloseFlusherState extends ConsumerState<_WindowCloseFlusher> with WindowListener {
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    // Start the built-in MCP server if the user left it enabled last time.
    WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(mcpServerProvider.notifier).init());
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() async {
    await ref.read(downloadHistoryProvider.notifier).flushNow();
    await ref.read(mcpServerProvider.notifier).stop();
    await windowManager.destroy();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
