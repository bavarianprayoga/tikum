import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';

/// A control that selects the tapped segment, 360 px wide.
class _Host extends StatefulWidget {
  const _Host({required this.segments, this.badges});

  final List<String> segments;
  final List<int?>? badges;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  var _selected = 0;

  @override
  Widget build(BuildContext context) {
    return TikumSegmentedControl(
      segments: widget.segments,
      selectedIndex: _selected,
      badges: widget.badges,
      onChanged: (i) => setState(() => _selected = i),
    );
  }
}

Future<void> _pump(
  WidgetTester tester, {
  List<String> segments = const ['Messages', 'Friends'],
  List<int?>? badges,
  bool reduced = false,
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: _Host(segments: segments, badges: badges),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The accent pill behind the segments.
Rect _pill(WidgetTester tester) => tester.getRect(
  find.descendant(
    of: find.descendant(
      of: find.byType(TikumSegmentedControl),
      matching: find.byType(AnimatedAlign),
    ),
    matching: find.byType(ColoredBox),
  ),
);

/// The tappable box of the segment labelled [label].
Rect _segment(WidgetTester tester, String label) => tester.getRect(
  find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
);

void _expectCovers(Rect pill, Rect segment) {
  expect(pill.left, closeTo(segment.left, 1.5));
  expect(pill.right, closeTo(segment.right, 1.5));
}

void main() {
  testWidgets('pill animates to the tapped segment', (tester) async {
    await _pump(tester);
    final start = _segment(tester, 'Messages');
    final end = _segment(tester, 'Friends');
    _expectCovers(_pill(tester), start);

    await tester.tap(find.text('Friends'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final mid = _pill(tester);
    expect(mid.left, greaterThan(start.left + 1));
    expect(mid.left, lessThan(end.left - 1));

    await tester.pumpAndSettle();
    _expectCovers(_pill(tester), end);
  });

  testWidgets('double tap retargets to the newest segment', (tester) async {
    await _pump(tester);

    await tester.tap(find.text('Friends'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Messages'));
    await tester.pumpAndSettle();

    _expectCovers(_pill(tester), _segment(tester, 'Messages'));
  });

  testWidgets('reduced motion jumps in one frame', (tester) async {
    await _pump(tester, reduced: true);

    await tester.tap(find.text('Friends'));
    await tester.pump();

    _expectCovers(_pill(tester), _segment(tester, 'Friends'));
  });

  testWidgets('keeps semantics', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);

    expect(
      tester.getSemantics(find.text('Messages')),
      isSemantics(isButton: true, isSelected: true),
    );
    expect(
      tester.getSemantics(find.text('Friends')),
      isSemantics(isButton: true, isSelected: false),
    );

    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Friends')),
      isSemantics(isButton: true, isSelected: true),
    );
    handle.dispose();
  });

  testWidgets('text scale 1.3 does not overflow', (tester) async {
    await _pump(
      tester,
      segments: const ['Sessions', 'Friends', 'System'],
      badges: const [3, null, 12],
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('System'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
