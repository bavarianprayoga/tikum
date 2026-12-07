import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

/// Fixtures are read synchronously from disk (flutter test runs in the
/// package root), so loading completes inside the fake-async test zone.
TikumApi _testApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async => File(key).readAsStringSync(),
  ),
);

Future<void> _pumpDetail(WidgetTester tester, String id) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(_testApi())],
      child: MaterialApp(
        theme: tikumTheme(),
        home: SessionDetailScreen(sessionId: id),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('s11: Leave session shows the split-total price change', (
    tester,
  ) async {
    await _pumpDetail(tester, 's11');

    expect(find.text('Leave session'), findsOneWidget);
    await tester.tap(find.text('Leave session'));
    await tester.pumpAndSettle();

    expect(find.text('Leave Badminton Doubles?'), findsOneWidget);
    expect(find.text('Price rises for the others'), findsOneWidget);
    expect(find.text('Rp62.5k → Rp71.4k / person'), findsOneWidget);
    expect(find.text('Stay'), findsOneWidget);
    expect(find.text('Leave'), findsOneWidget);

    // The reason is required.
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.text('Add a reason for the host.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'misclick');
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.text('You left Badminton Doubles'), findsOneWidget);
    expect(find.text('Leave session'), findsNothing);
  });

  testWidgets('s15: Request to join confirms, then becomes Cancel request', (
    tester,
  ) async {
    await _pumpDetail(tester, 's15');

    expect(find.text('Request to join'), findsOneWidget);
    await tester.tap(find.text('Request to join'));
    await tester.pumpAndSettle();

    // The confirmation page; Back joins nothing.
    expect(find.text('The host reviews requests'), findsOneWidget);
    Navigator.of(tester.element(find.text('The host reviews requests'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Request to join'), findsOneWidget);

    await tester.tap(find.text('Request to join'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send request'));
    await tester.pumpAndSettle();

    expect(find.text('Cancel request'), findsOneWidget);
    expect(find.text('Request to join'), findsNothing);
  });

  testWidgets('s4: Accept & join becomes Leave session', (tester) async {
    await _pumpDetail(tester, 's4');

    expect(find.text('Accept & join'), findsOneWidget);
    await tester.tap(find.text('Accept & join'));
    await tester.pumpAndSettle();

    expect(find.text('Leave session'), findsOneWidget);
    expect(find.text('Accept & join'), findsNothing);
  });

  testWidgets('s4-full: shows the full notice', (tester) async {
    await _pumpDetail(tester, 's4-full');

    expect(
      find.text("This session is full, so you can't join"),
      findsOneWidget,
    );
    expect(find.text('Full'), findsOneWidget);
  });
}
