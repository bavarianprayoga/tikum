import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/features/users/help_screen.dart';
import 'package:tikum/features/users/terms_screen.dart';

/// Help and Terms behind a small router, on a tall view so every row is
/// built and on screen.
Future<void> _pump(WidgetTester tester, String location) async {
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/settings/help',
        builder: (context, state) => const HelpScreen(),
      ),
      GoRoute(
        path: '/settings/terms',
        builder: (context, state) => const TermsScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

TikumButton _button(WidgetTester tester, String label) =>
    tester.widget<TikumButton>(find.widgetWithText(TikumButton, label));

void main() {
  const payAnswer =
      'No. Tikum shows the fee, and you pay the host directly at or before '
      'the session.';

  testWidgets('Help shows Common questions and opens an answer', (
    tester,
  ) async {
    await _pump(tester, '/settings/help');

    expect(find.text('Common questions'), findsOneWidget);
    expect(find.text(payAnswer), findsNothing);

    await tester.tap(find.text('Do I pay in the app?'));
    await tester.pumpAndSettle();

    expect(find.text(payAnswer), findsOneWidget);
  });

  testWidgets('Send feedback is enabled from 10 characters', (tester) async {
    await _pump(tester, '/settings/help');

    expect(_button(tester, 'Send feedback').onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'Too short');
    await tester.pumpAndSettle();
    expect(_button(tester, 'Send feedback').onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'Please add a dark map');
    await tester.pumpAndSettle();
    expect(_button(tester, 'Send feedback').onPressed, isNotNull);
  });

  testWidgets('Terms shows What changed and switches to Privacy', (
    tester,
  ) async {
    await _pump(tester, '/settings/terms');

    expect(find.text('What changed'), findsOneWidget);
    expect(find.text('Using Tikum'), findsOneWidget);
    expect(find.text('Location'), findsNothing);

    await tester.tap(find.text('Privacy'));
    await tester.pumpAndSettle();

    expect(find.text('Location'), findsOneWidget);
    expect(find.text('Using Tikum'), findsNothing);
  });
}
