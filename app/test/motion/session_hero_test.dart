import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/models.dart' show Session, asJson;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/skeleton.dart';
import 'package:tikum/features/discover/browse_session_card.dart';
import 'package:tikum/features/sessions/my_sessions_screen.dart'
    show SessionRow;
import 'package:tikum/features/sessions/session_detail_screen.dart';

import '../test_app.dart';

const _id = 's4';

/// Answers from the sample backend; while [hold] is set, `GET /sessions/<id>`
/// waits for it.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  Completer<void>? hold;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final hold = this.hold;
    if (hold != null && method == 'GET' && path == '/sessions/$_id') {
      await hold.future;
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// The session as a list would hold it.
Future<Session> _session(WidgetTester tester, SampleBackend backend) async {
  final json = await tester.runAsync(
    () => backend.handle('GET', '/sessions/$_id'),
  );
  return Session.fromJson(asJson(json));
}

Widget _app(TikumApi api, {required GoRouter router, bool reduced = false}) =>
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(api)],
      child: MaterialApp.router(
        theme: tikumTheme(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
      ),
    );

/// A list showing [session] once per tag in [tags], and the app's
/// `/session/:id` route.
GoRouter _router(
  Session session,
  List<String> tags, {
  String? initial,
}) => GoRouter(
  initialLocation: initial ?? '/list',
  routes: [
    GoRoute(
      path: '/list',
      builder: (context, state) => Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final tag in tags) BrowseSessionCard(session, heroTag: tag),
          ],
        ),
      ),
    ),
    GoRoute(
      path: '/session/:id',
      builder: (context, state) =>
          SessionDetailScreen.route(state.pathParameters['id']!, state.extra),
    ),
  ],
);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Matcher _pieces(String tag) => unorderedEquals([
  for (final part in [
    'surface',
    'band',
    'category',
    'time',
    'photo',
    'title',
    'venue',
    'slots',
    'price',
  ])
    '$tag/$part',
]);

/// The ticket Hero tags under [scope].
List<Object> _tagsIn(WidgetTester tester, Finder scope) => [
  for (final hero in tester.widgetList<Hero>(
    find.descendant(
      of: scope,
      matching: find.byType(Hero, skipOffstage: false),
      skipOffstage: false,
    ),
  ))
    if (hero.tag is String && (hero.tag as String).startsWith('session-cover'))
      hero.tag,
];

Finder get _detail => find.byType(SessionDetailScreen, skipOffstage: false);

Finder get _spinner => find.byType(CircularProgressIndicator);

