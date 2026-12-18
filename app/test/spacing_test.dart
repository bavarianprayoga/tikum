import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/labels.dart';
import 'package:tikum/core/widgets/profile_widgets.dart';
import 'package:tikum/core/widgets/rows.dart';

void main() {
  testWidgets('section headings own their top, subtitle and content gaps', (
    tester,
  ) async {
    for (final heading in const <Widget>[
      TikumSectionHeader('Heading', subtitle: 'Subtitle'),
      TikumDateHeader(title: 'Heading'),
      TikumSectionTitle('Heading', count: '2', subtitle: 'Subtitle'),
      TikumSettingsSection(label: 'Heading', children: [Text('Content')]),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Previous'),
                heading,
                if (heading is! TikumSettingsSection) const Text('Content'),
              ],
            ),
          ),
        ),
      );
      Rect bounds(String text) => tester.getRect(find.text(text));
      final title = bounds('Heading');
      expect(title.top - bounds('Previous').bottom, 24);
      final hasSubtitle =
          heading is TikumSectionHeader || heading is TikumSectionTitle;
      final last = hasSubtitle ? bounds('Subtitle') : title;
      if (hasSubtitle) expect(last.top - title.bottom, 4);
      expect(bounds('Content').top - last.bottom, 8);
    }
  });

  testWidgets('sheets and bars leave one gutter below their last control', (
    tester,
  ) async {
    for (final (inset, gutter) in [(0.0, 24.0), (4.0, 24.0), (24.0, 40.0)]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: MediaQuery(
            data: MediaQueryData(padding: EdgeInsets.only(bottom: inset)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const TikumSheet(children: []),
                const TikumActionBar(primaryLabel: 'Save', onPrimary: null),
                TikumTabBar(currentIndex: 0, onTap: (_) {}),
              ],
            ),
          ),
        ),
      );

      for (final type in [TikumSheet, TikumActionBar]) {
        final container = find.byType(type);
        final button = find.descendant(
          of: container,
          matching: find.byType(TikumButton),
        );
        final outer = tester.getRect(container);
        final inner = tester.getRect(button);
        expect(inner.left - outer.left, 16);
        expect(outer.right - inner.right, 16);
        expect(outer.bottom - inner.bottom, gutter);
      }
      final bar = tester.getRect(find.byType(TikumTabBar));
      expect(bar.bottom - tester.getRect(find.text('Home')).bottom, gutter);
    }
  });
}
