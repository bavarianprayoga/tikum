import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import 'chat_server.dart';

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

/// [text]'s bubble is in the list's part of the screen, and seen.
void _expectInView(WidgetTester tester, String text) {
  final bubble = find.descendant(
    of: find.byType(ListView),
    matching: find.text(text),
  );
  expect(bubble, findsOneWidget);
  final list = tester.getRect(find.byType(ListView));
  final rect = tester.getRect(bubble);
  expect(rect.top, greaterThanOrEqualTo(list.top));
  expect(rect.bottom, lessThanOrEqualTo(list.bottom));
  final fade = tester.widget<FadeTransition>(
    find
        .ancestor(
          of: find.byType(ListView),
          matching: find.byType(FadeTransition),
        )
        .first,
  );
  expect(fade.opacity.value, 1);
}

ChatServer _readServer(int count) => ChatServer(count)..readBy('u-alvin');

void main() {
  // Audit finding 8: every jump went towards older messages, so one to a
  // newer message ran to the oldest and stopped there.
  testWidgets('the pinned message is found below what is on screen', (
    tester,
  ) async {
    final server = _readServer(120)..pinned = 'm-117';
    await pumpServerChat(tester, server);
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      _position(tester).jumpTo(_position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(find.text('Message 117'), findsOneWidget); // the bar only

    await tester.tap(find.byType(TikumPinnedMessage));
    await tester.pumpAndSettle();
    _expectInView(tester, 'Message 117');
  });

  testWidgets('the pinned message is found far above what is loaded, and '
      'the list is not seen on its way there', (tester) async {
    final server = _readServer(400)..pinned = 'm-150';
    await pumpServerChat(tester, server);
    await tester.pumpAndSettle();
    final position = _position(tester);
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.byType(ListView),
            matching: find.byType(FadeTransition),
          )
          .first,
    );

    await tester.tap(find.byType(TikumPinnedMessage));
    var moved = 0;
    var last = position.pixels;
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (position.pixels != last) {
        moved++;
        expect(fade.opacity.value, lessThan(0.2));
      }
      last = position.pixels;
    }
    expect(moved, greaterThan(0));
    await tester.pumpAndSettle();
    _expectInView(tester, 'Message 150');
  });

  // The divider's fade cancelled the jump's, which then never ended: no
  // later jump did anything.
  testWidgets('a jump while the unread messages load gets there, and so does '
      'the next one', (tester) async {
    final server = ChatServer(300)
      ..readBy('u-alvin', 'm-179')
      ..pinned = 'm-150'
      ..holdOnly = 'before';
    final hold = server.hold = Completer<void>();
    await pumpServerChat(tester, server);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byType(TikumPinnedMessage));
    await tester.pump(const Duration(milliseconds: 50));
    hold.complete();
    await tester.pumpAndSettle();

    _position(tester).jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TikumPinnedMessage));
    await tester.pumpAndSettle();
    _expectInView(tester, 'Message 150');
  });

  testWidgets('the unread divider comes after all when a page back to it '
      'failed at first', (tester) async {
    final server = ChatServer(200)
      ..readBy('u-alvin', 'm-79')
      ..brokenOlder = true;
    final events = await pumpServerChat(tester, server);
    await tester.pumpAndSettle();
    expect(find.byType(TikumUnreadDivider), findsNothing);
    expect(server.writes.where((w) => w.$2.endsWith('/read')), isNotEmpty);

    server.brokenOlder = false;
    events.onRoomChange();
    await tester.pumpAndSettle();
    // Someone reading the newest messages stays there.
    _expectInView(tester, 'Message 199');
    final divider = find.text('60 unread messages');
    for (var i = 0; i < 30 && divider.evaluate().isEmpty; i++) {
      _position(tester).jumpTo(_position(tester).pixels + 600);
      await tester.pumpAndSettle();
    }
    expect(divider, findsOneWidget);
  });

  testWidgets('a chat that loads under another page is read once it is in '
      'view', (tester) async {
    final server = ChatServer(20)..broken = true;
    final events = await pumpServerChat(tester, server);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    final navigator = Navigator.of(tester.element(find.byType(ChatScreen)));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Text('Another page')),
      ),
    );
    await tester.pumpAndSettle();
    server
      ..broken = false
      ..clear();
    events.onRoomChange();
    await tester.pumpAndSettle();
    Iterable<Object> reads() =>
        server.writes.where((w) => w.$2.endsWith('/read'));
    expect(server.messageGets, isNotEmpty);
    expect(reads(), isEmpty);

    navigator.pop();
    await tester.pumpAndSettle();
    expect(reads(), hasLength(1));
  });

  group('a change in the room', () {
    final readTime = DateTime.utc(2025, 11, 14, 11, 30, 0, 123, 456);
    final reactTime = readTime.add(const Duration(seconds: 1));

    /// The open chat, read by me, with my 'Message 19' as the newest.
    Future<(ChatServer, ChatEvents)> open(WidgetTester tester) async {
      final server = _readServer(20);
      final events = await pumpServerChat(tester, server);
      await tester.pumpAndSettle();
      server.clear();
      return (server, events);
    }

    /// The room and the messages were asked for this many times.
    void expectGets(ChatServer server, {int room = 1, required int messages}) {
      expect(server.roomGets, room, reason: 'room');
      expect(server.messageGets, hasLength(messages), reason: 'messages');
      server.clear();
    }

    testWidgets('that is a read loads the room alone, and the lists', (
      tester,
    ) async {
      final (server, events) = await open(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      final lists = [chatsProvider, chatRequestsProvider];
      for (final list in lists) {
        addTearDown(container.listen(list, (_, _) {}).close);
      }
      await tester.pumpAndSettle();
      server.clear();
      String? status() => container
          .read(chatMessagesProvider(ChatServer.room))
          .requireValue
          .last
          .status;
      expect(status(), 'sent');

      server.readAt('u-tika', readTime);
      events.onRoomChange(readTime);
      await tester.pumpAndSettle();
      expect(status(), 'read');
      // Active, archived and requests.
      expect(server.gets.where((g) => g.$1 == '/chats'), hasLength(3));
      expectGets(server, messages: 0);
    });

    testWidgets('that is my own read loads the room alone', (tester) async {
      final (server, events) = await open(tester);
      server.readAt('u-alvin', readTime);
      events.onRoomChange(readTime);
      await tester.pumpAndSettle();
      expectGets(server, messages: 0);
    });

    testWidgets('that is a reaction loads the messages too', (tester) async {
      final (server, events) = await open(tester);
      server
        ..readAt('u-tika', readTime)
        ..react('m-19', 'u-tika', '🔥');
      events.onRoomChange(reactTime);
      await tester.pumpAndSettle();
      expect(find.text('🔥'), findsOneWidget);
      expectGets(server, messages: 1);
    });

    testWidgets('without a time loads both', (tester) async {
      final (server, events) = await open(tester);
      server.readAt('u-tika', readTime);
      events.onRoomChange();
      await tester.pumpAndSettle();
      expectGets(server, messages: 1);
    });

    testWidgets('that waited with a read is not taken for one', (tester) async {
      final (server, events) = await open(tester);
      server.readAt('u-tika', readTime);
      events.onRoomChange(readTime);
      // Both wait for the first one's answer.
      server.react('m-19', 'u-tika', '🔥');
      events
        ..onRoomChange(readTime)
        ..onRoomChange(reactTime);
      await tester.pumpAndSettle();
      expect(find.text('🔥'), findsOneWidget);
      expectGets(server, room: 2, messages: 1);
    });

    testWidgets("that comes during a read's load gets its own", (tester) async {
      final (server, events) = await open(tester);
      server.readAt('u-tika', readTime);
      final hold = server.hold = Completer<void>();
      events.onRoomChange(readTime);
      await tester.pump();
      server.react('m-19', 'u-tika', '🔥');
      events.onRoomChange(reactTime);
      server.hold = null;
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('🔥'), findsOneWidget);
      expectGets(server, room: 2, messages: 1);
    });

    testWidgets('loads the messages although the room fails', (tester) async {
      final (server, events) = await open(tester);
      server
        ..readAt('u-tika', readTime)
        ..brokenRoom = true;
      events.onRoomChange(readTime);
      await tester.pumpAndSettle();
      expect(server.messageGets, hasLength(1));
    });

    // Their photos' links last an hour.
    testWidgets('loads messages from 50 minutes ago again', (tester) async {
      final (server, events) = await open(tester);
      final opened = tikumNow();
      addTearDown(() => debugTikumNowOverride = null);
      server.readAt('u-tika', readTime);
      for (final (minutes, messages) in [(49, 0), (51, 1), (100, 0)]) {
        debugTikumNowOverride = opened.add(Duration(minutes: minutes));
        events.onRoomChange(readTime);
        await tester.pumpAndSettle();
        expectGets(server, messages: messages);
      }
    });
  });

  testWidgets('scrolling up loads the pages before', (tester) async {
    final server = _readServer(100);
    await pumpServerChat(tester, server);
    await tester.pumpAndSettle();
    expect(server.messageGets, hasLength(1));
    for (var i = 0; i < 6; i++) {
      _position(tester).jumpTo(_position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
    }
    _expectInView(tester, 'Message 0');
  });

  testWidgets('the unread divider is found further back than the first page', (
    tester,
  ) async {
    final server = ChatServer(200)..readBy('u-alvin', 'm-79');
    await pumpServerChat(tester, server);
    await tester.pumpAndSettle();
    expect(find.text('60 unread messages'), findsOneWidget);
    _expectInView(tester, 'Message 80');
  });

  testWidgets('a chat that cannot load says so only after trying again by '
      'itself, and Try again loads it', (tester) async {
    final server = _readServer(10)..broken = true;
    await pumpServerChat(tester, server);
    const error = "Couldn't load this chat";
    // tikumRetry: after 0.2, 0.4 and 0.8 s.
    for (var i = 0; i < 13; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(error), findsNothing);
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(error), findsOneWidget);

    server.broken = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text(error), findsNothing);
    _expectInView(tester, 'Message 9');
  });

  // Started offline on the device copy; the first subscription is the sign
  // that there is a connection.
  testWidgets('the device copy catches up once online, without coming in', (
    tester,
  ) async {
    final server = _readServer(60);
    final store = MemoryStore();
    final overrides = [localStoreProvider.overrideWithValue(store)];
    await pumpServerChat(tester, server, overrides: overrides);
    await tester.pumpAndSettle();

    server.offline = true;
    final events = await pumpServerChat(tester, server, overrides: overrides);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    _expectInView(tester, 'Message 59');

    server
      ..offline = false
      ..write('u-tika', 'One more')
      ..write('u-tika', 'And another');
    events.onRoomChange(); // the first subscription
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    _expectInView(tester, 'And another');
    expect(find.text('2 unread messages'), findsOneWidget);
    expect(find.byType(TikumMessageEntrance), findsNothing);
  });

  testWidgets('an arriving message pushes the others up step by step', (
    tester,
  ) async {
    final server = _readServer(60);
    final events = await pumpServerChat(tester, server);
    await tester.pumpAndSettle();
    double bottom() => tester.getRect(find.text('Message 59')).bottom;
    final before = bottom();
    final id = server.write('u-tika', 'One\nTwo\nThree\nFour')['id'];
    events.onMessage(id! as String);
    final steps = <double>{};
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      steps.add(bottom());
    }
    await tester.pumpAndSettle();
    expect(bottom(), lessThan(before));
    expect(steps.length, greaterThan(5));
  });

  // Rows are built again when they scroll back into view.
  testWidgets('a message comes in once, and older pages do not', (
    tester,
  ) async {
    final server = _readServer(100);
    final events = await pumpServerChat(tester, server);
    await tester.pumpAndSettle();
    expect(find.byType(TikumMessageEntrance), findsNothing);
    events.onMessage(server.write('u-tika', 'Hello there')['id']! as String);
    await tester.pumpAndSettle();
    expect(find.byType(TikumMessageEntrance), findsOneWidget);

    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Hello there'), findsNothing);
    expect(find.byType(TikumMessageEntrance), findsNothing);
    _position(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('Hello there'), findsOneWidget);
    expect(find.byType(TikumMessageEntrance), findsNothing);
  });

  testWidgets("someone typing and an upload's progress don't rebuild the "
      'messages', (tester) async {
    final events = await pumpServerChat(tester, _readServer(20));
    await tester.pumpAndSettle();
    final list = tester.widget(find.byType(ListView));
    events.onTyping('u-tika', true);
    await tester.pump();
    expect(find.text('Tika is typing…'), findsOneWidget);
    expect(tester.widget(find.byType(ListView)), same(list));
    final upload = ProviderScope.containerOf(
      tester.element(find.byType(ChatScreen)),
    ).read(chatUploadProvider(ChatServer.room).notifier);
    upload.report(0.5, 'Uploading 1 of 1…');
    await tester.pump();
    expect(find.text('Uploading 1 of 1…'), findsOneWidget);
    expect(tester.widget(find.byType(ListView)), same(list));
    upload.done();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Tika is typing…'), findsNothing);
  });
}
