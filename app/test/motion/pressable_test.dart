import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/ticket.dart';

Future<void> _pumpApp(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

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

void main() {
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
}
