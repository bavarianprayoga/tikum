import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/features/discover/category_screen.dart';
import 'package:tikum/features/discover/discover_screen.dart';
import 'package:tikum/features/home/home_screen.dart';

import '../test_app.dart';

Future<void> _pumpTabBar(WidgetTester tester, int index) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Scaffold(
        bottomNavigationBar: TikumTabBar(currentIndex: index, onTap: (_) {}),
      ),
    ),
  );
}

/// Active tab colour in dark mode (audit B12: light purple for contrast).
final _activeDark = TikumPalette.light.accentOnInk;

/// The accent indicator under the current tab.
Rect _indicator(WidgetTester tester) => tester.getRect(
  find
      .descendant(
        of: find.descendant(
          of: find.byType(TikumTabBar),
          matching: find.byType(AnimatedPositioned),
        ),
        matching: find.byType(DecoratedBox),
      )
      .first,
);

/// Left edge of the indicator when it sits under tab [index].
double _leftUnder(WidgetTester tester, int index) {
  final bar = tester.getRect(find.byType(TikumTabBar));
  final tabWidth = bar.width / 5;
  return bar.left + tabWidth * index + (tabWidth - 56) / 2;
}

Color? _labelColor(WidgetTester tester, String label) => tester
    .widget<Text>(
      find.descendant(of: find.byType(TikumTabBar), matching: find.text(label)),
    )
    .style
    ?.color;

Finder _inTabBar(String label) =>
    find.descendant(of: find.byType(TikumTabBar), matching: find.text(label));

/// Home's vertical list.
Finder _homeList() => find
    .descendant(
      of: find.byType(HomeScreen),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

/// The rendered opacity of shell branch [index].
double _branchOpacity(WidgetTester tester, int index) => tester
    .widget<FadeTransition>(
      find
          .descendant(
            of: find.byKey(
              ValueKey('shell-branch-$index'),
              skipOffstage: false,
            ),
            matching: find.byType(FadeTransition, skipOffstage: false),
            skipOffstage: false,
          )
          .first,
    )
    .opacity
    .value;

void main() {
  testWidgets('indicator slides to the new tab', (tester) async {
    await _pumpTabBar(tester, 0);
    expect(_indicator(tester).left, closeTo(_leftUnder(tester, 0), 0.5));

    await _pumpTabBar(tester, 3);
    await tester.pump(const Duration(milliseconds: 100));
    final mid = _indicator(tester).left;
    expect(mid, greaterThan(_leftUnder(tester, 0) + 1));
    expect(mid, lessThan(_leftUnder(tester, 3) - 1));

    await tester.pumpAndSettle();
    expect(_indicator(tester).left, closeTo(_leftUnder(tester, 3), 0.5));
  });

  testWidgets('indicator retargets on a second switch', (tester) async {
    await _pumpTabBar(tester, 0);
    await _pumpTabBar(tester, 3);
    await tester.pump(const Duration(milliseconds: 50));
    await _pumpTabBar(tester, 1);
    await tester.pumpAndSettle();

    expect(_indicator(tester).left, closeTo(_leftUnder(tester, 1), 0.5));
  });

  testWidgets('active colour tweens', (tester) async {
    await _pumpTabBar(tester, 0);
    final inactive = TikumPalette.dark.inkMuted;
    expect(_labelColor(tester, 'Social'), inactive);

    await _pumpTabBar(tester, 3);
    await tester.pump(const Duration(milliseconds: 50));
    final mid = _labelColor(tester, 'Social');
    expect(mid, isNot(inactive));
    expect(mid, isNot(_activeDark));

    await tester.pumpAndSettle();
    expect(_labelColor(tester, 'Social'), _activeDark);
    expect(_labelColor(tester, 'Home'), inactive);
  });

  testWidgets('tab bar under reduced motion settles in one frame', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _pumpTabBar(tester, 0);

    await _pumpTabBar(tester, 3);
    expect(_indicator(tester).left, closeTo(_leftUnder(tester, 3), 0.5));
    expect(_labelColor(tester, 'Social'), _activeDark);
  });

  testWidgets('fade-through keeps branch state and blocks hidden taps', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    await tester.drag(_homeList(), const Offset(0, -300));
    await tester.pumpAndSettle();
    final offset = tester.state<ScrollableState>(_homeList()).position.pixels;
    expect(offset, greaterThan(0));

    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    final sports = find.descendant(
      of: find.byType(DiscoverScreen),
      matching: find.text('Sports'),
    );
    expect(sports, findsOneWidget);
    final sportsAt = tester.getCenter(sports);

    await tester.tap(_inTabBar('Home'));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(_homeList()).position.pixels, offset);
    expect(_branchOpacity(tester, 0), 1);

    // Back on Discover, then Home again: while Discover fades out it is
    // still painted, but a tap where its Sports tile was must not open it.
    await tester.tap(_inTabBar('Discover'));
    await tester.pumpAndSettle();
    await tester.tap(_inTabBar('Home'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(_branchOpacity(tester, 1), greaterThan(0));
    await tester.tapAt(sportsAt);
    await tester.pumpAndSettle();
    expect(find.byType(CategoryScreen), findsNothing);
  });

  testWidgets('reduced motion shows the new branch in one frame', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpTikumApp(tester);

    await tester.tap(_inTabBar('Discover'));
    // The frame in which the shell switches branches (go_router may take one
    // extra frame to apply the new location) already shows the end state.
    await tester.pump();
    for (var i = 0; i < 3 && _branchOpacity(tester, 1) < 1; i++) {
      expect(
        find.descendant(
          of: find.byType(TikumTopBar),
          matching: find.text('Discover'),
        ),
        findsNothing,
      );
      await tester.pump();
    }

    expect(_branchOpacity(tester, 1), 1);
    expect(_branchOpacity(tester, 0), 0);
  });
}
