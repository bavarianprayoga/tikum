import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart' show TikumChatRow;
import 'package:tikum/features/chats/inbox_screen.dart';

import '../test_app.dart';

/// The Inbox on sample data; the screens it opens are placeholders that
/// show their route ("page /chat/:id").
Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(412, 917),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: '/inbox',
    routes: [
      GoRoute(
        path: '/inbox',
        builder: (context, state) => const Scaffold(body: InboxScreen()),
      ),
      for (final path in [
        '/chat/:id',
        '/user/:id',
        '/friends/add',
        '/new-message',
        '/message-requests',
      ])
        GoRoute(
          path: path,
          builder: (context, state) => Scaffold(body: Text('page $path')),
        ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(fileBackedApi())],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

final _chatRows = find.byType(TikumChatRow);

void main() {
  group('Social Messages ↔ Friends switch', () {
    testWidgets('outgoing side is not tappable', (tester) async {
      await _pump(tester);

      await tester.tap(find.text('Friends'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final row = _chatRows.first;
      final ignoring = tester
          .widgetList<IgnorePointer>(
            find.ancestor(of: row, matching: find.byType(IgnorePointer)),
          )
          .any((w) => w.ignoring);
      expect(ignoring, isTrue);

      await tester.tap(row, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('page /chat/:id'), findsNothing);
    });

    testWidgets('scroll resets to top on switch', (tester) async {
      // A short window, so the chat list scrolls.
      await _pump(tester, size: const Size(412, 320));
      final list = find.byType(Scrollable).first;
      double offset() => tester.state<ScrollableState>(list).position.pixels;

      await tester.drag(list, const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(offset(), greaterThan(0));

      await tester.tap(find.text('Friends'));
      await tester.pump();
      expect(offset(), 0);
      await tester.pumpAndSettle();
      expect(offset(), 0);
    });
  });
}
