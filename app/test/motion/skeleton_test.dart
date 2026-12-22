import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/skeleton.dart';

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

void main() {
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

  testWidgets('announces loading', (tester) async {
    await _pump(tester, const BrowseLoading(layout: BrowseLoadingLayout.home));
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
  });
}
