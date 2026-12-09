import 'dart:async' show unawaited;

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/router.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

import 'test_app.dart';

void main() {
  test('an invite deep link opened signed out comes back after login', () {
    final login = authRedirect(
      const AuthState(),
      Uri.parse('https://api.example.ts.net/s/s17'),
    );
    expect(login, '/login?from=%2Fs%2Fs17');
    expect(
      authRedirect(const AuthState(signedIn: true), Uri.parse(login!)),
      '/s/s17',
    );
  });

  testWidgets('/s/<id> opens the session, and its host can cancel it', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/s/s19');
    await tester.pumpAndSettle();

    expect(find.text('Your session'), findsOneWidget);
    expect(find.text('Coffee Cupping'), findsWidgets);

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is TikumIcon && w.icon == TikumIcons.more,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add to calendar'), findsOneWidget);
    expect(find.text('Copy invite link'), findsOneWidget);

    // s19 is a normal upcoming session: the only Cancel is in the sheet.
    await tester.tap(find.text('Cancel session'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel Coffee Cupping?'), findsOneWidget);
  });

  group('back from a session opened by a link goes Home', () {
    testWidgets('with the header back arrow', (tester) async {
      await pumpTikumApp(tester);
      _router(tester).go('/s/s19');
      await tester.pumpAndSettle();
      expect(find.byType(SessionDetailScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);

      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();

      expect(find.byType(SessionDetailScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('with the system back, which no longer closes the app', (
      tester,
    ) async {
      await pumpTikumApp(tester);
      _router(tester).go('/s/s19');
      await tester.pumpAndSettle();

      // false = nothing handled it, so Android would close the activity.
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();

      expect(find.byType(SessionDetailScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('a session pushed over Home still just pops', (tester) async {
      await pumpTikumApp(tester);
      final router = _router(tester)..go('/home');
      await tester.pumpAndSettle();
      unawaited(router.push('/session/s19'));
      await tester.pumpAndSettle();
      expect(find.byType(SessionDetailScreen), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();

      expect(find.byType(SessionDetailScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(router.canPop(), isFalse);
    });
  });
}

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));
