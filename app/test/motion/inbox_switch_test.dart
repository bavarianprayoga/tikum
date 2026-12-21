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
  bool reduced = false,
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
      child: MaterialApp.router(
        theme: tikumTheme(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _chatRows = find.byType(TikumChatRow);

// Nadia's pending request (f-5), the first row of the Friends side.
final _nadia = find.byKey(const ValueKey('friend-request-f-5'));

void main() {
  group('Social Messages ↔ Friends switch', () {
    testWidgets('both sides present mid-switch, only the new one after', (
      tester,
    ) async {
      await _pump(tester);
      expect(_chatRows, findsWidgets);
      expect(_nadia, findsNothing);

      await tester.tap(find.text('Friends'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(_chatRows, findsWidgets);
      expect(_nadia, findsOneWidget);

      await tester.pumpAndSettle();
      expect(_chatRows, findsNothing);
      expect(_nadia, findsOneWidget);
      expect(find.text('Search by name or username'), findsOneWidget);
      expect(find.text('Search chats'), findsNothing);
    });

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

    testWidgets('no vertical jump', (tester) async {
      await _pump(tester);

      await tester.tap(find.text('Friends'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final mid = tester.getTopLeft(_nadia);

      await tester.pumpAndSettle();
      final settled = tester.getTopLeft(_nadia);
      expect(mid.dy, settled.dy);
      // It came in from the tapped (right) side.
      expect(mid.dx, greaterThan(settled.dx));
    });

    testWidgets('back to Messages comes in from the left', (tester) async {
      await _pump(tester);
      final settled = tester.getTopLeft(_chatRows.first);

      await tester.tap(find.text('Friends'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Messages'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getTopLeft(_chatRows.first).dx, lessThan(settled.dx));

      await tester.pumpAndSettle();
      expect(tester.getTopLeft(_chatRows.first), settled);
      expect(_nadia, findsNothing);
    });

    testWidgets('reduced motion: the switch is instant', (tester) async {
      await _pump(tester, reduced: true);

      await tester.tap(find.text('Friends'));
      // One frame for the switch, one for the switcher to drop the old side.
      await tester.pump();
      await tester.pump();
      expect(_chatRows, findsNothing);
      expect(_nadia, findsOneWidget);
      final now = tester.getTopLeft(_nadia);

      await tester.pumpAndSettle();
      expect(tester.getTopLeft(_nadia), now);
    });
  });
}
