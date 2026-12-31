import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/format.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/features/sessions/my_sessions_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend; with [noPast] GET /me/sessions?scope=past
/// answers no sessions, with [overnight] only one, which started yesterday
/// and still runs.
class _Transport implements ApiTransport {
  _Transport(this._backend, {this.noPast = false, this.overnight = false});

  final SampleBackend _backend;
  final bool noPast;
  final bool overnight;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    if (path != '/me/sessions' || query?['scope'] != 'past') return answer;
    if (overnight) {
      final json = asJson(answer);
      return {
        ...json,
        'items': [
          {
            ...asItems(json).first,
            'name': 'Night Shift',
            'status': 'confirmed',
            'start_time': '2025-11-13T22:00:00+07:00',
            'end_time': '2025-11-14T22:00:00+07:00',
          },
        ],
        'next_cursor': null,
      };
    }
    if (!noPast) return answer;
    if (answer is List) return const <Object?>[];
    if (answer is Map<String, Object?>) {
      return {...answer, 'items': const <Object?>[], 'next_cursor': null};
    }
    return answer;
  }
}

Future<void> _pumpSessions(
  WidgetTester tester, {
  bool noPast = false,
  bool overnight = false,
  bool reduced = false,
}) async {
  if (reduced) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final backend = fileBackedBackend();
  await pumpTikumApp(
    tester,
    api: TikumApi(
      backend: backend,
      live: _Transport(backend, noPast: noPast, overnight: overnight),
    ),
  );
  await tester.tap(
    find.descendant(
      of: find.byType(TikumTabBar),
      matching: find.text('Sessions'),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(MySessionsScreen), findsOneWidget);
}

List<Session> _mine(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MySessionsScreen)))
        .read(mySessionsProvider)
        .value!;

bool _isPast(Session s) =>
    jakartaDay(s.startTime).isBefore(jakartaDay(tikumNow()));

/// The header of the first day from today on (the list's centre).
Finder _centerHeader(WidgetTester tester) => _header(
  relativeDayTitle(_mine(tester).firstWhere((s) => !_isPast(s)).startTime),
);

/// The header of the most recent day before today.
Finder _recentPastHeader(WidgetTester tester) =>
    _header(relativeDayTitle(_mine(tester).lastWhere(_isPast).startTime));

/// Not inside a find.descendant of the screen, which searches the whole app
/// again for each of its widgets and took most of this file's time.
Finder _header(String title) => find.widgetWithText(TikumDateHeader, title);

Finder get _pastPill =>
    find.descendant(of: find.byType(TikumTopBar), matching: find.text('Past'));

/// The list's own scroll view (the outermost under the screen).
Finder get _list => find
    .descendant(
      of: find.byType(MySessionsScreen),
      matching: find.byType(Scrollable),
    )
    .first;

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(_list).position;

double _y(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

double _listTop(WidgetTester tester) => tester.getTopLeft(_list).dy;

/// Samples [read] over 40 frames of 16 ms.
Future<List<double>> _sample(
  WidgetTester tester,
  double Function() read,
) async {
  final samples = <double>[];
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(read());
  }
  return samples;
}

