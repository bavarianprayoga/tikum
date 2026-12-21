import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/users/help_screen.dart';
import 'package:tikum/features/users/terms_screen.dart';

import 'test_app.dart';

/// Help and Terms behind a small router, on a tall view so every row is
/// built and on screen.
Future<void> _pump(
  WidgetTester tester,
  String location, {
  String email = '',
}) async {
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
      overrides: [contactEmailProvider.overrideWithValue(email)],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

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

  testWidgets('Help shows Contact us and opens a mailto link', (tester) async {
    final launcher = installFakeLauncher();
    await _pump(tester, '/settings/help', email: 'help@tikum.app');

    expect(find.text('Send feedback'), findsNothing);
    expect(find.text('Tikum 1.0.0'), findsOneWidget);
    await tester.tap(find.text('Contact us'));
    await tester.pumpAndSettle();

    expect(launcher.launched, ['mailto:help@tikum.app']);
  });

  testWidgets('Contact us shows the address when no app can open it', (
    tester,
  ) async {
    installFakeLauncher().failWith = PlatformException(
      code: 'ACTIVITY_NOT_FOUND',
    );
    await _pump(tester, '/settings/help', email: 'help@tikum.app');

    await tester.tap(find.text('Contact us'));
    await tester.pumpAndSettle();

    expect(
      find.text("Couldn't open your email app. Email us at help@tikum.app."),
      findsOneWidget,
    );
  });

  testWidgets('Help hides Contact us without an address', (tester) async {
    await _pump(tester, '/settings/help');

    expect(find.text('Contact us'), findsNothing);
  });

  testWidgets('Terms shows the real text without a sample notice', (
    tester,
  ) async {
    await _pump(tester, '/settings/terms');

    expect(find.text('Updated 8 December 2026'), findsOneWidget);
    expect(find.text('Sample text'), findsNothing);
    expect(find.text('What we store'), findsOneWidget);
    expect(find.textContaining('only if you allow it'), findsOneWidget);
    expect(
      find.textContaining(
        'Others see your name, username, photo, '
        'interests, when you joined and how many friends '
        "you have. They also see the sessions you're "
        "hosting and how many you've hosted and attended. "
        'Your email and home area stay private.',
      ),
      findsOneWidget,
    );
  });
}
