import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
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
              alignment: Alignment.topLeft,
              child: SizedBox(width: 360, child: child),
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _collapsible(bool collapsed, {VoidCallback? onTap}) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    TikumCollapsible(
      collapsed: collapsed,
      child: SizedBox(
        height: 100,
        child: TextButton(onPressed: onTap, child: const Text('Inner')),
      ),
    ),
  ],
);

/// The rendered opacity of the fade-in for [text].
double _fadeOpacity(WidgetTester tester, String text) => tester
    .widget<Opacity>(
      find.ancestor(of: find.text(text), matching: find.byType(Opacity)).first,
    )
    .opacity;

void main() {
  group('TikumCollapsible', () {
    testWidgets('collapsed child is excluded from semantics and hit testing', (
      tester,
    ) async {
      var taps = 0;
      await _pump(tester, _collapsible(false, onTap: () => taps++));
      expect(find.bySemanticsLabel('Inner'), findsOneWidget);

      await _pump(tester, _collapsible(true, onTap: () => taps++));
      // Mid-collapse: already ignores taps.
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(
        find.text('Inner', skipOffstage: false),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(taps, 0);
      expect(find.semantics.byLabel('Inner'), findsNothing);
      expect(find.text('Inner', skipOffstage: false), findsOneWidget);
    });
  });

  group('TikumStaggeredFadeIn', () {
    testWidgets('reduced motion: visible after one pump', (tester) async {
      await _pump(
        tester,
        const TikumStaggeredFadeIn(index: 2, child: Text('Row')),
        reduced: true,
      );
      await tester.pump();
      expect(_fadeOpacity(tester, 'Row'), 1);
    });
  });
}
