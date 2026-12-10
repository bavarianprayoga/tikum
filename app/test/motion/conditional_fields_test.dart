import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';
import 'package:tikum/features/sessions/create_widgets.dart';
import 'package:tikum/features/sessions/edit_session_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) => _backend.handle(method, path, query: query, body: body);
}

Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (context, state) => screen)],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: _Transport(backend)),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(signedIn: true)),
        ),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

/// The fold around [content]; the element outlives the content.
Element _foldOf(Finder content) => find
    .ancestor(of: content, matching: find.byType(TikumCollapsible))
    .first
    .evaluate()
    .single;

double _height(Element fold) => (fold.renderObject! as RenderBox).size.height;

/// [fold]'s height over 40 frames of 16 ms.
Future<List<double>> _sampleHeights(WidgetTester tester, Element fold) async {
  final samples = <double>[];
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(_height(fold));
  }
  return samples;
}

/// Frames spent strictly between folded and [full].
int _between(List<double> heights, double full) =>
    heights.where((h) => h > 0.5 && h < full - 0.5).length;

Future<void> _tapText(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
}

Finder _editable(Finder field) =>
    find.descendant(of: field, matching: find.byType(EditableText));

void main() {
  group('Fields that come and go', () {
    testWidgets('paid fields grow in and shrink out', (tester) async {
      await _pump(tester, const CreateSessionScreen());
      final price = find.text('Price per person *');
      expect(price, findsNothing);

      await _tapText(tester, 'Per person');
      await tester.pump();
      final fold = _foldOf(price);
      final grow = await _sampleHeights(tester, fold);
      await tester.pumpAndSettle();
      final full = _height(fold);
      expect(full, greaterThan(20));
      expect(grow.first, lessThan(full - 0.5));
      expect(_between(grow, full), greaterThan(0));

      await _tapText(tester, 'Free');
      await tester.pump();
      // Leaving is faster than arriving (70% of medium, exit curve).
      final fold2 = tester.widget<TweenAnimationBuilder<double>>(
        find
            .descendant(
              of: find.byElementPredicate((e) => identical(e, fold)),
              matching: find.byType(TweenAnimationBuilder<double>),
            )
            .first,
      );
      expect(fold2.duration, const Duration(milliseconds: 175));
      final shrink = await _sampleHeights(tester, fold);
      expect(_between(shrink, full), greaterThan(0));
      await tester.pumpAndSettle();
      expect(price, findsNothing);
      expect(_height(fold), lessThan(0.5));
    });

    testWidgets('Activity field appears for Others', (tester) async {
      await _pump(tester, const CreateSessionScreen());
      final activity = find.text('Activity');
      expect(activity, findsNothing);

      final category = find.widgetWithText(SessionPickerField, 'Category *');
      await tester.ensureVisible(category);
      await tester.pumpAndSettle();
      await tester.tap(category);
      await tester.pumpAndSettle();
      await _tapText(tester, 'Others');
      await tester.pump();
      final fold = _foldOf(activity);
      final grow = await _sampleHeights(tester, fold);
      await tester.pumpAndSettle();

      final full = _height(fold);
      expect(full, greaterThan(20));
      expect(_between(grow, full), greaterThan(0));
      expect(activity, findsOneWidget);
    });

    testWidgets('split callout text updates without replaying the animation', (
      tester,
    ) async {
      await _pump(tester, const CreateSessionScreen());
      await _tapText(tester, 'Split total');
      await tester.pumpAndSettle();

      final total = _editable(
        find.widgetWithText(TikumTextField, 'Total cost *'),
      );
      await tester.ensureVisible(total);
      await tester.pumpAndSettle();
      await tester.enterText(total, '400000');
      await tester.pumpAndSettle();

      final range = find.textContaining(' per person');
      expect(range, findsOneWidget);
      final before = tester.widget<Text>(range).data;
      final fold = _foldOf(range);
      final full = _height(fold);
      expect(full, greaterThan(20));

      await tester.enterText(total, '800000');
      await tester.pump();
      // The new range shows at once.
      expect(tester.widget<Text>(range).data, isNot(before));
      final heights = await _sampleHeights(tester, fold);
      expect(heights.every((h) => (h - full).abs() < 0.5), isTrue);
      final opacity = tester.widget<AnimatedOpacity>(
        find
            .descendant(
              of: find
                  .ancestor(of: range, matching: find.byType(TikumCollapsible))
                  .first,
              matching: find.byType(AnimatedOpacity),
            )
            .first,
      );
      expect(opacity.opacity, 1);
    });

    testWidgets('new-session line grows in when a change triggers it', (
      tester,
    ) async {
      await _pump(tester, const EditSessionScreen(sessionId: 's1'));
      final line = find.text('This change creates a new session');
      expect(line, findsNothing);

      final min = find.widgetWithText(TikumTextField, 'Min participants');
      final current = int.parse(
        tester.widget<TikumTextField>(min).controller!.text.trim(),
      );
      await tester.ensureVisible(min);
      await tester.pumpAndSettle();
      // A higher minimum needs a new session.
      await tester.enterText(_editable(min), '${current + 1}');
      await tester.pump();
      expect(line, findsOneWidget);
      final fold = _foldOf(line);
      final grow = await _sampleHeights(tester, fold);
      await tester.pumpAndSettle();

      final full = _height(fold);
      expect(full, greaterThan(5));
      expect(grow.first, lessThan(full - 0.5));
      expect(_between(grow, full), greaterThan(0));

      final dark = Theme.of(tester.element(line)).brightness == Brightness.dark;
      expect(
        tester.widget<Text>(line).style!.color,
        dark ? newSessionTintDark : TikumColors.accent,
      );
    });
  });
}
