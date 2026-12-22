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
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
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

void main() {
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
