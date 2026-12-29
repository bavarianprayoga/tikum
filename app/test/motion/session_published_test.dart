import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart' show TikumTabBar;
import 'package:tikum/core/widgets/ticket.dart';
import 'package:tikum/features/participants/invite_friends_screen.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/host_session_view.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

import '../test_app.dart';

final _print = find.byKey(const ValueKey('host-ticket-print'));

/// The top of what's under the ticket.
double _underAt(WidgetTester tester) =>
    tester.getTopLeft(find.byType(TikumFeeSummary)).dy;

/// Pumps frames until [finder] finds something (at most 40).
Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(finder, findsWidgets);
}

/// The app's `/session/:id` at [location].
Future<GoRouter> _pump(
  WidgetTester tester,
  String location, {
  bool reduced = false,
}) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/session/:id',
        builder: (context, state) =>
            SessionDetailScreen(sessionId: state.pathParameters['id']!),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(TikumApi(backend: fileBackedBackend())),
      ],
      child: MaterialApp.router(
        theme: tikumTheme(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
      ),
    ),
  );
  return router;
}

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

/// Expects "Session created" to be nowhere until Create has left, and then
/// to stay on the session page.
Future<void> _showsOnce(WidgetTester tester) async {
  final shown = <bool>[];
  for (var i = 0; i < 120; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    final toast = find.text('Session created').evaluate().isNotEmpty;
    if (toast) expect(find.byType(CreateSessionScreen), findsNothing);
    if (shown.isEmpty || shown.last != toast) shown.add(toast);
  }
  expect(shown, [false, true]);
  expect(find.text('Session created'), findsOneWidget);
  await tester.pumpAndSettle();
}

void main() {
  group('Session published', () {
    // It showed on the page that was leaving, went with it and came back.
    // Every way in goes through the app's own router and Create.
    for (final (way, open) in <(String, Future<void> Function(WidgetTester))>[
      // The draft has the new session's id, so the session is there already
      // in the page's first frame.
      (
        'a draft from the Create tab',
        (tester) async {
          await ProviderScope.containerOf(
                tester.element(find.byType(TikumTabBar)),
              )
              .read(apiProvider)
              .patch(
                '/sessions/d-futsal-night',
                body: {
                  'place_name': 'GOR Bintaro',
                  'address': 'Jl. 1',
                  'area_id': 1,
                },
              );
          await tester.tap(
            find.descendant(
              of: find.byType(TikumTabBar),
              matching: find.text('Create'),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Futsal Night'));
        },
      ),
      (
        'Host again on a session from a list',
        (tester) async {
          unawaited(_router(tester).push('/session/s1'));
          await tester.pumpAndSettle();
          unawaited(_router(tester).push('/create/new?hostAgain=s1'));
        },
      ),
      (
        'Host again on a session from a link',
        (tester) async {
          _router(tester).go('/session/s1');
          await tester.pumpAndSettle();
          unawaited(_router(tester).push('/create/new?hostAgain=s1'));
        },
      ),
    ]) {
      testWidgets('the toast shows once, after Create has left: $way', (
        tester,
      ) async {
        await pumpTikumApp(tester);
        await open(tester);
        await tester.pumpAndSettle();
        expect(find.byType(CreateSessionScreen), findsOneWidget);
        await tester.tap(find.text('Create session').last);

        await _showsOnce(tester);
        await tester.tap(find.widgetWithText(SnackBarAction, 'Invite'));
        await tester.pumpAndSettle();
        expect(find.byType(InviteFriendsScreen), findsOneWidget);
      });
    }

    testWidgets('the toast shows once from a link', (tester) async {
      await pumpTikumApp(tester);
      _router(tester).go('/session/s19?created=1');
      await _showsOnce(tester);

      // Loading the session again doesn't bring it back.
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(find.text('Session created'), findsNothing);
      ProviderScope.containerOf(tester.element(find.byType(HostSessionView)))
          .invalidate(sessionProvider);
      await tester.pumpAndSettle();
      expect(find.text('Session created'), findsNothing);
    });

    // Every invitation to a full session is refused.
    testWidgets('the toast has no Invite on a full session', (tester) async {
      await _pump(tester, '/session/s1-full?created=1');
      await tester.pumpAndSettle();

      expect(find.text('Session created'), findsOneWidget);
      expect(find.text('Invite'), findsNothing);
    });

    testWidgets('visiting the host view normally plays nothing', (
      tester,
    ) async {
      await _pump(tester, '/session/s19');
      await _pumpUntilFound(tester, find.byType(HostSessionView));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(_print, findsNothing);
      expect(find.text('Session created'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('reduced motion: a short fade in place', (tester) async {
      await _pump(tester, '/session/s19?created=1', reduced: true);
      await _pumpUntilFound(tester, _print);
      final at = _underAt(tester);
      expect(tester.widget(_print), isA<Opacity>());
      await tester.pump(const Duration(milliseconds: 50));
      expect(_underAt(tester), at);
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.widget<Opacity>(_print).opacity, 1);
      await tester.pumpAndSettle();
      // The confirmation still shows.
      expect(find.text('Session created'), findsOneWidget);
    });
  });
}
