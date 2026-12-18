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
    /// The ticker's rolling digit places (one [ClipRect] each).
    final places = find.descendant(
      of: find.byType(TikumCountTicker),
      matching: find.byType(ClipRect),
    );

    testWidgets('only the changed digit rolls, up when the count grows', (
      tester,
    ) async {
      await _pump(tester, const TikumCountTicker('18/20'));
      expect(find.text('18/20'), findsOneWidget);
      expect(places, findsNothing);

      await _pump(tester, const TikumCountTicker('19/20'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(places, findsOneWidget);
      // The ones digit rolls: the old one leaves upwards, the new one comes
      // in from below.
      expect(find.text('8'), findsOneWidget);
      expect(find.text('9'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('9')).dy,
        greaterThan(tester.getTopLeft(find.text('8')).dy),
      );
      // The tens digit, "/" and "20" hold still, in the text around it.
      expect(find.text('1'), findsNothing);
      expect(find.text('2'), findsNothing);
      expect(find.textContaining('/20'), findsOneWidget);
      // A screen reader hears the new count whole.
      expect(find.bySemanticsLabel('19/20'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(places, findsNothing);
      expect(find.text('8'), findsNothing);
      expect(find.text('19/20'), findsOneWidget);
    });

    testWidgets('rolls down when the count shrinks', (tester) async {
      await _pump(tester, const TikumCountTicker('3 unread'));
      await _pump(tester, const TikumCountTicker('2 unread'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(places, findsOneWidget);
      // The new digit comes in from above, the old one leaves downwards.
      expect(
        tester.getTopLeft(find.text('2')).dy,
        lessThan(tester.getTopLeft(find.text('3')).dy),
      );
      expect(find.textContaining(' unread'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('2 unread'), findsOneWidget);
    });

    testWidgets('a count that gains a digit widens as it rolls', (
      tester,
    ) async {
      double width() => tester.getSize(find.byType(TikumCountTicker)).width;
      await _pump(tester, const Row(children: [TikumCountTicker('9')]));
      final before = width();

      await _pump(tester, const Row(children: [TikumCountTicker('10')]));
      await tester.pump(const Duration(milliseconds: 60));
      // The new tens digit rolls in from nothing; 9 rolls on to 0.
      expect(places, findsNWidgets(2));
      expect(find.text('1'), findsOneWidget);
      expect(find.text('9'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      final mid = width();

      await tester.pumpAndSettle();
      final after = width();
      expect(after, greaterThan(before));
      expect(mid, greaterThan(before));
      expect(mid, lessThan(after));
      expect(find.text('10'), findsOneWidget);
    });

    testWidgets('digits are tabular', (tester) async {
      await _pump(tester, const TikumCountTicker('3 going'));
      final style = tester.widget<Text>(find.text('3 going')).style!;
      expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
    });

    testWidgets('a different count of numbers switches at once', (
      tester,
    ) async {
      await _pump(tester, const TikumCountTicker('3 spots left'));
      await _pump(tester, const TikumCountTicker('No spots left.'));
      await tester.pump();
      expect(places, findsNothing);
      expect(find.text('No spots left.'), findsOneWidget);
    });

    testWidgets('reduced motion: no slide, only the new value after one '
        'pump', (tester) async {
      await _pump(tester, const TikumCountTicker('3 going'), reduced: true);
      await _pump(tester, const TikumCountTicker('4 going'), reduced: true);
      await tester.pump();
      expect(places, findsNothing);
      expect(find.text('3'), findsNothing);
      expect(find.text('3 going'), findsNothing);
      expect(find.text('4 going'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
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