void main() {
  group('Session cover Hero', () {
    testWidgets('detail draws the passed session while loading', (
      tester,
    ) async {
      _phone(tester);
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      final session = await _session(tester, backend);
      final hold = transport.hold = Completer<void>();
      final tag = sessionHeroTag('search', _id);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(
              TikumApi(backend: backend, live: transport),
            ),
          ],
          child: MaterialApp(
            theme: tikumTheme(),
            home: SessionDetailScreen(
              sessionId: _id,
              initial: session,
              heroTag: tag,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      // The GET is still out: the list's copy is on screen, no spinner.
      expect(hold.isCompleted, isFalse);
      expect(_spinner, findsNothing);
      expect(find.text(session.name), findsWidgets);
      expect(_tagsIn(tester, _detail), _pieces(tag));

      hold.complete();
      await tester.pumpAndSettle();
      expect(_spinner, findsNothing);
      expect(find.text(session.name), findsWidgets);
      expect(_tagsIn(tester, _detail), _pieces(tag));
    });

    testWidgets('cover Hero tags match between list and detail', (
      tester,
    ) async {
      _phone(tester);
      final backend = fileBackedBackend();
      final session = await _session(tester, backend);
      final tag = sessionHeroTag('category', _id);
      await tester.pumpWidget(
        _app(
          TikumApi(backend: backend, live: _Transport(backend)),
          router: _router(session, [tag]),
        ),
      );
      await tester.pumpAndSettle();
      expect(_tagsIn(tester, find.byType(BrowseSessionCard)), _pieces(tag));

      await tester.tap(find.byType(BrowseSessionCard));
      // The route (and the flight) starts on the frame after the push.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
      expect(_tagsIn(tester, _detail), _pieces(tag));

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SessionDetailScreen), findsOneWidget);
      expect(_tagsIn(tester, _detail), _pieces(tag));
    });

    testWidgets('names fly above the photo, and the surface lets go', (
      tester,
    ) async {
      _phone(tester);
      final backend = fileBackedBackend();
      final session = await _session(tester, backend);
      final tag = sessionHeroTag('sessions', _id);
      await tester.pumpWidget(
        _app(
          TikumApi(backend: backend, live: _Transport(backend)),
          router: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) =>
                    Scaffold(body: SessionRow(session, heroTag: tag)),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Flights are drawn in the order their pieces have on the list ticket.
      final order = [
        for (final e in find.byType(Hero).evaluate())
          (e.widget as Hero).tag.toString().split('/').last,
      ];
      expect(order.first, 'surface');
      expect(order.indexOf('photo'), lessThan(order.indexOf('title')));
      expect(order.indexOf('band'), lessThan(order.indexOf('category')));

      final surface = find.byType(Hero).evaluate().first;
      double opacity(double t) {
        final shuttle = (surface.widget as Hero).flightShuttleBuilder!(
          surface,
          AlwaysStoppedAnimation(t),
          HeroFlightDirection.push,
          surface,
          surface,
        ) as FadeTransition;
        return shuttle.opacity.value;
      }

      expect(opacity(0.5), 1);
      expect(opacity(1), 0);
    });

    testWidgets('same session in two Home sections does not crash on open', (
      tester,
    ) async {
      _phone(tester);
      final backend = fileBackedBackend();
      final session = await _session(tester, backend);
      final first = sessionHeroTag('home-recommended', _id);
      final second = sessionHeroTag('home-friends', _id);
      expect(first, isNot(second));
      await tester.pumpWidget(
        _app(
          TikumApi(backend: backend, live: _Transport(backend)),
          router: _router(session, [first, second]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BrowseSessionCard), findsNWidgets(2));

      await tester.tap(find.byType(BrowseSessionCard).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(SessionDetailScreen), findsOneWidget);
      expect(_tagsIn(tester, _detail), _pieces(second));
    });

    testWidgets('deep link without extra still works', (tester) async {
      _phone(tester);
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      final session = await _session(tester, backend);
      final hold = transport.hold = Completer<void>();
      await tester.pumpWidget(
        _app(
          TikumApi(backend: backend, live: transport),
          router: _router(session, const [], initial: '/session/$_id'),
        ),
      );
      await tester.pump();

      // Nothing to draw yet: the skeleton, and no cover Hero.
      expect(find.byType(TikumSessionSkeleton), findsOneWidget);
      expect(find.text(session.name), findsNothing);

      hold.complete();
      // The file-backed sample backend needs real async to answer.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(_spinner, findsNothing);
      expect(find.text(session.name), findsWidgets);
      expect(_tagsIn(tester, _detail), isEmpty);
    });

    testWidgets('reduced motion: no Hero, the route changes as usual', (
      tester,
    ) async {
      _phone(tester);
      final backend = fileBackedBackend();
      final session = await _session(tester, backend);
      final tag = sessionHeroTag('search', _id);
      await tester.pumpWidget(
        _app(
          TikumApi(backend: backend, live: _Transport(backend)),
          router: _router(session, [tag]),
          reduced: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(_tagsIn(tester, find.byType(BrowseSessionCard)), isEmpty);

      await tester.tap(find.byType(BrowseSessionCard));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SessionDetailScreen), findsOneWidget);
      expect(find.text(session.name), findsWidgets);
      expect(_tagsIn(tester, _detail), isEmpty);
    });
  });
}
