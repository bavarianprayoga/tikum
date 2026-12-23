import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';

import 'chat_server.dart';

/// The chat's providers against [server], listened to as an open chat does.
Future<ProviderContainer> _open(ChatServer server) async {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      apiProvider.overrideWithValue(
        TikumApi(backend: server.backend, live: server),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(chatMessagesProvider(ChatServer.room), (_, _) {});
  await container.read(chatMessagesProvider(ChatServer.room).future);
  server.clear();
  return container;
}

ChatMessagesNotifier _notifier(ProviderContainer container) =>
    container.read(chatMessagesProvider(ChatServer.room).notifier);

List<ChatMessage> _shown(ProviderContainer container) =>
    container.read(chatMessagesProvider(ChatServer.room)).requireValue;

List<String> _ids(ProviderContainer container) => [
  for (final m in _shown(container)) m.id,
];

void main() {
  test('an older page that loads during a reload stays', () async {
    final server = ChatServer(300);
    final container = await _open(server);
    final hold = server.hold = Completer<void>();
    final reload = container.read(chatActionsProvider).reload(ChatServer.room);
    await pumpEventQueue();
    server.hold = null;
    final older = _notifier(container).loadOlder();
    await pumpEventQueue();
    hold.complete();
    await Future.wait([reload, older]);
    await pumpEventQueue();
    expect(_ids(container), server.ids.sublist(240));
  });

  test('a message on its own is there although the chat loaded again '
      'meanwhile', () async {
    final server = ChatServer(300);
    final container = await _open(server);
    server.holdOnly = 'around';
    final hold = server.hold = Completer<void>();
    final one = _notifier(container).loadOne('m-5');
    await pumpEventQueue();
    await container.read(chatActionsProvider).reload(ChatServer.room);
    hold.complete();
    expect((await one)?.content, 'Message 5');
  });

  test(
    'no gap after a reconnect, and what changed meanwhile is there',
    () async {
      final server = ChatServer(300);
      final container = await _open(server);
      for (var i = 0; i < 250; i++) {
        server.write('u-tika', 'While away $i');
      }
      server.unsend('m-290');

      await container.read(chatActionsProvider).reload(ChatServer.room);

      final ids = _ids(container);
      expect(ids, server.ids.sublist(server.ids.indexOf(ids.first)));
      expect(
        _shown(container).firstWhere((m) => m.id == 'm-290').isUnsent,
        isTrue,
      );
    },
  );

  test('messages that come one on another leave no gap', () async {
    final server = ChatServer(300);
    final container = await _open(server);
    final hold = server.hold = Completer<void>();
    for (var i = 0; i < 4; i++) {
      final id = server.write('u-tika', 'Message $i')['id']! as String;
      unawaited(_notifier(container).loadNewer(id));
      await pumpEventQueue();
      if (i == 1) {
        unawaited(container.read(chatActionsProvider).reload(ChatServer.room));
      }
    }
    server.hold = null;
    hold.complete();
    await pumpEventQueue();
    final ids = _ids(container);
    expect(ids, server.ids.sublist(server.ids.indexOf(ids.first)));
  });

  test('a failed load of a new message keeps the messages, and the next one '
      'works', () async {
    final server = ChatServer(300);
    final container = await _open(server);
    server.offline = true;
    final id = server.write('u-tika', 'New')['id']! as String;
    unawaited(_notifier(container).loadNewer(id));
    await pumpEventQueue();
    final chat = chatMessagesProvider(ChatServer.room);
    expect(container.read(chat).hasError, isTrue);
    expect(_ids(container), server.ids.sublist(270, 300));

    server.offline = false;
    await container.read(chatActionsProvider).reload(ChatServer.room);
    expect(container.read(chat).hasError, isFalse);
    expect(_ids(container).last, id);
  });
}
