import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';

void _noop() {}

/// Pumps a [TikumTopBar] built from these values. Re-pumping with other
/// values updates the same bar, so its implicit animations run.
Future<void> _pump(
  WidgetTester tester, {
  String title = 'Sessions',
  bool pastSelected = false,
  int unreadCount = 0,
  bool back = false,
  bool reduced = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: Scaffold(
            appBar: TikumTopBar(
              title: title,
              unreadCount: unreadCount,
              pastSelected: pastSelected,
              onPast: _noop,
              onNotifications: _noop,
              onBack: back ? _noop : null,
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _inBar(Finder finder) =>
    find.descendant(of: find.byType(TikumTopBar), matching: finder);

/// The painted fill of the Past pill.
Color? _pastFill(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find
        .ancestor(of: find.text('Past'), matching: find.byType(DecoratedBox))
        .first,
  );
  return (box.decoration as BoxDecoration).color;
}

/// The rendered turns of the Past clock icon.
double _clockTurns(WidgetTester tester) => tester
    .widget<RotationTransition>(
      _inBar(
        find.descendant(
          of: find.byType(AnimatedRotation),
          matching: find.byType(RotationTransition),
        ),
      ),
    )
    .turns
    .value;

/// The rendered scale of the bell's unread count.
double _dotScale(WidgetTester tester) => tester
    .widget<ScaleTransition>(
      _inBar(
        find.descendant(
          of: find.byType(AnimatedScale),
          matching: find.byType(ScaleTransition),
        ),
      ),
    )
    .scale
    .value;

/// The rendered opacity of the bell's unread count.
double _dotOpacity(WidgetTester tester) => tester
    .widget<FadeTransition>(
      find
          .descendant(
            of: _inBar(find.byType(AnimatedScale)),
            matching: find.byType(FadeTransition),
          )
          .first,
    )
    .opacity
    .value;

/// Width of the animated back slot (48 px button + 4 px gap when shown).
double _backSlotWidth(WidgetTester tester) =>
    tester.getSize(_inBar(find.byType(AnimatedSize))).width;

void main() {
  testWidgets('Past pill shows its state', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    final context = tester.element(find.byType(TikumTopBar));
    expect(_pastFill(tester), context.colors.surface);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Past')),
      isSemantics(
        label: 'Past',
        isButton: true,
        hasToggledState: true,
        isToggled: false,
      ),
    );

    await _pump(tester, pastSelected: true);
    await tester.pumpAndSettle();
    expect(_pastFill(tester), TikumPalette.dark.accent);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Past')),
      isSemantics(
        label: 'Past',
        isButton: true,
        hasToggledState: true,
        isToggled: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('Past fill animates', (tester) async {
    await _pump(tester);
    await _pump(tester, pastSelected: true);
    await tester.pump(const Duration(milliseconds: 50));
    final context = tester.element(find.byType(TikumTopBar));
    final mid = _pastFill(tester);
    expect(mid, isNot(context.colors.surface));
    expect(mid, isNot(TikumPalette.dark.accent));
  });

  testWidgets('Past pill is tappable across its 48 px box', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(
          appBar: TikumTopBar(title: 'Sessions', onPast: () => taps++),
        ),
      ),
    );
    final pill = tester.getRect(
      find
          .ancestor(of: find.text('Past'), matching: find.byType(DecoratedBox))
          .first,
    );
    final inkWell = tester.getRect(
      find.ancestor(of: find.text('Past'), matching: find.byType(InkWell)),
    );
    expect(inkWell.height, 48);

    // Just above the pill's visual edge, still inside the 48 px box.
    await tester.tapAt(Offset(pill.center.dx, inkWell.top + 2));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('clock turns back', (tester) async {
    await _pump(tester);
    expect(_clockTurns(tester), 0);

    await _pump(tester, pastSelected: true);
    await tester.pump(const Duration(milliseconds: 100));
    final mid = _clockTurns(tester);
    expect(mid, lessThan(0));
    expect(mid, greaterThan(-1));

    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AnimatedRotation>(_inBar(find.byType(AnimatedRotation)))
          .turns,
      -1,
    );
    expect(_clockTurns(tester), -1);

    await _pump(tester);
    await tester.pumpAndSettle();
    expect(_clockTurns(tester), 0);
  });

  testWidgets('bell count scales in', (tester) async {
    await _pump(tester);
    expect(_dotScale(tester), 0);

    await _pump(tester, unreadCount: 3);
    await tester.pump(const Duration(milliseconds: 50));
    final mid = _dotScale(tester);
    expect(mid, greaterThan(0));
    expect(mid, lessThan(1));

    await tester.pumpAndSettle();
    expect(_dotScale(tester), 1);
    expect(_dotOpacity(tester), 1);
    expect(_inBar(find.text('3')), findsOneWidget);

    // It keeps its number while it scales out.
    await _pump(tester);
    await tester.pump(const Duration(milliseconds: 50));
    expect(_inBar(find.text('3')), findsOneWidget);
    expect(_inBar(find.text('0')), findsNothing);
    await tester.pumpAndSettle();
    expect(_dotScale(tester), 0);
  });

  testWidgets('title crossfades', (tester) async {
    await _pump(tester, title: 'Home');

    await _pump(tester, title: 'Social');
    await tester.pump(const Duration(milliseconds: 50));
    expect(_inBar(find.text('Home')), findsOneWidget);
    expect(_inBar(find.text('Social')), findsOneWidget);

    await tester.pumpAndSettle();
    expect(_inBar(find.text('Home')), findsNothing);
    expect(_inBar(find.text('Social')), findsOneWidget);
  });

  testWidgets('back slot grows', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    expect(_backSlotWidth(tester), 0);
    expect(find.semantics.byLabel('Back'), findsNothing);

    await _pump(tester, back: true);
    await tester.pump(const Duration(milliseconds: 50));
    final mid = _backSlotWidth(tester);
    expect(mid, greaterThan(0));
    expect(mid, lessThan(52));

    await tester.pumpAndSettle();
    expect(_backSlotWidth(tester), 52);
    expect(tester.getSize(find.bySemanticsLabel('Back')).width, 48);

    await _pump(tester);
    await tester.pumpAndSettle();
    expect(_backSlotWidth(tester), 0);
    expect(find.semantics.byLabel('Back'), findsNothing);
    handle.dispose();
  });

  testWidgets('reduced motion reaches the final state in one frame', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, title: 'Home', reduced: true);

    await _pump(
      tester,
      title: 'Social',
      pastSelected: true,
      unreadCount: 3,
      back: true,
      reduced: true,
    );
    await tester.pump();

    expect(_pastFill(tester), TikumPalette.dark.accent);
    expect(_clockTurns(tester), -1);
    expect(_dotScale(tester), 1);
    expect(_dotOpacity(tester), 1);
    expect(_inBar(find.text('Home')), findsNothing);
    expect(_inBar(find.text('Social')), findsOneWidget);
    expect(tester.getSize(find.bySemanticsLabel('Back')).width, 48);
    handle.dispose();
  });
}
