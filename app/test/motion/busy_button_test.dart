import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

void main() {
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
