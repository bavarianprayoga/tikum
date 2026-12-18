import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/models/models.dart' show ChatRoom;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/features/chats/inbox_screen.dart';
import 'package:tikum/features/notifications/notifications_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend, counts the GETs per path, and leaves
/// the chat [drop] out of GET /chats.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final paths = <String>[];
  String? drop;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET') paths.add(path);
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    final drop = this.drop;
    if (drop == null || method != 'GET' || path != '/chats') return answer;
    List<Json> keep(Object? list) => [
      for (final c in asJsonList(list))
        if (c['id'] != drop) c,
    ];
    if (answer is List) return keep(answer);
    if (answer is Map<String, Object?> && answer['items'] is List) {
      return {...answer, 'items': keep(answer['items'])};
    }
    return answer;
  }
}

/// [location] in a small router, pumped until its first rows mount (not
/// settled, so their first-load fade is still running).
Future<_Transport> _pump(
  WidgetTester tester, {
  String location = '/inbox',
  bool reduced = false,
}) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/inbox',
        builder: (context, state) => const Scaffold(body: InboxScreen()),
      ),
      GoRoute(
        path: '/notifications',
        builder: (context, state) => const NotificationsScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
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
  return transport;
}

/// The first-load fades under the screen of type [screen].
Finder _fades(Type screen) => find.descendant(
  of: find.byType(screen),
  matching: find.byType(TikumStaggeredFadeIn),
);

/// Pumps 16 ms frames until [finder] finds something (at most 60).
Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(finder, findsWidgets);
}

/// The fade's own opacity (the first [Opacity] under it).
double _opacity(Element fade) {
  double? found;
  void visit(Element e) {
    if (found != null) return;
    final w = e.widget;
    if (w is Opacity) {
      found = w.opacity;
      return;
    }
    e.visitChildren(visit);
  }

  fade.visitChildren(visit);
  return found!;
}

/// (index, opacity) of every fade under [screen], in tree order.
List<(int, double)> _opacities(Type screen) => [
  for (final e in _fades(screen).evaluate())
    ((e.widget as TikumStaggeredFadeIn).index, _opacity(e)),
];

/// Samples [_opacities] over [frames] frames of 16 ms.
Future<List<List<(int, double)>>> _sample(
  WidgetTester tester,
  Type screen, {
  int frames = 40,
}) async {
  final samples = <List<(int, double)>>[];
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(_opacities(screen));
  }
  return samples;
}

/// The fade staggers top down: while a first row is part-way a later one
/// trails it, and everything ends whole.
void _expectStaggered(List<List<(int, double)>> samples) {
  expect(
    samples.any((s) {
      for (final (index, first) in s) {
        if (index != 0 || first <= 0 || first >= 1) continue;
        if (s.any((f) => f.$1 > 0 && f.$2 < first)) return true;
      }
      return false;
    }),
    isTrue,
    reason: 'a later row should trail the first one',
  );
  expect(samples.last.every((f) => f.$2 == 1), isTrue);
}

void _expectWhole(List<List<(int, double)>> samples) {
  for (final s in samples) {
    expect(s.every((f) => f.$2 == 1), isTrue);
  }
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(InboxScreen)));

/// The active chats in the order the Inbox shows them.
List<ChatRoom> _active(WidgetTester tester) => [
  for (final c in _container(tester).read(chatsProvider).value!)
    if (!c.inArchivedSection) c,
];

Finder _row(String id) => find.byKey(ValueKey('chat-$id'));

void main() {
  group('Inbox rows fade in on the first load only', () {
    testWidgets('the first load staggers the rows top down', (tester) async {
      await _pump(tester);
      await _pumpUntilFound(tester, _fades(InboxScreen));
      // More rows than five: the stagger caps, every row on the first
      // screen fades.
      expect(_fades(InboxScreen).evaluate().length, greaterThan(5));

      _expectStaggered(await _sample(tester, InboxScreen));
      await tester.pumpAndSettle();
      expect(_opacities(InboxScreen).every((f) => f.$2 == 1), isTrue);
    });

    testWidgets('pull to refresh does not replay', (tester) async {
      final transport = await _pump(tester);
      await tester.pumpAndSettle();
      final loads = transport.paths.where((p) => p == '/chats').length;
      final fades = _fades(InboxScreen).evaluate().length;

      await tester.fling(
        find
            .descendant(
              of: find.byType(InboxScreen),
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, 500),
        1000,
      );
      final samples = await _sample(tester, InboxScreen, frames: 60);
      await tester.pumpAndSettle();

      expect(
        transport.paths.where((p) => p == '/chats').length,
        greaterThan(loads),
      );
      _expectWhole(samples);
      expect(_fades(InboxScreen).evaluate().length, fades);
    });

    testWidgets('a chat that arrives later grows in, without the fade', (
      tester,
    ) async {
      final transport = await _pump(tester);
      await tester.pumpAndSettle();
      final target = _active(tester)[1].id;
      expect(
        find.ancestor(
          of: _row(target),
          matching: find.byType(TikumStaggeredFadeIn),
        ),
        findsOneWidget,
      );

      // It leaves the list, then comes back as a new row.
      transport.drop = target;
      _container(tester).invalidate(chatsProvider);
      await tester.pumpAndSettle();
      expect(_row(target), findsNothing);
      transport.drop = null;
      _container(tester).invalidate(chatsProvider);
      await _pumpUntilFound(tester, _row(target));

      // One entrance: it grows (TikumAnimatedColumn) and doesn't fade.
      expect(
        find.ancestor(
          of: _row(target),
          matching: find.byType(TikumStaggeredFadeIn),
        ),
        findsNothing,
      );
      final fold = find
          .ancestor(of: _row(target), matching: find.byType(TikumCollapsible))
          .first;
      final full = tester.getSize(_row(target)).height;
      final heights = <double>[];
      for (var i = 0; i < 30; i++) {
        heights.add(tester.getSize(fold).height);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(heights.any((h) => h > 0 && h < full), isTrue);
      _expectWhole([_opacities(InboxScreen)]);
      await tester.pumpAndSettle();
    });

    testWidgets('Friends fades in on its first open; Messages does not '
        'replay on the way back', (tester) async {
      await _pump(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Friends'));
      await tester.pump();
      _expectStaggered(await _sample(tester, InboxScreen, frames: 50));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Messages'));
      await tester.pump();
      _expectWhole(await _sample(tester, InboxScreen, frames: 30));
      await tester.pumpAndSettle();
    });

    testWidgets('reduced motion shows the rows at once', (tester) async {
      await _pump(tester, reduced: true);
      await _pumpUntilFound(tester, _fades(InboxScreen));

      _expectWhole([_opacities(InboxScreen)]);
      _expectWhole(await _sample(tester, InboxScreen, frames: 10));
    });
  });

  testWidgets('Notifications: the first load staggers, a refresh does not', (
    tester,
  ) async {
    await _pump(tester, location: '/notifications');
    await _pumpUntilFound(tester, _fades(NotificationsScreen));
    _expectStaggered(await _sample(tester, NotificationsScreen));
    await tester.pumpAndSettle();

    await tester.fling(
      find
          .descendant(
            of: find.byType(NotificationsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
      const Offset(0, 500),
      1000,
    );
    _expectWhole(await _sample(tester, NotificationsScreen, frames: 60));
    await tester.pumpAndSettle();
  });
}
