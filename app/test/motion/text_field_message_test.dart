import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';

Future<void> _pump(
  WidgetTester tester, {
  String? errorText,
  String? helperText,
  bool reduced = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 360,
                child: TikumTextField(
                  label: 'Title',
                  hint: 'Name your session',
                  errorText: errorText,
                  helperText: helperText,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

double _height(WidgetTester tester) =>
    tester.getSize(find.byType(TikumTextField)).height;

void main() {
  testWidgets('error folds away', (tester) async {
    await _pump(tester);
    final bare = _height(tester);
    await _pump(tester, errorText: 'Add a title');
    await tester.pumpAndSettle();

    await _pump(tester);
    await tester.pumpAndSettle();
    expect(find.text('Add a title'), findsNothing);
    expect(_height(tester), bare);
  });

  testWidgets('error is still announced', (tester) async {
    await _pump(tester, errorText: 'Add a title');
    await tester.pumpAndSettle();

    expect(
      find.ancestor(
        of: find.text('Add a title'),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.liveRegion == true,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('reduced motion: final height after one pump', (tester) async {
    await _pump(tester, errorText: 'Add a title', reduced: true);
    await tester.pumpAndSettle();
    final settled = _height(tester);

    await _pump(tester, reduced: true);
    await tester.pumpAndSettle();
    final bare = _height(tester);
    expect(bare, lessThan(settled));

    await _pump(tester, errorText: 'Add a title', reduced: true);
    expect(_height(tester), settled);
    expect(tester.takeException(), isNull);
  });
}
