import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';

Future<void> _pump(
  WidgetTester tester, {
  VoidCallback? onPressed,
  bool busy = false,
  TikumButtonSize size = TikumButtonSize.large,
  bool expand = true,
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: Align(
                  child: TikumButton(
                    label: 'Join session',
                    onPressed: onPressed,
                    busy: busy,
                    size: size,
                    expand: expand,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _inButton(Finder f) =>
    find.descendant(of: find.byType(TikumButton), matching: f);

/// The button's own Material (fill and ink).
Finder _material() => _inButton(find.byType(Material));

/// Opacity widgets of the button that sit above its Material, i.e. the ones
/// that dim the whole button.
Finder _dimmers<T extends Widget>() =>
    find.ancestor(of: _material(), matching: _inButton(find.byType(T)));

/// The rendered opacity of the AnimatedOpacity found by [animated].
double _fade(WidgetTester tester, Finder animated) => tester
    .widget<FadeTransition>(
      find
          .descendant(of: animated, matching: find.byType(FadeTransition))
          .first,
    )
    .opacity
    .value;

void main() {
  testWidgets('busy shows a spinner and keeps size', (tester) async {
    await _pump(tester, onPressed: () {});
    final idle = tester.getSize(find.byType(TikumButton));
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await _pump(tester, onPressed: () {}, busy: true);
    await tester.pump();

    expect(tester.getSize(find.byType(TikumButton)), idle);
    expect(_inButton(find.byType(CircularProgressIndicator)), findsOneWidget);
    expect(
      tester.getSize(_inButton(find.byType(CircularProgressIndicator))),
      const Size(18, 18),
    );
  });

  testWidgets('small, not expanded: busy keeps size', (tester) async {
    await _pump(
      tester,
      onPressed: () {},
      size: TikumButtonSize.small,
      expand: false,
    );
    final idle = tester.getSize(find.byType(TikumButton));

    await _pump(
      tester,
      onPressed: () {},
      size: TikumButtonSize.small,
      expand: false,
      busy: true,
    );
    await tester.pump();

    expect(tester.getSize(find.byType(TikumButton)), idle);
    expect(tester.takeException(), isNull);
  });

  testWidgets('busy ignores taps', (tester) async {
    var taps = 0;
    await _pump(tester, onPressed: () => taps++, busy: true);

    await tester.tap(find.byType(TikumButton));
    await tester.pump();
    expect(taps, 0);

    await _pump(tester, onPressed: () => taps++);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TikumButton));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('busy is not dimmed; disabled still is', (tester) async {
    await _pump(tester, onPressed: null, busy: true);
    await tester.pump(const Duration(milliseconds: 300));

    expect(_dimmers<Opacity>(), findsNothing);
    for (final w in tester.widgetList<AnimatedOpacity>(
      _dimmers<AnimatedOpacity>(),
    )) {
      expect(w.opacity, 1);
    }

    await _pump(tester, onPressed: null);
    await tester.pumpAndSettle();
    final dim = tester.widget<AnimatedOpacity>(
      _dimmers<AnimatedOpacity>().first,
    );
    expect(dim.opacity, 0.4);
  });

  testWidgets('busy semantics: disabled and "Loading"', (tester) async {
    await _pump(tester, onPressed: () {}, busy: true);
    expect(
      _inButton(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.button == true &&
              w.properties.enabled == false &&
              w.properties.value == 'Loading',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('disabled opacity animates', (tester) async {
    await _pump(tester, onPressed: () {});
    await tester.pumpAndSettle();

    await _pump(tester, onPressed: null);
    final dimmer = _dimmers<AnimatedOpacity>().first;
    expect(tester.widget<AnimatedOpacity>(dimmer).duration, TikumMotion.short);

    await tester.pump(const Duration(milliseconds: 75));
    final mid = _fade(tester, dimmer);
    expect(mid, greaterThan(0.4));
    expect(mid, lessThan(1));

    await tester.pumpAndSettle();
    expect(_fade(tester, dimmer), closeTo(0.4, 0.001));
  });

  testWidgets('text scale 1.3, small busy button, no overflow', (tester) async {
    await _pump(
      tester,
      onPressed: () {},
      size: TikumButtonSize.small,
      expand: false,
      busy: true,
      textScale: 1.3,
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });
}
