import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/host_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/labels.dart';

// U2: small icon actions answer taps on at least 48 x 48 dp (Android's
// minimum), with TikumTouchTarget where the icon itself is smaller.

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: tikumTheme(),
    home: Scaffold(body: Center(child: child)),
  ),
);

Matcher get _atLeast48 =>
    predicate<Size>((s) => s.width >= 48 && s.height >= 48, 'at least 48 x 48');

void main() {
  testWidgets('the chat header icons are 48 x 48', (tester) async {
    await _pump(
      tester,
      Column(
        children: [
          TikumChatHeader(
            title: 'Futsal Sabtu Pagi',
            subtitle: '9 members',
            avatar: const TikumAvatar('FS', size: 36),
            onMore: () => const [],
          ),
          TikumChatHeader(
            title: 'Raka',
            media: true,
            onShare: () {},
            onMore: () => const [],
          ),
        ],
      ),
    );
    for (final label in ['Back', 'More options', 'Save or share']) {
      expect(find.bySemanticsLabel(label), findsWidgets, reason: label);
      for (final button in tester.widgetList(find.bySemanticsLabel(label))) {
        expect(
          tester.getSize(find.byWidget(button)),
          _atLeast48,
          reason: label,
        );
      }
    }
  });

  testWidgets('a reaction chip is 48 px tall', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      TikumReactionChip(
        reactions: const [TikumReactionCount('👍', 2)],
        onTap: () => taps++,
      ),
    );
    expect(tester.getSize(find.byType(TikumReactionChip)), _atLeast48);
    final chip = tester.getRect(find.byType(TikumReactionChip));
    await tester.tapAt(chip.topCenter + const Offset(0, 2));
    expect(taps, 1);
  });

  testWidgets('a small chip takes taps 48 px tall', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      TikumChip(
        label: 'Free',
        selected: false,
        size: TikumChipSize.small,
        onTap: () => taps++,
      ),
    );
    final chip = tester.getRect(find.byType(TikumChip));
    expect(chip.height, lessThan(48));
    await tester.tapAt(chip.center + Offset(0, 24 - 1));
    expect(taps, 1);
  });

  testWidgets('the map search bar clear icon takes taps beside it', (
    tester,
  ) async {
    final text = TextEditingController(text: 'Senayan');
    addTearDown(text.dispose);
    await _pump(
      tester,
      SizedBox(
        width: 360,
        child: TikumMapSearchBar(onBack: () {}, controller: text),
      ),
    );
    final clear = tester.getRect(
      find
          .ancestor(
            of: find.byWidgetPredicate(
              (w) => w is TikumIcon && w.icon == TikumIcons.clear,
            ),
            matching: find.byType(SizedBox),
          )
          .first,
    );
    expect(clear.width, 36);
    await tester.tapAt(clear.centerLeft - const Offset(5, 0));
    await tester.pump();
    expect(text.text, isEmpty);
  });
}
