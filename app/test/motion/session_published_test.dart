import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/models/models.dart' show Session;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/sessions/host_session_view.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

import '../test_app.dart';

final _rise = find.byKey(const ValueKey('host-ticket-rise'));

double _opacity(WidgetTester tester) => tester.widget<Opacity>(_rise).opacity;

double _dy(WidgetTester tester) => tester
    .widget<Transform>(
      find.descendant(of: _rise, matching: find.byType(Transform)).first,
    )
    .transform
    .getTranslation()
    .y;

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
    testWidgets('created flag plays the rise once', (tester) async {
      final router = await _pump(tester, '/session/s19?created=1');
      await _pumpUntilFound(tester, _rise);

      final tween = tester.widget<TweenAnimationBuilder<double>>(
        find
            .ancestor(
              of: _rise,
              matching: find.byType(TweenAnimationBuilder<double>),
            )
            .first,
      );
      expect(tween.duration, TikumMotion.signature);
      expect(tween.curve, TikumMotion.enter);

      final samples = <(double, double)>[];
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        samples.add((_opacity(tester), _dy(tester)));
      }
      // Part-way: partly faded in and still below its place.
      expect(
        samples.any((s) => s.$1 > 0 && s.$1 < 1 && s.$2 > 0 && s.$2 < 24),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(_opacity(tester), 1);
      expect(_dy(tester), 0);

      // Coming back to the page does not replay it.
      unawaited(router.push('/session/s19/invite'));
      await tester.pumpAndSettle();
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(_opacity(tester), 1);
      expect(_dy(tester), 0);
      await tester.pumpAndSettle();
    });

    testWidgets('open session toast offers Share', (tester) async {
      final open = await _s19(tester, 'open');
      await _pump(tester, '/session/s19?created=1', host: open);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Session created'), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, 'Share'), findsOneWidget);
      expect(find.text('Invite friends'), findsNothing);
    });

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

      expect(_rise, findsNothing);
      expect(find.text('Session created'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('reduced motion: a short fade without the rise', (
      tester,
    ) async {
      await _pump(tester, '/session/s19?created=1', reduced: true);
      await _pumpUntilFound(tester, _rise);

      final tween = tester.widget<TweenAnimationBuilder<double>>(
        find
            .ancestor(
              of: _rise,
              matching: find.byType(TweenAnimationBuilder<double>),
            )
            .first,
      );
      expect(tween.duration, const Duration(milliseconds: 100));
      expect(_dy(tester), 0);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(_dy(tester), 0);
      }
      await tester.pumpAndSettle();
      expect(_opacity(tester), 1);
      // The confirmation still shows.
      expect(find.text('Session created'), findsOneWidget);
    });
  });
}
