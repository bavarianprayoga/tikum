import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/features/discover/category_screen.dart';
import 'package:tikum/features/discover/discover_screen.dart';
import 'package:tikum/features/home/home_screen.dart';

import '../test_app.dart';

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
  testWidgets('fade-through keeps branch state and blocks hidden taps', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    // As far as leaves nothing to tap where Discover has its Sports tile.
    await tester.drag(_homeList(), const Offset(0, -200));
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
