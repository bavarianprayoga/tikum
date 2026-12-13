import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/chat_tools_screens.dart';
import 'package:tikum/features/chats/inbox_screen.dart';

import 'test_app.dart';

/// Answers from the sample backend and records every request as
/// `METHOD /path`, with its query and body.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final calls = <String>[];
  final queries = <Map<String, String>?>[];
  final bodies = <Object?>[];

  List<Object?> bodiesOf(String call) => [
    for (var i = 0; i < calls.length; i++)
      if (calls[i] == call) bodies[i],
  ];

  List<Map<String, String>?> queriesOf(String call) => [
    for (var i = 0; i < calls.length; i++)
      if (calls[i] == call) queries[i],
  ];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    calls.add('$method $path');
    queries.add(query);
    bodies.add(body);
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// The Inbox, the chat and its Search and Media pages as Alvin, with a
/// stand-in for the viewer.
Future<_Transport> _pump(WidgetTester tester, String location) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/inbox',
        builder: (context, state) => const Scaffold(body: InboxScreen()),
      ),
      GoRoute(
        path: '/chat/:id',
        builder: (context, state) => ChatScreen(
          key: ValueKey('chat-${state.pathParameters['id']}'),
          chatId: state.pathParameters['id']!,
        ),
      ),
      GoRoute(
        path: '/chat/:id/search',
        builder: (context, state) =>
            ChatSearchScreen(chatId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/chat/:id/media',
        builder: (context, state) =>
            ChatMediaScreen(chatId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/chat/:id/media/:messageId/:index',
        builder: (context, state) => Scaffold(
          body: Text(
            'Viewer ${state.pathParameters['messageId']} '
            '${state.pathParameters['index']}',
          ),
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
        fixedLocation(),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp).first));

/// Opens the chat's ⋯ options and picks [label].
Future<void> _chatOption(WidgetTester tester, String label) async {
  await tester.tap(
    find.byWidgetPredicate((w) => w is TikumIcon && w.icon == TikumIcons.more),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

/// Long-presses the Inbox row titled [title].
Future<void> _holdRow(WidgetTester tester, String title) async {
  await tester.ensureVisible(find.text(title).first);
  await tester.pumpAndSettle();
  await tester.longPress(find.text(title).first);
  await tester.pumpAndSettle();
}

/// The Inbox's Messages rows above the Archived header, by title.
List<String> _activeTitles(WidgetTester tester) {
  final header = find.text('Archived');
  final headerY = header.evaluate().isEmpty
      ? double.infinity
      : tester.getTopLeft(header).dy;
  final rows = find.byType(TikumChatRow);
  return [
    for (var i = 0; i < rows.evaluate().length; i++)
      if (tester.getTopLeft(rows.at(i)).dy < headerY)
        tester.widget<TikumChatRow>(rows.at(i)).title,
  ];
}

/// The keys of the search results, top to bottom.
List<String> _resultKeys(WidgetTester tester) => [
  for (final w in tester.widgetList(find.byType(InkWell)))
    if (w.key case ValueKey<String>(:final value)
        when value.startsWith('search-'))
      value,
];

void main() {
  group('search', () {
    testWidgets('lists matches newest first and opens one in the chat', (
      tester,
    ) async {
      final transport = await _pump(tester, '/chat/c-sunmori');
      await _chatOption(tester, 'Search');
      expect(find.byType(ChatSearchScreen), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'p');
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        transport
            .queriesOf('GET /chats/c-sunmori/messages')
            .where((q) => q?['q'] != null),
        isEmpty,
      );

      await tester.enterText(find.byType(TextField), 'puncak');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        transport.queriesOf('GET /chats/c-sunmori/messages').last,
        containsPair('q', 'puncak'),
      );
      expect(_resultKeys(tester), ['search-m-sunmori-7', 'search-m-sunmori-5']);

      await tester.tap(find.byKey(const ValueKey('search-m-sunmori-7')));
      await tester.pumpAndSettle();
      expect(find.byType(ChatSearchScreen), findsNothing);
      expect(find.byType(ChatScreen), findsOneWidget);
    });

    testWidgets('no match says so', (tester) async {
      await _pump(tester, '/chat/c-sunmori');
      await _chatOption(tester, 'Search');
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('No messages found'), findsOneWidget);
    });

    test('the sample pages matches with before', () async {
      final api = fileBackedApi();
      final first = asJson(
        await api.get(
          '/chats/c-sunmori/messages',
          query: {'q': 'un', 'limit': '2'},
        ),
      );
      final items = asItems(first);
      expect(items, hasLength(2));
      final next = nextCursorOf(first);
      expect(next, items.last['id']);
      final second = asItems(
        await api.get(
          '/chats/c-sunmori/messages',
          query: {'q': 'un', 'limit': '2', 'before': next!},
        ),
      );
      expect([for (final m in items) m['id']], ['m-sunmori-8', 'm-sunmori-7']);
      expect([for (final m in second) m['id']], ['m-sunmori-5', 'm-sunmori-4']);
      await expectLater(
        api.get('/chats/c-sunmori/messages', query: {'q': 'u '}),
        throwsA(isA<TikumApiException>()),
      );
    });
  });

  group('media', () {
    testWidgets('a grid of the chat photos and videos opens the viewer', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, '/chat/c-dm-sari');
      await _chatOption(tester, 'Media');
      expect(find.byType(ChatMediaScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('media-a-dm-sari-1-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('media-a-dm-sari-1-2')), findsOneWidget);
      expect(find.text('0:12'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'^Video, 0:12, from Alvin')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('media-a-dm-sari-1-2')));
      await tester.pumpAndSettle();
      expect(find.text('Viewer m-dm-sari-1 1'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a chat without media says so', (tester) async {
      await _pump(tester, '/chat/c-sunmori');
      await _chatOption(tester, 'Media');
      expect(find.text('No photos or videos yet'), findsOneWidget);
    });
  });

  group('pin and archive chats', () {
    testWidgets('pinning puts the chat on top with a pin', (tester) async {
      final transport = await _pump(tester, '/inbox');
      expect(_activeTitles(tester).first, isNot('Tika'));

      await _holdRow(tester, 'Tika');
      expect(find.text('Archive chat'), findsOneWidget);
      await tester.tap(find.text('Pin chat'));
      await tester.pumpAndSettle();

      expect(transport.bodiesOf('PATCH /chats/c-dm-tika'), [
        {'is_pinned': true},
      ]);
      expect(find.text('Chat pinned'), findsOneWidget);
      expect(_activeTitles(tester).first, 'Tika');
      final row = tester.widget<TikumChatRow>(
        find.byKey(const ValueKey('chat-c-dm-tika')),
      );
      expect(row.pinned, isTrue);
    });

    testWidgets('a fourth pin is refused', (tester) async {
      await _pump(tester, '/inbox');
      final actions = _container(tester).read(chatActionsProvider);
      for (final id in ['c-s1', 'c-sunmori', 'c-dm-raka']) {
        await actions.setPinned(id, true);
      }
      await tester.pumpAndSettle();

      await _holdRow(tester, 'Tika');
      await tester.tap(find.text('Pin chat'));
      await tester.pumpAndSettle();
      expect(find.text('You can pin up to 3 chats.'), findsOneWidget);
    });

    testWidgets('archiving moves the chat to Archived and off the badge, '
        'and only Unarchive brings it back', (tester) async {
      final transport = await _pump(tester, '/inbox');
      final container = _container(tester);
      final before = await container.read(unreadChatsCountProvider.future);

      await _holdRow(tester, 'Sunmori Crew');
      await tester.tap(find.text('Archive chat'));
      await tester.pumpAndSettle();

      expect(transport.bodiesOf('PATCH /chats/c-sunmori'), [
        {'is_archived_for_me': true},
      ]);
      expect(
        find.text(
          "Chat archived. You won't get notifications unless you're "
          'mentioned.',
        ),
        findsOneWidget,
      );
      expect(_activeTitles(tester), isNot(contains('Sunmori Crew')));
      expect(find.text('Sunmori Crew'), findsOneWidget);
      expect(await container.read(unreadChatsCountProvider.future), before - 1);

      await _holdRow(tester, 'Sunmori Crew');
      expect(find.text('Pin chat'), findsNothing);
      await tester.tap(find.text('Unarchive chat'));
      await tester.pumpAndSettle();
      expect(_activeTitles(tester), contains('Sunmori Crew'));
    });

    testWidgets('an archived session chat has no options', (tester) async {
      await _pump(tester, '/inbox');
      final archived = tester
          .widgetList<TikumChatRow>(find.byType(TikumChatRow))
          .where((r) => r.preview.startsWith('Read-only'));
      expect(archived, isNotEmpty);
      expect(archived.every((r) => r.onLongPress == null), isTrue);
    });

    testWidgets('a chat I archived can still be written in', (tester) async {
      await _pump(tester, '/inbox');
      await _container(tester)
          .read(chatActionsProvider)
          .setArchivedForMe('c-dm-tika', true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tika'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('share a location', () {
    testWidgets('the picked point goes out with its address and name', (
      tester,
    ) async {
      final transport = await _pump(tester, '/chat/c-dm-tika');
      final semantics = tester.ensureSemantics();
      await tester.tap(
        find.bySemanticsLabel('Attach photos, videos or a location'),
      );
      semantics.dispose();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Location'));
      await tester.pumpAndSettle();

      expect(find.text('Share location'), findsOneWidget);
      expect(transport.calls, contains('GET /places/reverse-geocode'));
      expect(find.text('Address not found'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'North gate');
      await tester.tap(find.text('Send location'));
      await tester.pumpAndSettle();

      final body =
          transport.bodiesOf('POST /chats/c-dm-tika/messages').single!
              as Map<String, Object?>;
      final location = body['location']! as Map<String, Object?>;
      expect(location['name'], 'North gate');
      expect(location['address'], isA<String>());
      expect(location['lat'], isA<double>());
      expect(body.containsKey('attachments'), isFalse);
      expect(find.text('North gate'), findsOneWidget);
    });

    testWidgets('the bubble opens Google Maps', (tester) async {
      final launcher = installFakeLauncher();
      await _pump(tester, '/chat/c-s19');
      expect(find.text('Seduh Lab'), findsOneWidget);

      await tester.tap(find.byType(TikumLocationCard));
      await tester.pumpAndSettle();
      expect(launcher.launched, [
        'https://www.google.com/maps/search/?api=1&query=-6.2441,106.7809',
      ]);
    });

    testWidgets('forwarding a location sends the point again', (tester) async {
      final transport = await _pump(tester, '/chat/c-s19');
      await tester.longPress(find.byType(TikumLocationCard));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forward'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('forward-c-dm-tika')));
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();

      final body =
          transport.bodiesOf('POST /chats/c-dm-tika/messages').single!
              as Map<String, Object?>;
      expect(body['is_forwarded'], isTrue);
      expect(body['location'], containsPair('name', 'Seduh Lab'));
    });

    test('previews and quotes read "📍 name"', () {
      final sender = {'id': 'u-1', 'username': 'bima', 'name': 'Bima'};
      final preview = MessagePreview.fromJson({
        'id': 'm',
        'sender_id': 'u-1',
        'content': null,
        'location': {'lat': -6.2, 'lng': 106.8, 'name': 'GOR Bintaro'},
        'sent_at': '2025-11-14T10:00:00+07:00',
      });
      expect(preview.text, '📍 GOR Bintaro');
      final quote = MessageQuote.fromJson({
        'id': 'm',
        'sender': sender,
        'content': null,
        'location': {'lat': -6.2, 'lng': 106.8},
      });
      expect(quote.text, '📍 Location');
      final captioned = MessageQuote.fromJson({
        'id': 'm',
        'sender': sender,
        'content': 'North gate',
        'location': {'lat': -6.2, 'lng': 106.8},
      });
      expect(captioned.text, 'North gate');
    });
  });
}
