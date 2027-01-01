import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cumulus_desktop/theme/app_theme.dart';

void main() {
  testWidgets('App theme builds and renders a basic scaffold', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCumulusTheme(),
        home: const Scaffold(body: Center(child: Text('Cumulus'))),
      ),
    );

    expect(find.text('Cumulus'), findsOneWidget);
  });
}