void main() {
  testWidgets('a new ticket waits, feeds in and is consumed', (tester) async {
    await _pumpSessions(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MySessionsScreen)),
      listen: false,
    );
    final s = _mine(tester).firstWhere((s) => !_isPast(s));
    final list = _position(tester);
    final full = list.maxScrollExtent;
    container.read(newSessionProvider.notifier).remember(s.id);
    await tester.pump();
    final start = list.maxScrollExtent;
    expect(start, lessThan(full));
    await tester.pump(const Duration(milliseconds: 440));
    expect(list.maxScrollExtent, start);
    await tester.pump(const Duration(milliseconds: 220));
    expect(list.maxScrollExtent, inExclusiveRange(start, full));
    await tester.pumpAndSettle();
    expect(container.read(newSessionProvider), isNull);
    expect(list.maxScrollExtent, full);
  });

  testWidgets('reduced motion inserts the whole row at once', (tester) async {
    await _pumpSessions(tester, reduced: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MySessionsScreen)),
      listen: false,
    );
    final s = _mine(tester).firstWhere((s) => !_isPast(s));
    final full = _position(tester).maxScrollExtent;
    container.read(newSessionProvider.notifier).remember(s.id);
    await tester.pump();
    expect(_position(tester).maxScrollExtent, full);
    expect(container.read(newSessionProvider), isNull);
  });
  group('Sessions Past unfolds above Today', () {
    testWidgets('most recent past day becomes visible above Today after the '
        'scroll', (tester) async {
      await _pumpSessions(tester);
      final center = _centerHeader(tester);
      final before = _y(tester, center);
      expect(_position(tester).pixels, 0);

      await tester.tap(_pastPill);
      await tester.pump();
      final ys = await _sample(tester, () => _y(tester, center));
      await tester.pumpAndSettle();

      final recent = _recentPastHeader(tester);
      expect(recent, findsOneWidget);
      // The scroll goes up just enough: the most recent past day's top
      // meets the top of the list, Today moves down below it.
      expect(_position(tester).pixels, lessThan(0));
      expect(_y(tester, recent), lessThan(_y(tester, center)));
      expect(
        _y(tester, recent),
        moreOrLessEquals(_listTop(tester), epsilon: 0.5),
      );
      // It scrolled (a frame part-way), rather than jumping.
      final end = _y(tester, center);
      expect(end, greaterThan(before));
      expect(ys.any((y) => y > before + 1 && y < end - 1), isTrue);
    });

    testWidgets('Past off returns to Today', (tester) async {
      await _pumpSessions(tester);
      final center = _centerHeader(tester);
      final before = _y(tester, center);

      await tester.tap(_pastPill);
      await tester.pumpAndSettle();
      final unfolded = _y(tester, center);
      expect(unfolded, greaterThan(before));

      await tester.tap(_pastPill);
      await tester.pump();
      // The past days stay while the list scrolls back.
      expect(_recentPastHeader(tester), findsOneWidget);
      final ys = await _sample(tester, () => _y(tester, center));
      await tester.pumpAndSettle();

      expect(_y(tester, center), moreOrLessEquals(before, epsilon: 0.5));
      expect(_position(tester).pixels, 0);
      expect(_recentPastHeader(tester), findsNothing);
      expect(ys.any((y) => y < unfolded - 1 && y > before + 1), isTrue);
    });

    testWidgets('a session still running since yesterday is under Today', (
      tester,
    ) async {
      await _pumpSessions(tester, overnight: true);
      final row = find.text('Night Shift');
      expect(row, findsOneWidget);
      expect(_header('Today'), findsOneWidget);
      expect(_y(tester, row), greaterThan(_y(tester, _header('Today'))));
      expect(_pastPill, findsNothing);
    });

    testWidgets('no past sessions hides the pill', (tester) async {
      await _pumpSessions(tester, noPast: true);
      expect(_mine(tester).where(_isPast), isEmpty);
      expect(_pastPill, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced motion: the list jumps', (tester) async {
      await _pumpSessions(tester, reduced: true);
      final center = _centerHeader(tester);
      final before = _y(tester, center);

      await tester.tap(_pastPill);
      await tester.pump();
      // The jump lands on the frame after the past days are laid out.
      await tester.pump();
      final jumped = _position(tester).pixels;
      expect(jumped, lessThan(0));
      await tester.pumpAndSettle();
      expect(_position(tester).pixels, jumped);
      expect(_y(tester, center), greaterThan(before));

      await tester.tap(_pastPill);
      await tester.pump();
      expect(_position(tester).pixels, 0);
      expect(_y(tester, center), moreOrLessEquals(before, epsilon: 0.5));
      await tester.pump();
      expect(_recentPastHeader(tester), findsNothing);
    });
  });
}
