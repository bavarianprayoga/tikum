import 'dart:async' show unawaited;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Hands the test the callbacks main.dart passes to [PushService.start].
class _FakePush implements PushService {
  late void Function(PushMessage message) show;

  @override
  Future<void> start({
    required void Function(String location) open,
    required void Function(PushMessage message) show,
  }) async => this.show = show;

  @override
  Future<void> stop() async {}

  @override
  Future<String?> tokenToKeep() async => null;

  @override
  Future<bool> notificationsAllowed() async => true;

  @override
  Future<bool> askPermissionInOnboarding({required bool ask}) async => ask;
}

PushMessage _message(String room) => PushMessage(
  title: 'Test room',
  body: 'Banner body',
  data: {'type': 'message', 'chat_room_id': room, 'message_id': 'm'},
);

Future<_FakePush> _openChat(WidgetTester tester, String chatId) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final push = _FakePush();
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        authProvider.overrideWith(
          () => AuthNotifier(const Ready(sampleUserId)),
        ),
        fixedLocation(),
        pushServiceProvider.overrideWithValue(push),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  // Opened the way the Inbox opens a chat: pushed over the shell.
  unawaited(
    GoRouter.of(tester.element(find.byType(Navigator).first))
        .push('/chat/$chatId'),
  );
  await tester.pumpAndSettle();
  expect(find.byKey(ValueKey('chat-$chatId')), findsOneWidget);
  return push;
}

void main() {
  testWidgets('a push for the chat that is open shows nothing', (tester) async {
    final push = await _openChat(tester, 'c-s1');

    push.show(_message('c-s1'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Banner body'), findsNothing);
  });

  testWidgets(
    'a push for another chat drops a banner at the top that opens it',
    (tester) async {
      final push = await _openChat(tester, 'c-s1');

      push.show(_message('c-dm-raka'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Test room'), findsOneWidget);
      expect(find.text('Banner body'), findsOneWidget);
      // Under the status bar, clear of the composer at the bottom.
      expect(tester.getRect(find.text('Test room')).top, lessThan(120));

      await tester.tap(find.text('Banner body'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('chat-c-dm-raka')), findsOneWidget);
      expect(find.text('Banner body'), findsNothing);
    },
  );

  testWidgets('the banner hides on a swipe up or on its own', (tester) async {
    final push = await _openChat(tester, 'c-s1');

    push.show(_message('c-dm-raka'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.fling(find.text('Banner body'), const Offset(0, -200), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Banner body'), findsNothing);

    push.show(_message('c-dm-raka'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Banner body'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Banner body'), findsNothing);
  });
}
