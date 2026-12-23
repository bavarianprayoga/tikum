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

const _hold = Duration(milliseconds: 400);

Widget _row(String label) =>
    SizedBox(key: ValueKey(label), height: 50, child: Text(label));

Widget _column(List<String> labels) =>
    TikumAnimatedColumn(children: [for (final l in labels) _row(l)]);

/// Height of the fold around the row showing [label].
double _rowHeight(WidgetTester tester, String label) => tester
    .getSize(
      find.ancestor(
        of: find.text(label, skipOffstage: false),
        matching: find.byType(TikumCollapsible, skipOffstage: false),
      ),
    )
    .height;

double _top(WidgetTester tester, String label) =>
    tester.getTopLeft(find.text(label)).dy;

/// A request row that flips to "Confirmed" when tapped.
class _Confirmable extends StatefulWidget {
  const _Confirmable({super.key});

  @override
  State<_Confirmable> createState() => _ConfirmableState();
}

class _ConfirmableState extends State<_Confirmable> {
  var _confirmed = false;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 50,
    child: TextButton(
      onPressed: () => setState(() => _confirmed = true),
      child: Text(_confirmed ? 'Confirmed' : 'Accept'),
    ),
  );
}

Widget _requests({required bool showRequest}) => TikumAnimatedColumn(
  removeHold: _hold,
  children: [
    if (showRequest) const _Confirmable(key: ValueKey('request')),
    _row('Other'),
  ],
);

void main() {
  group('TikumAnimatedColumn', () {
    testWidgets('State survives into the fold', (tester) async {
      await _pump(tester, _requests(showRequest: true));
      await tester.tap(find.text('Accept'));
      await tester.pump();
      expect(find.text('Confirmed'), findsOneWidget);

      await _pump(tester, _requests(showRequest: false));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Confirmed'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Confirmed', skipOffstage: false), findsOneWidget);
      expect(find.text('Accept', skipOffstage: false), findsNothing);

      await tester.pumpAndSettle();
      expect(find.text('Confirmed', skipOffstage: false), findsNothing);
      expect(find.text('Other'), findsOneWidget);
    });

    // Flutter runs a normal controller at 5% of its length then, so the
    // answer showed for one frame. A MediaQuery override doesn't show it.
    testWidgets("the phone's animations off keep the hold", (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await _pump(tester, _requests(showRequest: true), reduced: true);
      await tester.tap(find.text('Accept'));
      await tester.pump();
      await _pump(tester, _requests(showRequest: false), reduced: true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Confirmed'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(find.text('Confirmed', skipOffstage: false), findsNothing);
    });

    testWidgets('reduced motion: one pump reaches the final layout', (
      tester,
    ) async {
      await _pump(tester, _column(['A', 'B', 'C']), reduced: true);
      final base = _top(tester, 'A');

      await _pump(tester, _column(['D', 'A', 'C']), reduced: true);
      await tester.pump();
      expect(find.text('B', skipOffstage: false), findsNothing);
      expect(_rowHeight(tester, 'D'), 50);
      expect(_top(tester, 'D') - base, 0);
      expect(_top(tester, 'A') - base, 50);
      expect(_top(tester, 'C') - base, 100);
    });
  });
}
