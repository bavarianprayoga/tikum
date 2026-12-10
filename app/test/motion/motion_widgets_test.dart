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

double _height(WidgetTester tester) =>
    tester.getSize(find.byType(TikumCollapsible)).height;

/// The rendered opacity of the fade-in for [text].
double _fadeOpacity(WidgetTester tester, String text) => tester
    .widget<Opacity>(
      find.ancestor(of: find.text(text), matching: find.byType(Opacity)).first,
    )
    .opacity;

void main() {
  group('TikumCollapsible', () {
    testWidgets('collapses to zero height and back', (tester) async {
      await _pump(tester, _collapsible(false));
      expect(_height(tester), 100);

      await _pump(tester, _collapsible(true));
      await tester.pump(const Duration(milliseconds: 80));
      expect(_height(tester), greaterThan(0));
      expect(_height(tester), lessThan(100));
      await tester.pumpAndSettle();
      expect(_height(tester), 0);

      await _pump(tester, _collapsible(false));
      await tester.pump(const Duration(milliseconds: 80));
      expect(_height(tester), greaterThan(0));
      expect(_height(tester), lessThan(100));
      await tester.pumpAndSettle();
      expect(_height(tester), 100);
    });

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

    testWidgets('reduced motion: final height after one pump', (tester) async {
      await _pump(tester, _collapsible(false), reduced: true);
      await _pump(tester, _collapsible(true), reduced: true);
      await tester.pump();
      expect(_height(tester), 0);

      await _pump(tester, _collapsible(false), reduced: true);
      await tester.pump();
      expect(_height(tester), 100);
    });
  });

  group('TikumCountTicker', () {
    testWidgets('shows both values mid-change and only the new one after', (
      tester,
    ) async {
      await _pump(tester, const TikumCountTicker('3 going'));
      expect(find.text('3 going'), findsOneWidget);

      await _pump(tester, const TikumCountTicker('4 going'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('3 going'), findsOneWidget);
      expect(find.text('4 going'), findsOneWidget);

      // The new value comes from below, the old one leaves upwards.
      final newTop = tester.getTopLeft(find.text('4 going')).dy;
      final oldTop = tester.getTopLeft(find.text('3 going')).dy;
      expect(newTop, greaterThan(oldTop));

      await tester.pumpAndSettle();
      expect(find.text('3 going'), findsNothing);
      expect(find.text('4 going'), findsOneWidget);
    });

    testWidgets('reduced motion: only the new value after one pump', (
      tester,
    ) async {
      await _pump(tester, const TikumCountTicker('3 going'), reduced: true);
      await _pump(tester, const TikumCountTicker('4 going'), reduced: true);
      await tester.pump();
      expect(find.text('3 going'), findsNothing);
      expect(find.text('4 going'), findsOneWidget);
    });
  });

  group('TikumStaggeredFadeIn', () {
    testWidgets('fades in once', (tester) async {
      const tree = TikumStaggeredFadeIn(
        key: ValueKey('row'),
        index: 0,
        child: Text('Row'),
      );
      await _pump(tester, tree);
      expect(_fadeOpacity(tester, 'Row'), 0);

      await tester.pump(const Duration(milliseconds: 100));
      final mid = _fadeOpacity(tester, 'Row');
      expect(mid, greaterThan(0));
      expect(mid, lessThan(1));

      await tester.pumpAndSettle();
      expect(_fadeOpacity(tester, 'Row'), 1);

      // A rebuild with the same key doesn't replay.
      await _pump(tester, tree);
      await tester.pump();
      expect(_fadeOpacity(tester, 'Row'), 1);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('stagger caps at index 4', (tester) async {
      await _pump(
        tester,
        const TikumStaggeredFadeIn(index: 9, child: Text('Late')),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(_fadeOpacity(tester, 'Late'), 0);

      await tester.pump(const Duration(milliseconds: 60));
      expect(_fadeOpacity(tester, 'Late'), greaterThan(0));

      await tester.pumpAndSettle();
      expect(_fadeOpacity(tester, 'Late'), 1);
    });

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
