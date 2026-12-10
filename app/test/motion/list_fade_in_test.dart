import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart' show TikumTabBar;
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/discover/discover_screen.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/features/sessions/my_sessions_screen.dart';
import 'package:tikum/main.dart';

import '../test_app.dart';

/// Answers from the sample backend and counts the GETs per path.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final paths = <String>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (method == 'GET') paths.add(path);
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// The signed-in app on Home, pumped until Home's list is built (not
/// settled, so the first-load fade is still running).
Future<_Transport> _pump(WidgetTester tester, {bool reduced = false}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  if (reduced) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(signedIn: true)),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await _pumpUntilFound(tester, _fades(HomeScreen));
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

/// Opacity of each fade under [screen], by its index.
Map<int, double> _opacities(Type screen) => {
  for (final e in _fades(screen).evaluate())
    (e.widget as TikumStaggeredFadeIn).index: _opacity(e),
};

/// Samples [_opacities] over [frames] frames of 16 ms.
Future<List<Map<int, double>>> _sample(
  WidgetTester tester,
  Type screen, {
  int frames = 40,
}) async {
  final samples = <Map<int, double>>[];
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(_opacities(screen));
  }
  return samples;
}

Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(TikumTabBar), matching: find.text(label)),
  );
  // The tab switch starts on the next frame.
  await tester.pump();
}

/// The fade staggers: the first child is part-way while a later one has
/// not started, and everything ends whole.
void _expectStaggered(List<Map<int, double>> samples) {
  expect(
    samples.any((s) {
      final first = s[0];
      if (first == null || s.length < 2) return false;
      final lastIndex = s.keys.reduce((a, b) => a > b ? a : b);
      return first > 0 && first < 1 && s[lastIndex]! < first;
    }),
    isTrue,
    reason: 'a later child should trail the first one',
  );
  expect(samples.last.values.every((o) => o == 1), isTrue);
}

void main() {
  group('Lists fade in on first load', () {
    testWidgets('first load staggers the first five', (tester) async {
      await _pump(tester);

      // At most the first five are wrapped, in order, with no gaps.
      final indexes = [
        for (final w in tester.widgetList<TikumStaggeredFadeIn>(
          _fades(HomeScreen),
        ))
          w.index,
      ]..sort();
      expect(indexes.length, inInclusiveRange(2, FirstLoadFadeIn.count));
      expect(indexes, List.generate(indexes.length, (i) => i));
      // The fade starts at 0, so the children are not yet whole.
      final first = tester.widget<TweenAnimationBuilder<double>>(
        find
            .descendant(
              of: _fades(HomeScreen).first,
              matching: find.byType(TweenAnimationBuilder<double>),
            )
            .first,
      );
      expect(first.tween.begin, 0);
      expect(first.tween.end, 1);

      _expectStaggered(await _sample(tester, HomeScreen));
      await tester.pumpAndSettle();
      expect(_opacities(HomeScreen).values.every((o) => o == 1), isTrue);
    });

    testWidgets('Sessions and Discover stagger on their first open', (
      tester,
    ) async {
      await _pump(tester);
      await tester.pumpAndSettle();

      await _openTab(tester, 'Sessions');
      await _pumpUntilFound(tester, _fades(MySessionsScreen));
      _expectStaggered(await _sample(tester, MySessionsScreen));
      await tester.pumpAndSettle();

      await _openTab(tester, 'Discover');
      await _pumpUntilFound(tester, _fades(DiscoverScreen));
      _expectStaggered(await _sample(tester, DiscoverScreen));
      await tester.pumpAndSettle();
    });

    testWidgets('refresh does not replay', (tester) async {
      final transport = await _pump(tester);
      await tester.pumpAndSettle();
      final loads = transport.paths.where((p) => p == '/home').length;

      await tester.fling(
        find
            .descendant(
              of: find.byType(HomeScreen),
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, 500),
        1000,
      );
      final samples = await _sample(tester, HomeScreen, frames: 60);
      await tester.pumpAndSettle();

      expect(transport.paths.where((p) => p == '/home').length, loads + 1);
      for (final s in samples) {
        expect(s.values.every((o) => o == 1), isTrue);
      }
      expect(_opacities(HomeScreen).values.every((o) => o == 1), isTrue);
    });

    testWidgets('returning to a tab does not replay', (tester) async {
      await _pump(tester);
      await tester.pumpAndSettle();
      await _openTab(tester, 'Discover');
      await tester.pumpAndSettle();
      await _openTab(tester, 'Home');
      await tester.pumpAndSettle();

      await _openTab(tester, 'Discover');
      final samples = await _sample(tester, DiscoverScreen, frames: 30);
      for (final s in samples) {
        expect(s.values.every((o) => o == 1), isTrue);
      }
    });

    testWidgets('reduced motion shows everything at once', (tester) async {
      await _pump(tester, reduced: true);

      // Whole on the frame the list first appears, and stays so.
      expect(_opacities(HomeScreen).values.every((o) => o == 1), isTrue);
      final samples = await _sample(tester, HomeScreen, frames: 10);
      for (final s in samples) {
        expect(s.values.every((o) => o == 1), isTrue);
      }
    });
  });
}
