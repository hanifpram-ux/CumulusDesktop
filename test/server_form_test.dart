import 'package:cumulus_desktop/screens/server_form_screen.dart';
import 'package:cumulus_desktop/servers/protocol_info.dart';
import 'package:cumulus_desktop/servers/server_config.dart';
import 'package:cumulus_desktop/storage/trusted_hosts.dart';
import 'package:cumulus_desktop/widgets/host_trust_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpForm(WidgetTester tester, StorageProtocol protocol) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final existing = ServerConfig(
    id: 'x',
    name: 'x',
    protocol: protocol,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    fields: const {},
  );
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: ServerFormScreen(existing: existing, onDone: (_) {}, onCancel: () {})),
      ),
    ),
  ));
}

void main() {
  testWidgets('FTP is encrypted by default and warns about plain FTP', (tester) async {
    await _pumpForm(tester, StorageProtocol.ftp);
    final choices = ProtocolRegistry.fieldConfig['ftpSecurity']!;
    expect(find.text(choices.choices['explicit']!), findsOneWidget);
    expect(find.text(choices.choiceWarnings['plain']!), findsNothing);
    await tester.tap(find.text(choices.choices['explicit']!));
    await tester.pumpAndSettle();
    await tester.tap(find.text(choices.choices['plain']!).last);
    await tester.pumpAndSettle();
    expect(find.text(choices.choiceWarnings['plain']!), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SFTP offers to browse for a private key', (tester) async {
    await _pumpForm(tester, StorageProtocol.sftp);
    expect(find.byTooltip('Browse'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a changed server identity is trusted only on request', (tester) async {
    bool? accepted;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => accepted = await showHostTrustDialog(
            context,
            HostTrustException(
              kind: HostIdentityKind.sshHostKey,
              host: 'example.com',
              port: 22,
              fingerprint: 'SHA256:abc',
              changed: true,
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('has changed'), findsOneWidget);
    expect(find.text('SHA256:abc'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(accepted, isFalse);
  });
}
