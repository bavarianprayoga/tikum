import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart' show Session;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/ticket.dart';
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

/// The app's `/session/:id` and invite routes at [location]. [host] replaces
/// the session details with a host view of that session.
Future<GoRouter> _pump(
  WidgetTester tester,
  String location, {
  Session? host,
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
        builder: (context, state) => host != null
            ? HostSessionView(session: host)
            : SessionDetailScreen(sessionId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/session/:id/invite',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('Invite page'))),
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

/// s19 (hosted by the user) with [privacy].
Future<Session> _s19(WidgetTester tester, String privacy) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(TikumApi(backend: fileBackedBackend())),
      ],
      child: MaterialApp(
        theme: tikumTheme(),
        home: const SessionDetailScreen(sessionId: 's19'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final s = tester
      .widget<HostSessionView>(find.byType(HostSessionView))
      .session;
  return Session.fromJson({...s.toJson(), 'privacy': privacy});
}

void main() {
  group('Session published', () {
    testWidgets('friend-only toast offers Invite friends', (tester) async {
      final friendOnly = await _s19(tester, 'friend_only');
      await _pump(tester, '/session/s19?created=1', host: friendOnly);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Session created'), findsOneWidget);
      final invite = find.widgetWithText(SnackBarAction, 'Invite friends');
      expect(invite, findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, 'Share'), findsNothing);

      await tester.tap(invite);
      await tester.pumpAndSettle();
      expect(find.text('Invite page'), findsOneWidget);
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
