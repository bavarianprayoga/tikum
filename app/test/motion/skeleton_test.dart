import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/skeleton.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.dark,
  bool reduced = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(brightness),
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

void main() {
  for (final layout in BrowseLoadingLayout.values) {
    testWidgets('$layout renders without overflow at 360 px width', (
      tester,
    ) async {
      await _pump(tester, BrowseLoading(layout: layout));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.byType(TikumSkeletonBox), findsWidgets);
      expect(
        tester.getSize(find.byType(BrowseLoading)).width,
        lessThanOrEqualTo(360),
      );
    });

    testWidgets('$layout inside a scroll view lays out', (tester) async {
      await _pump(tester, ListView(children: [BrowseLoading(layout: layout)]));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shimmer runs normally', (tester) async {
    await _pump(tester, const BrowseLoading(layout: BrowseLoadingLayout.home));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    expect(find.byType(ShaderMask), findsOneWidget);
  });

  testWidgets('shimmer stops when reduced', (tester) async {
    await _pump(
      tester,
      const BrowseLoading(layout: BrowseLoadingLayout.home),
      reduced: true,
    );
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(ShaderMask), findsNothing);
  });

  testWidgets('shimmer stops when TickerMode is off', (tester) async {
    await _pump(
      tester,
      const TickerMode(
        enabled: false,
        child: BrowseLoading(layout: BrowseLoadingLayout.home),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(ShaderMask), findsNothing);
  });

  testWidgets('light mode uses the light palette', (tester) async {
    await _pump(
      tester,
      const BrowseLoading(layout: BrowseLoadingLayout.home),
      brightness: Brightness.light,
    );
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(TikumSkeletonBox),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect((box.decoration as BoxDecoration).color, TikumPalette.light.surface);
  });

  testWidgets('announces loading', (tester) async {
    await _pump(tester, const BrowseLoading(layout: BrowseLoadingLayout.home));
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
  });
}
