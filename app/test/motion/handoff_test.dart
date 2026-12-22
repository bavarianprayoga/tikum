import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/handoff.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';

const _skeleton = SizedBox(key: ValueKey('grey'), height: 300);

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: tikumTheme(),
    home: Scaffold(body: ListView(children: [child])),
  ),
);

/// Counts its own builds from scratch.
class _Row extends StatefulWidget {
  const _Row();

  static int mounted = 0;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  @override
  void initState() {
    super.initState();
    _Row.mounted++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox(height: 120);
}

void main() {
  setUp(() => _Row.mounted = 0);

  testWidgets('the skeleton stays behind the content, then goes', (
    tester,
  ) async {
    await _pump(tester, const TikumHandoff(skeleton: _skeleton, child: null));
    expect(tester.getSize(find.byType(TikumHandoff)).height, 300);

    await _pump(tester, const TikumHandoff(skeleton: _skeleton, child: _Row()));
    // The content sets the size at once, and both are on screen.
    expect(tester.getSize(find.byType(TikumHandoff)).height, 120);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('grey')), findsOneWidget);
    expect(
      tester.layers.whereType<ShaderMaskLayer>(),
      hasLength(2),
      reason: 'one fades out while the other fades in',
    );

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('grey')), findsNothing);
    expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
    expect(_Row.mounted, 1, reason: 'the row is never built twice');
  });

  testWidgets('lists under a pill: a long list keeps building lazily', (
    tester,
  ) async {
    Widget build(int tab) => MaterialApp(
      theme: tikumTheme(),
      home: Scaffold(
        body: ListView(
          children: tabListChildren(
            tab: tab,
            skeleton: _skeleton,
            head: 10,
            children: [
              for (var i = 0; i < 200; i++)
                SizedBox(height: 100, child: Text('tab $tab row $i')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(build(0));
    expect(find.text('tab 0 row 9', skipOffstage: false), findsOneWidget);
    expect(find.text('tab 0 row 60', skipOffstage: false), findsNothing);

    await tester.pumpWidget(build(1));
    await tester.pump(const Duration(milliseconds: 60));
    // Both lists are there, and the new one comes from the right.
    expect(find.text('tab 0 row 0'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('tab 1 row 0')).dx,
      greaterThan(tester.getTopLeft(find.byType(TikumTabSwitcher)).dx),
    );
    await tester.pumpAndSettle();
    expect(find.text('tab 0 row 0'), findsNothing);
  });
}
