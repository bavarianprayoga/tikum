import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/users/help_screen.dart';

import 'test_app.dart';

/// Help behind a small router, on a tall view so every row is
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
}
