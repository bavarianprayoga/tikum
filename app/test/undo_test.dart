import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/inbox_screen.dart';
import 'package:tikum/features/notifications/notifications_screen.dart';
import 'package:tikum/features/users/friends_screen.dart';
import 'package:tikum/features/users/other_profile_screen.dart';

import 'test_app.dart';

const _error = 'Could not save. Try again.';
const _mine = 'Glad you came! See you next time.';

class _Writes implements ApiTransport {
  final backend = fileBackedBackend();
  final calls = <String>[];
  bool fail = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    // Opening a chat or the notifications tab also marks it read.
    if (method == 'DELETE' || path.endsWith('/hide')) {
      calls.add('$method $path');
      if (fail) throw const TikumApiException(500, _error);
    }
    return backend.handle(method, path, query: query, body: body);
  }
}

enum _Action {
  decline('DELETE /friends/f-5'),
  social('DELETE /friends/f-5'),
  notification('DELETE /friends/f-5'),
  delete('POST /chats/c-dm-tika/messages/m-dm-tika-2/hide'),
  unsend('DELETE /chats/c-dm-tika/messages/m-dm-tika-2');

  const _Action(this.call);
  final String call;

  Widget get screen => switch (this) {
    decline => const FriendsScreen(),
    social => const Scaffold(body: InboxScreen()),
    notification => const NotificationsScreen(initialTab: 1),
    delete || unsend => const ChatScreen(chatId: 'c-dm-tika'),
  };

  Finder get row => switch (this) {
    decline || social => find.byKey(const ValueKey('friend-request-f-5')),
    notification => find.byKey(const ValueKey('notification-n-nadia-request')),
    delete || unsend => find.text(_mine),
  };

  Future<_Writes> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 917);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final writes = _Writes();
    await tester.pumpWidget(
      ProviderScope(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: writes.backend, live: writes),
          ),
          fixedLocation(),
        ],
        child: MaterialApp(
          theme: tikumTheme(),
          home: const Scaffold(),
          routes: {'/action': (_) => screen},
          initialRoute: '/action',
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (this == social) {
      await tester.tap(find.text('Friends'));
      await tester.pumpAndSettle();
    }
    expect(row, findsOneWidget);
    if (this == delete || this == unsend) {
      await tester.longPress(row);
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(this == delete ? 'Delete for me' : 'Unsend for everyone'),
      );
    } else {
      await tester.tap(find.text('Decline'));
    }
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(find.text('Undo'), findsOneWidget);
    expect(writes.calls, isEmpty);
    return writes;
  }
}

Future<void> _expire(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('replacing Undo sends once and leaves the next toast alone', (
    tester,
  ) async {
    final writes = await _Action.decline.start(tester);
    showTikumToast(tester.element(find.byType(FriendsScreen)), 'Next');
    await tester.pumpAndSettle();
    expect(find.text('Next'), findsOneWidget);
    expect(writes.calls, [_Action.decline.call]);
    await _expire(tester);
    expect(writes.calls, [_Action.decline.call]);
  });

  testWidgets('Undo wins even if the route disappears during dismissal', (
    tester,
  ) async {
    final writes = await _Action.decline.start(tester);
    final context = tester.element(find.byType(FriendsScreen));
    final route = ModalRoute.of(context)!;
    final navigator = Navigator.of(context);
    await tester.tap(find.text('Undo'));
    navigator.removeRoute(route);
    await tester.pumpAndSettle();
    expect(writes.calls, isEmpty);
  });

  testWidgets('a failed write on pop shows the error on the previous route', (
    tester,
  ) async {
    final writes = await _Action.decline.start(tester);
    writes.fail = true;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(writes.calls, [_Action.decline.call]);
    expect(find.text('Undo'), findsNothing);
    expect(find.text(_error), findsOneWidget);
  });

  // Android may close a hidden app: what waited for Undo was lost with it.
  testWidgets('hiding the app sends at once and takes Undo away', (
    tester,
  ) async {
    final writes = await _Action.unsend.start(tester);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(writes.calls, [_Action.unsend.call]);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    await _expire(tester);
    expect(writes.calls, [_Action.unsend.call]);
  });

  testWidgets('another open page of the chat hides the message too', (
    tester,
  ) async {
    final writes = await _Action.unsend.start(tester);
    // Message on the profile behind the chat's header opens a second page.
    Navigator.of(tester.element(find.byType(ChatScreen))).push(
      MaterialPageRoute<void>(
        builder: (_) => const ChatScreen(chatId: 'c-dm-tika'),
      ),
    );
    await tester.pumpAndSettle();
    expect(writes.calls, isEmpty);
    expect(find.text(_mine, skipOffstage: false), findsNothing);
  });

  testWidgets('a pending decline also hides Accept on the profile', (
    tester,
  ) async {
    final writes = await _Action.decline.start(tester);
    Navigator.of(tester.element(find.byType(FriendsScreen))).push(
      MaterialPageRoute<void>(
        builder: (_) => const OtherProfileScreen(userId: 'u-nadia'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Add friend'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Accept'), findsOneWidget);
    expect(writes.calls, isEmpty);
  });

  // 4 s is too short to find Undo with a screen reader.
  group('with a screen reader', () {
    void screenReader(WidgetTester tester) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }

    testWidgets('Undo waits, and leaving the app sends the write', (
      tester,
    ) async {
      screenReader(tester);
      final writes = await _Action.decline.start(tester);
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('Undo'), findsOneWidget);
      expect(writes.calls, isEmpty);

      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.idle();
      expect(writes.calls, [_Action.decline.call]);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
      expect(writes.calls, [_Action.decline.call]);
    });

    testWidgets('a toast goes with the page it belongs to', (tester) async {
      screenReader(tester);
      await _Action.decline.start(tester);
      final page = tester.element(find.byType(FriendsScreen));
      showTikumToast(page, 'Message unsent', actionLabel: 'Undo');
      await tester.pumpAndSettle();
      expect(find.text('Message unsent'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Message unsent'), findsNothing);
    });
  });

  for (final action in _Action.values) {
    group(action.name, () {
      testWidgets('Undo restores immediately without a write', (tester) async {
        final writes = await action.start(tester);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(action.row, findsOneWidget);
        await _expire(tester);
        expect(writes.calls, isEmpty);
      });

      testWidgets('timeout sends exactly once', (tester) async {
        final writes = await action.start(tester);
        await _expire(tester);
        expect(writes.calls, [action.call]);
        if (action == _Action.notification) {
          // The API keeps the history card, without the request actions.
          expect(find.text('Decline'), findsNothing);
        } else {
          expect(action.row, findsNothing);
        }
      });

      testWidgets('failure restores the row and shows the error', (
        tester,
      ) async {
        final writes = await action.start(tester);
        writes.fail = true;
        await _expire(tester);
        expect(writes.calls, [action.call]);
        expect(action.row, findsOneWidget);
        expect(find.text(_error), findsOneWidget);
      });

      testWidgets('popping closes Undo and sends exactly once', (tester) async {
        final writes = await action.start(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(writes.calls, [action.call]);
        expect(find.text('Undo'), findsNothing);
        await _expire(tester);
        expect(writes.calls, [action.call]);
      });
    });
  }
}
