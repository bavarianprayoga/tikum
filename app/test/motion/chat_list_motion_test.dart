import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/models/models.dart' show ChatRoom;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/labels.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/features/chats/inbox_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend; [edit] may change the chat list.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  List<Json> Function(List<Json> chats)? edit;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    final edit = this.edit;
    if (edit == null || method != 'GET' || path != '/chats') return answer;
    if (answer is List) return edit(asJsonList(answer));
    if (answer is Map<String, Object?> && answer['items'] is List) {
      return {...answer, 'items': edit(asJsonList(answer['items']))};
    }
    return answer;
  }
}

/// [id] first, with a last message newer than every other chat's.
List<Json> _moveToTop(List<Json> chats, String id) {
  final i = chats.indexWhere((c) => c['id'] == id);
  if (i < 0) return chats;
  var latest = DateTime.utc(2000);
  for (final c in chats) {
    final last = c['last_message'];
    if (last == null) continue;
    final sent = DateTime.parse(asJson(last)['sent_at']! as String);
    if (sent.isAfter(latest)) latest = sent;
  }
  final chat = chats[i];
  final moved = {
    ...chat,
    'last_message': {
      ...asJson(chat['last_message']),
      'sent_at': latest
          .add(const Duration(minutes: 1))
          .toUtc()
          .toIso8601String(),
    },
  };
  return [
    moved,
    for (var j = 0; j < chats.length; j++)
      if (j != i) chats[j],
  ];
}

List<Json> _withUnread(List<Json> chats, String id, int unread) => [
  for (final c in chats)
    if (c['id'] == id) {...c, 'unread_count': unread} else c,
];

Future<_Transport> _pump(WidgetTester tester, {bool reduced = false}) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  final router = GoRouter(
    initialLocation: '/inbox',
    routes: [
      GoRoute(
        path: '/inbox',
        builder: (context, state) => const Scaffold(body: InboxScreen()),
      ),
      GoRoute(
        path: '/chat/:id',
        builder: (context, state) => const Scaffold(body: Text('chat')),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
      ],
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
  return transport;
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(InboxScreen)));

/// The active chats in the order the Inbox shows them.
List<ChatRoom> _active(WidgetTester tester) => [
  for (final c in _container(tester).read(chatsProvider).value!)
    if (!c.isArchived) c,
];

Finder _row(String id) => find.byKey(ValueKey('chat-$id'));

double _top(WidgetTester tester, String id) => tester.getTopLeft(_row(id)).dy;

Finder _badge(String id) =>
    find.descendant(of: _row(id), matching: find.byType(TikumBadge));

double _badgeScale(WidgetTester tester, String id) => tester
    .widget<Transform>(
      find.descendant(of: _badge(id), matching: find.byType(Transform)).first,
    )
    .transform
    .getMaxScaleOnAxis();

/// Samples [read] over 40 frames of 16 ms.
Future<List<double>> _sample(
  WidgetTester tester,
  double Function() read,
) async {
  final samples = <double>[];
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(read());
  }
  return samples;
}

/// Pumps frames until [finder] finds something (at most 40).
Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(finder, findsWidgets);
}

void main() {
  group('Chat list motion', () {
    testWidgets('a chat that moves to the top slides', (tester) async {
      final transport = await _pump(tester);
      final active = _active(tester)
          .where((c) => c.lastMessage != null)
          .toList();
      expect(active.length, greaterThanOrEqualTo(2));
      final target = active.last.id;
      final oldTop = _top(tester, target);
      final newTop = _top(tester, _active(tester).first.id);
      expect(oldTop, greaterThan(newTop));

      transport.edit = (chats) => _moveToTop(chats, target);
      _container(tester).invalidate(chatsProvider);
      final tops = await _sample(tester, () => _top(tester, target));

      await tester.pumpAndSettle();
      expect(_top(tester, target), moreOrLessEquals(newTop, epsilon: 0.5));
      expect(tops.any((y) => y < oldTop - 1 && y > newTop + 1), isTrue);
    });

    testWidgets('badge scales in when unread goes 0 → 1', (tester) async {
      final transport = await _pump(tester);
      final target = _active(tester).firstWhere((c) => c.unreadCount == 0).id;
      expect(_badge(target), findsNothing);

      transport.edit = (chats) => _withUnread(chats, target, 1);
      _container(tester).invalidate(chatsProvider);
      await _pumpUntilFound(tester, _badge(target));
      // The badge pops in: a 0 → 1 scale tween on its first build. (The
      // frame it first appears in depends on the list refetch, so check
      // the tween rather than sampling a frame.)
      final pop = tester.widget<TweenAnimationBuilder<double>>(
        find
            .descendant(
              of: _badge(target),
              matching: find.byType(TweenAnimationBuilder<double>),
            )
            .first,
      );
      expect(pop.tween.begin, 0);
      expect(pop.tween.end, 1);
      expect(pop.duration, const Duration(milliseconds: 150));

      await tester.pumpAndSettle();
      expect(_badgeScale(tester, target), 1);
    });

    testWidgets('badge count change rolls', (tester) async {
      final transport = await _pump(tester);
      final target = _active(tester).firstWhere((c) => c.unreadCount == 0).id;
      transport.edit = (chats) => _withUnread(chats, target, 1);
      _container(tester).invalidate(chatsProvider);
      await _pumpUntilFound(tester, _badge(target));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _badge(target),
          matching: find.byType(TikumCountTicker),
        ),
        findsOneWidget,
      );

      transport.edit = (chats) => _withUnread(chats, target, 2);
      _container(tester).invalidate(chatsProvider);
      final two = find.descendant(of: _badge(target), matching: find.text('2'));
      await _pumpUntilFound(tester, two);
      await tester.pump(const Duration(milliseconds: 50));
      // Mid-roll: the old count leaves while the new one comes in.
      expect(
        find.descendant(of: _badge(target), matching: find.text('1')),
        findsOneWidget,
      );
      expect(two, findsOneWidget);

      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _badge(target), matching: find.text('1')),
        findsNothing,
      );
      expect(two, findsOneWidget);
    });

    testWidgets('reduced motion: the row jumps and the badge is whole', (
      tester,
    ) async {
      final transport = await _pump(tester, reduced: true);
      final active = _active(tester)
          .where((c) => c.lastMessage != null)
          .toList();
      final target = active.last.id;
      final oldTop = _top(tester, target);
      final newTop = _top(tester, _active(tester).first.id);
      final unread = _active(tester).firstWhere((c) => c.unreadCount == 0).id;

      transport.edit = (chats) =>
          _withUnread(_moveToTop(chats, target), unread, 1);
      _container(tester).invalidate(chatsProvider);
      final tops = <double>[];
      double? firstScale;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        tops.add(_top(tester, target));
        if (firstScale == null && _badge(unread).evaluate().isNotEmpty) {
          firstScale = _badgeScale(tester, unread);
        }
      }
      // The badge is whole on the frame it appears.
      expect(firstScale, 1);
      // The row is either where it was or where it ends, never between.
      expect(
        tops.every((y) => (y - newTop).abs() < 0.5 || (y - oldTop).abs() < 0.5),
        isTrue,
      );
      expect(tops.last, moreOrLessEquals(newTop, epsilon: 0.5));
    });
  });
}
