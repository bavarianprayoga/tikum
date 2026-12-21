import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/pressable.dart';
import 'package:tikum/core/widgets/ticket.dart';

Future<void> _pumpApp(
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
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    ),
  );
}

Widget _card({VoidCallback? onTap}) => TikumSessionCard(
  categoryName: 'Sports',
  categoryColor: TikumColors.violet,
  whenLabel: '15 Nov, 16:00',
  title: 'Badminton Doubles',
  imagePath: '',
  venue: 'GOR Bintaro',
  area: 'Pondok Aren',
  distance: '3.2 km',
  feeLabel: 'Free',
  filled: 2,
  max: 4,
  hostLabel: 'Hosted by Rina',
  onTap: onTap,
  width: 240,
);

Widget _hero({VoidCallback? onAction, VoidCallback? onTap}) => SizedBox(
  width: 360,
  child: TikumHeroTicket(
    categoryName: 'Sports',
    categoryColor: TikumColors.violet,
    whenLabel: 'Happening now, until 18:00',
    title: 'Badminton Doubles',
    imagePath: '',
    locationLine: 'GOR Bintaro · 3.2 km',
    feeLabel: 'Free',
    filled: 2,
    max: 4,
    hostLabel: 'Hosted by Rina',
    actionLabel: 'Open chat',
    onAction: onAction,
    onTap: onTap,
  ),
);

/// The first TikumPressable's AnimatedScale under [of].
Finder _animatedScale(Finder of) => find
    .descendant(
      of: find.descendant(of: of, matching: find.byType(TikumPressable)),
      matching: find.byType(AnimatedScale),
    )
    .first;

/// The rendered scale of the first TikumPressable under [of].
double _scale(WidgetTester tester, Finder of) => tester
    .widget<ScaleTransition>(
      find
          .descendant(
            of: _animatedScale(of),
            matching: find.byType(ScaleTransition),
          )
          .first,
    )
    .scale
    .value;

void main() {
  testWidgets('sinks while pressed', (tester) async {
    var taps = 0;
    await _pumpApp(tester, _card(onTap: () => taps++));
    final card = find.byType(TikumSessionCard);
    expect(_scale(tester, card), 1);
    expect(
      tester.widget<AnimatedScale>(_animatedScale(card)).duration,
      TikumMotion.press,
    );

    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump();
    await tester.pump(TikumMotion.press);
    expect(_scale(tester, card), closeTo(0.98, 0.0001));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(_scale(tester, card), 1);
    expect(taps, 1);
  });

  testWidgets('cancel restores', (tester) async {
    var taps = 0;
    await _pumpApp(tester, _card(onTap: () => taps++));
    final card = find.byType(TikumSessionCard);

    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump();
    await tester.pump(TikumMotion.press);
    expect(_scale(tester, card), closeTo(0.98, 0.0001));

    await gesture.moveBy(const Offset(0, 200));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(_scale(tester, card), 1);
    expect(taps, 0);
  });

  testWidgets('a card without onTap does not sink', (tester) async {
    await _pumpApp(tester, _card());
    final card = find.byType(TikumSessionCard);

    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pumpAndSettle();
    expect(_scale(tester, card), 1);
    await gesture.up();
  });

  testWidgets('reduced motion: the scale changes in one frame', (tester) async {
    await _pumpApp(tester, _card(onTap: () {}), reduced: true);
    final card = find.byType(TikumSessionCard);
    expect(
      tester.widget<AnimatedScale>(_animatedScale(card)).duration,
      Duration.zero,
    );

    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump();
    expect(_scale(tester, card), closeTo(0.98, 0.0001));

    await gesture.up();
    await tester.pump();
    expect(_scale(tester, card), 1);
  });

  testWidgets('Open chat reacts across its 48 px box', (tester) async {
    var actions = 0;
    var cardTaps = 0;
    await _pumpApp(
      tester,
      _hero(onAction: () => actions++, onTap: () => cardTaps++),
    );

    final label = find.text('Open chat');
    final inkWell = find
        .ancestor(of: label, matching: find.byType(InkWell))
        .first;
    expect(tester.getSize(inkWell).height, 48);

    // The pill's visual top edge is 7 px of padding above its label.
    final labelRect = tester.getRect(label);
    final pillTop = labelRect.top - 7;
    // The 48 px box leaves about 7.5 px above the pill; tap 6 px above it.
    expect(pillTop, greaterThan(tester.getRect(inkWell).top + 6));

    await tester.tapAt(Offset(labelRect.center.dx, pillTop - 6));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(cardTaps, 0);
  });

  testWidgets('Open chat sinks to 0.96 while pressed', (tester) async {
    await _pumpApp(tester, _hero(onAction: () {}));
    final label = find.text('Open chat');
    final pressable = find
        .ancestor(of: label, matching: find.byType(TikumPressable))
        .first;
    expect(tester.widget<TikumPressable>(pressable).scale, 0.96);

    final gesture = await tester.startGesture(tester.getCenter(label));
    await tester.pump();
    await tester.pump(TikumMotion.press);
    final scale = tester
        .widget<ScaleTransition>(
          find
              .descendant(of: pressable, matching: find.byType(ScaleTransition))
              .first,
        )
        .scale
        .value;
    expect(scale, closeTo(0.96, 0.0001));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('search clear and filter icons use an ink response', (
    tester,
  ) async {
    var filters = 0;
    final controller = TextEditingController(text: 'badminton');
    addTearDown(controller.dispose);
    await _pumpApp(
      tester,
      SizedBox(
        width: 360,
        child: TikumSearchField(
          controller: controller,
          onFilterTap: () => filters++,
        ),
      ),
    );

    Finder action(String label) => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == label,
    );

    for (final label in ['Clear search', 'Filter']) {
      expect(
        find.descendant(of: action(label), matching: find.byType(InkResponse)),
        findsOneWidget,
      );
    }

    await tester.tap(action('Filter'));
    await tester.pumpAndSettle();
    expect(filters, 1);

    await tester.tap(action('Clear search'));
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
  });
}
