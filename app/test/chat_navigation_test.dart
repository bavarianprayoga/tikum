import 'dart:async' show Completer, unawaited;
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io' show Directory, File;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/auth/auth_state.dart' show sampleUserId;
import 'package:tikum/core/local_store.dart';
import 'package:tikum/core/models/models.dart' show asJson, asJsonList;
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/chats/chat_screen.dart';

import 'test_app.dart';

/// Answers from the sample backend after 200 ms and records the requests.
/// Home's sessions come without their chat while [hidesChats].
class _Network implements ApiTransport {
  _Network(this._backend);

  final SampleBackend _backend;
  final requests = <String>[];
  bool hidesChats = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    requests.add('$method $path');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final json = await _backend.handle(method, path, query: query, body: body);
    if (path != '/home' || !hidesChats) return json;
    return {
      ...asJson(json),
      'happening_now': {
        ...asJson(asJson(json)['happening_now']),
        'chat_room_id': null,
      },
    };
  }
}

/// The sample backend, where Sari is no friend when [withoutSari].
SampleBackend _backend({bool withoutSari = false}) => SampleBackend(
  loadAsset: (key) async {
    final text = File(key).readAsStringSync();
    if (!withoutSari || !key.endsWith('/friendships.json')) return text;
    return jsonEncode([
      for (final f in asJsonList(jsonDecode(text)))
        if (f['requester_id'] != 'u-sari' && f['addressee_id'] != 'u-sari') f,
    ]);
  },
);

/// Opens the app, then the pages at [locations] over each other.
Future<_Network> _pump(
  WidgetTester tester, {
  List<String> locations = const [],
  bool withoutSari = false,
  bool hidesChats = false,
}) async {
  final backend = _backend(withoutSari: withoutSari);
  final network = _Network(backend)..hidesChats = hidesChats;
  await pumpTikumApp(
    tester,
    api: TikumApi(backend: backend, live: network),
  );
  for (final location in locations) {
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    location == '/inbox'
        ? router.go(location)
        : unawaited(router.push(location));
    await tester.pumpAndSettle();
  }
  network.requests.clear();
  return network;
}

/// Taps [button] [taps] times at once. Returns what was asked before the
/// chat opened, and how long that took in milliseconds.
Future<(List<String>, int)> _tap(
  WidgetTester tester,
  _Network network,
  Finder button, {
  int taps = 1,
}) async {
  final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
  for (var i = 0; i < taps; i++) {
    await tester.tap(button);
  }
  var waited = 0;
  while (!router.state.matchedLocation.startsWith('/chat/') && waited < 2000) {
    await tester.pump(const Duration(milliseconds: 10));
    waited += 10;
  }
  final asked = [
    for (final r in network.requests)
      // The open chat's own.
      if (!r.startsWith('GET /chats/')) r,
  ];
  // What the chat asks for answers one after another.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await tester.pumpAndSettle();
  return (asked, waited);
}

/// The chats open over each other.
Iterable<String> _chats(WidgetTester tester) => tester
    .widgetList<ChatScreen>(find.byType(ChatScreen, skipOffstage: false))
    .map((c) => c.chatId);

void main() {
  group('Happening now', () {
    final openChat = find.text('Open chat');

    testWidgets('opens its chat without asking', (tester) async {
      final network = await _pump(tester);
      final (asked, waited) = await _tap(tester, network, openChat);
      expect(asked, isEmpty);
      expect(waited, 0);
      expect(_chats(tester), hasLength(1));
    });

    testWidgets('asks for a chat it does not know', (tester) async {
      final network = await _pump(tester, hidesChats: true);
      final (asked, waited) = await _tap(tester, network, openChat);
      expect(asked, [startsWith('GET /sessions/')]);
      expect(waited, 200);
      expect(_chats(tester), hasLength(1));
    });

    testWidgets('opens one chat for two quick taps', (tester) async {
      final network = await _pump(tester);
      await _tap(tester, network, openChat, taps: 2);
      expect(_chats(tester), hasLength(1));
    });
  });

  group('a direct chat', () {
    Finder message(String name) => find.bySemanticsLabel('Message $name');

    testWidgets('with a friend in the loaded chats opens without asking', (
      tester,
    ) async {
      final network = await _pump(tester, locations: ['/inbox', '/friends']);
      final (asked, waited) = await _tap(tester, network, message('Sari'));
      expect(asked, isEmpty);
      expect(waited, 0);
      expect(_chats(tester), ['c-dm-sari']);
    });

    testWidgets('opens once for two quick taps', (tester) async {
      final network = await _pump(tester, locations: ['/inbox', '/friends']);
      await _tap(tester, network, message('Sari'), taps: 2);
      expect(_chats(tester), ['c-dm-sari']);
    });

    testWidgets('from New message opens once for two quick taps', (
      tester,
    ) async {
      final network = await _pump(
        tester,
        locations: ['/inbox', '/new-message'],
      );
      final (asked, _) = await _tap(
        tester,
        network,
        find.text('Sari').last,
        taps: 2,
      );
      expect(asked, isEmpty);
      expect(_chats(tester), ['c-dm-sari']);
    });

    testWidgets('with a friend I have no chat with asks', (tester) async {
      final network = await _pump(tester, locations: ['/inbox', '/friends']);
      final (asked, waited) = await _tap(tester, network, message('Dimas'));
      expect(asked, ['POST /chats']);
      expect(waited, 200);
      expect(_chats(tester), hasLength(1));
    });

    // The API refuses it once one of us blocked the other, which ends the
    // friendship.
    testWidgets('with someone who is no friend asks', (tester) async {
      final network = await _pump(
        tester,
        locations: ['/inbox', '/user/u-sari'],
        withoutSari: true,
      );
      final (asked, _) = await _tap(tester, network, find.text('Message'));
      expect(asked, ['POST /chats']);
      expect(_chats(tester), ['c-dm-sari']);
    });

    testWidgets('asks while the chats have not loaded, and leaves them', (
      tester,
    ) async {
      final network = await _pump(tester, locations: ['/friends']);
      final (asked, _) = await _tap(tester, network, message('Sari'));
      expect(asked, ['POST /chats']);
      expect(network.requests, isNot(contains('GET /chats')));
      expect(_chats(tester), ['c-dm-sari']);
    });

    // The friendship may have ended since the copy was kept.
    test('asks while the chats are the device copy', () async {
      final root = Directory.systemTemp.createTempSync('tikum_store');
      addTearDown(() => root.deleteSync(recursive: true));
      final backend = _backend();
      final network = _Network(backend);
      final store = LocalStore(root, sampleUserId);
      final active = await backend.handle(
        'GET',
        '/chats',
        query: {'filter': 'active'},
      );
      await store.write('chats', asJson(active)['items']);
      final container = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: backend, live: network),
          ),
          localStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);

      final copy = Completer<void>();
      container.listen(chatsProvider, (_, next) {
        if (next.hasValue && !copy.isCompleted) copy.complete();
      });
      await copy.future;
      expect(container.read(chatsProvider.notifier).showsCopy, isTrue);

      final actions = container.read(chatActionsProvider);
      expect(await actions.openDirect('u-sari'), 'c-dm-sari');
      expect(network.requests, contains('POST /chats'));
      await container.read(chatsProvider.future);
    });
  });
}
