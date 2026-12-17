import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/menu.dart';
import 'package:tikum/features/chats/inbox_screen.dart';

import '../test_app.dart';

/// A ⋯ button at [align] on a 400x600 page.
Future<List<String>> _pumpButton(
  WidgetTester tester,
  Alignment align, {
  bool reduced = false,
}) async {
  tester.view.physicalSize = const Size(400, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final log = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: tikumTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: child!,
      ),
      home: Scaffold(
        body: Align(
          alignment: align,
          child: TikumMenuButton(
            icon: TikumIcons.more,
            label: 'more',
            actions: () => [
              TikumMenuItem(label: 'Share', value: () => log.add('share')),
              TikumMenuItem(label: 'Copy', value: () => log.add('copy')),
            ],
          ),
        ),
      ),
    ),
  );
  return log;
}

final _button = find.byType(TikumMenuButton);
final _menu = find.byType(TikumMenuPanel);

void main() {
  testWidgets('it opens under its button, on its side, and runs a row', (
    tester,
  ) async {
    final log = await _pumpButton(tester, Alignment.topRight);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    final button = tester.getRect(_button);
    final menu = tester.getRect(_menu);
    expect(menu.top, button.bottom + 4);
    expect(menu.right, 390, reason: 'a margin of 10');

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(log, ['copy']);
    expect(_menu, findsNothing);
  });

  testWidgets('without room below it opens above', (tester) async {
    await _pumpButton(tester, Alignment.bottomLeft);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(_menu).bottom,
      lessThanOrEqualTo(tester.getRect(_button).top),
    );
    expect(tester.getRect(_menu).left, 10);
  });

  testWidgets('Back and a tap outside close it without running anything', (
    tester,
  ) async {
    final log = await _pumpButton(tester, Alignment.topRight);
    for (final close in [
      () => tester.tapAt(const Offset(20, 500)),
      () => tester.binding.handlePopRoute(),
    ]) {
      await tester.tap(_button);
      await tester.pumpAndSettle();
      await close();
      await tester.pumpAndSettle();
      expect(_menu, findsNothing);
    }
    expect(log, isEmpty);
  });

  testWidgets('it grows from its button; reduced motion only fades', (
    tester,
  ) async {
    double width() => tester.getRect(_menu).width;
    for (final reduced in [false, true]) {
      await _pumpButton(tester, Alignment.topRight, reduced: reduced);
      await tester.tap(_button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(width(), reduced ? 220 : lessThan(219));
      await tester.pumpAndSettle();
      expect(width(), 220);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a held chat steps forward with its menu under it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(fileBackedApi())],
        child: MaterialApp.router(
          theme: tikumTheme(),
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const Scaffold(body: InboxScreen()),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final held = find.byType(TikumChatRow).first;
    final row = tester.getRect(held);
    final title = tester.widget<TikumChatRow>(held).title;

    await tester.longPress(held);
    await tester.pumpAndSettle();
    expect(find.byType(TikumMessageFocus), findsOneWidget);
    final copy = find.descendant(
      of: find.byType(TikumMessageFocus),
      matching: find.byType(TikumChatRow),
    );
    expect(tester.widget<TikumChatRow>(copy).title, title);
    final menu = tester.getRect(_menu);
    expect(menu.top, greaterThan(row.top));
    expect(menu.top - tester.getRect(copy).bottom, inInclusiveRange(0, 12));
    expect(find.text('Archive chat'), findsOneWidget);
  });
}
