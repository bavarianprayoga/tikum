import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/labels.dart' show TikumBadge;
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/chat_tools_screens.dart';
import 'package:tikum/features/chats/forward_screen.dart';
import 'package:tikum/features/chats/inbox_screen.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';
import 'package:tikum/features/chats/message_requests_screen.dart';
import 'package:tikum/features/chats/new_message_screen.dart';
import 'package:tikum/features/chats/share_location_screen.dart';
import 'package:tikum/features/sessions/location_screens.dart'
    show LocationMapCallbacks;

import 'test_app.dart';

/// Answers from the sample backend and records every request as
/// `METHOD /path`, with its query and body.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final calls = <String>[];
  final queries = <Map<String, String>?>[];
  final bodies = <Object?>[];

  /// Searches come in pages of 2, so they have later pages.
  bool smallPages = false;

  /// A search's later pages fail.
  bool failLaterPages = false;

  /// A search answers a page whose message the app can't read.
  bool unreadablePages = false;

  /// Requests with a `q` wait for this.
  Completer<void>? holdSearch;

  /// Everything fails.
  bool offline = false;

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
    final q = smallPages && query?['q'] != null
        ? {...query!, 'limit': '2'}
        : query;
    calls.add('$method $path');
    queries.add(q);
    bodies.add(body);
    if (offline) throw const TikumApiException(404, 'Not now');
    if (q?['q'] != null) await holdSearch?.future;
    if (failLaterPages && q?['before'] != null) {
      throw const TikumApiException(503, "Couldn't load more messages.");
    }
    if (unreadablePages && q?['q'] != null) {
      return <String, Object?>{
        'items': [
          {'id': 'm-broken'},
        ],
        'next_cursor': null,
      };
    }
    return _backend.handle(method, path, query: q, body: body);
  }
}

/// The Inbox, the chat and its Search and Media pages as Alvin, with a
/// stand-in for the viewer.
Future<_Transport> _pump(
  WidgetTester tester,
  String location, {
  bool offline = false,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _Transport(backend)..offline = offline;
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
      GoRoute(
        path: '/viewer',
        builder: (context, state) =>
            const MediaViewerScreen(chatId: 'c-s1', messageId: 'm-s1-5'),
      ),
      GoRoute(
        path: '/message-requests',
        builder: (context, state) => const MessageRequestsScreen(),
      ),
      GoRoute(
        path: '/forward',
        builder: (context, state) => const ForwardScreen(text: 'Hi'),
      ),
      GoRoute(
        path: '/new-message',
        builder: (context, state) => const NewMessageScreen(),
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

/// The Share location screen over a page, with a stand-in map whose
/// camera the test drives and address lookups the test answers.
class _Share {
  final lookups = <GeoPoint, Completer<PinLookup>>{};
  late LocationMapCallbacks map;

  /// What Send popped with.
  SharedLocation? sent;

  void answer(GeoPoint point, String address) =>
      lookups[point]!.complete(PinLookup(address: address));
}

Future<_Share> _pumpShare(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final h = _Share();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        fixedLocation(),
        pinLookupProvider.overrideWith(
          (ref, point) => (h.lookups[point] ??= Completer<PinLookup>()).future,
        ),
      ],
      child: MaterialApp(
        theme: tikumTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              h.sent = await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ShareLocationScreen(
                    mapBuilder: (map) {
                      h.map = map;
                      return const ColoredBox(color: Color(0xFF000000));
                    },
                  ),
                ),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return h;
}

TikumButton _sendLocation(WidgetTester tester) =>
    tester.widget(find.widgetWithText(TikumButton, 'Send location'));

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

    testWidgets('a later page that fails offers Try again and scrolling '
        "doesn't repeat it", (tester) async {
      final transport = await _pump(tester, '/chat/c-sunmori');
      transport
        ..smallPages = true
        ..failLaterPages = true;
      await _chatOption(tester, 'Search');
      await tester.enterText(find.byType(TextField), 'un');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(_resultKeys(tester), ['search-m-sunmori-8', 'search-m-sunmori-7']);
      // The panel drops down to its results.
      await tester.pump(const Duration(milliseconds: 300));
      List<Map<String, String>?> later() => [
        for (final q in transport.queriesOf('GET /chats/c-sunmori/messages'))
          if (q?['before'] != null) q,
      ];
      final list = find.descendant(
        of: find.byType(ChatSearchScreen),
        matching: find.byType(ListView),
      );

      await tester.drag(list, const Offset(0, -200));
      await tester.pump();
      expect(later(), hasLength(1));
      expect(find.text("Couldn't load more messages."), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);

      await tester.drag(list, const Offset(0, -200));
      await tester.pump();
      expect(later(), hasLength(1));

      transport.failLaterPages = false;
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(later(), hasLength(2));
      expect(_resultKeys(tester), [
        'search-m-sunmori-8',
        'search-m-sunmori-7',
        'search-m-sunmori-5',
        'search-m-sunmori-4',
      ]);
    });

    testWidgets("a page the app can't read offers Try again instead of "
        'spinning', (tester) async {
      final transport = await _pump(tester, '/chat/c-sunmori');
      transport.unreadablePages = true;
      await _chatOption(tester, 'Search');
      await tester.enterText(find.byType(TextField), 'puncak');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text(genericErrorMessage), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);

      transport.unreadablePages = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(_resultKeys(tester), ['search-m-sunmori-7', 'search-m-sunmori-5']);
    });
  });

  testWidgets('typing on in a chat search keeps the last results until the '
      'new ones are in', (tester) async {
    final transport = await _pump(tester, '/chat/c-sunmori');
    await _chatOption(tester, 'Search');
    await tester.enterText(find.byType(TextField), 'puncak');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    final old = _resultKeys(tester);
    expect(old, isNotEmpty);

    transport.holdSearch = Completer();
    await tester.enterText(find.byType(TextField), 'un');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_resultKeys(tester), old);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    transport.holdSearch!.complete();
    await tester.pumpAndSettle();
    expect(_resultKeys(tester), contains('search-m-sunmori-8'));
    expect(_resultKeys(tester).toSet(), hasLength(_resultKeys(tester).length));
  });

  testWidgets('a screen reader opens a search result and a photo', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, '/chat/c-dm-sari');
    await _chatOption(tester, 'Media');
    tester.semantics.tap(
      find.semantics.byLabel(RegExp(r'^Video, 0:12, from Alvin')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Viewer m-dm-sari-1 1'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _pump(tester, '/chat/c-sunmori');
    await _chatOption(tester, 'Search');
    await tester.enterText(find.byType(TextField), 'puncak');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    tester.semantics.tap(find.semantics.byLabel(RegExp('uncak')).first);
    await tester.pumpAndSettle();
    expect(find.byType(ChatSearchScreen), findsNothing);
    semantics.dispose();
  });

  testWidgets('a search in Social filters the chats at once', (tester) async {
    await _pump(tester, '/inbox');
    final all = _activeTitles(tester);
    expect(all, contains('Tika'));

    await tester.enterText(find.byType(TextField), 'tika');
    await tester.pump();
    expect(_activeTitles(tester), ['Tika']);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(_activeTitles(tester), all);
    // In place already, none still growing in.
    final last = find.text(all.last).first;
    final at = tester.getTopLeft(last);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(last), at);
  });

  // Every letter built the rows anew, and their badges scaled in again.
  testWidgets('a search in Social leaves the rows it keeps alone', (
    tester,
  ) async {
    await _pump(tester, '/inbox');
    final badge = find.descendant(
      of: find.byType(TikumChatRow),
      matching: find.byType(TikumBadge),
    );
    final unread = find.ancestor(
      of: badge.first,
      matching: find.byType(TikumChatRow),
    );
    final title = tester.widget<TikumChatRow>(unread).title;
    for (final typed in [title.substring(0, 1), title.substring(0, 2)]) {
      await tester.enterText(find.byType(TextField), typed);
      await tester.pump();
      final scale = tester.widget<Transform>(
        find
            .descendant(
              of: find.descendant(
                of: find.ancestor(
                  of: find.text(title),
                  matching: find.byType(TikumChatRow),
                ),
                matching: find.byType(TikumBadge),
              ),
              matching: find.byType(Transform),
            )
            .first,
      );
      expect(scale.transform.storage.first, 1); // across
    }
  });

  for (final (location, loaded) in [
    ('/inbox', find.byType(TikumChatRow)),
    ('/message-requests', find.byType(TikumRequestCard)),
    ('/forward', find.byType(TikumChatRow)),
    ('/new-message', find.byKey(const ValueKey('friend-u-sari'))),
    ('/viewer', find.byType(InteractiveViewer)),
  ]) {
    testWidgets('$location that failed to load tries again', (tester) async {
      final transport = await _pump(tester, location, offline: true);
      expect(loaded, findsNothing);

      transport.offline = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(loaded, findsWidgets);
    });
  }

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
      expect(find.text('You can pin up to 3 chats'), findsOneWidget);
    });

    testWidgets('archiving moves the chat to Archived and off the badge, '
        'and only Unarchive brings it back', (tester) async {
      final transport = await _pump(tester, '/inbox');
      final container = _container(tester);
      Future<int> unread() async =>
          (await container.read(meProvider.future)).unreadChatCount;
      final before = await unread();

      await _holdRow(tester, 'Sunmori Crew');
      await tester.tap(find.text('Archive chat'));
      await tester.pumpAndSettle();

      expect(transport.bodiesOf('PATCH /chats/c-sunmori'), [
        {'is_archived_for_me': true},
      ]);
      expect(
        find.text(
          "Chat archived. You'll only hear about it when "
          'someone mentions you.',
        ),
        findsOneWidget,
      );
      expect(_activeTitles(tester), isNot(contains('Sunmori Crew')));
      expect(find.text('Sunmori Crew'), findsOneWidget);
      expect(await unread(), before - 1);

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
          .where(
            (r) => const {
              'Moved to a new session',
              'Session cancelled',
              'Chat archived',
            }.contains(r.preview),
          );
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
    testWidgets('Send location stays above the keyboard on a small phone', (
      tester,
    ) async {
      final h = await _pumpShare(tester);
      h.lookups.values.single.complete(PinLookup(address: 'Start address'));
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.viewInsets = const FakeViewPadding(bottom: 840);
      await tester.pumpAndSettle();
      final bar = find.widgetWithText(TikumActionBar, 'Send location');
      expect(tester.getBottomLeft(bar).dy, closeTo(360, 0.1));
      await tester.tap(find.text('Send location'));
      await tester.pumpAndSettle();
      expect(h.sent?.location.address, 'Start address');
    });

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
      expect(find.text("Couldn't find the address"), findsNothing);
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

    testWidgets('Send waits for the address of the point the map stopped '
        'at', (tester) async {
      final h = await _pumpShare(tester);
      const b = (lat: -6.25, lng: 106.80);
      const c = (lat: -6.24, lng: 106.79);
      h.lookups.values.single.complete(PinLookup(address: 'Start address'));
      await tester.pump();
      h.map.onIdle(); // the start position
      await tester.pump();
      expect(find.text('Start address'), findsOneWidget);
      expect(_sendLocation(tester).onPressed, isNotNull);

      // While the map moves the old address is gone and Send waits.
      h.map
        ..onMoveStarted()
        ..onMove(b);
      await tester.pump();
      expect(find.text('Start address'), findsNothing);
      expect(_sendLocation(tester).onPressed, isNull);
      h.map.onIdle();
      await tester.pump();

      // B's address lands during the next move: it's for the point left
      // behind.
      h.map
        ..onMoveStarted()
        ..onMove(c);
      h.answer(b, 'B address');
      await tester.pump();
      expect(find.text('B address'), findsNothing);
      expect(_sendLocation(tester).onPressed, isNull);

      h.map.onIdle();
      h.answer(c, 'C address');
      await tester.pump();
      expect(find.text('C address'), findsOneWidget);
      await tester.tap(find.text('Send location'));
      await tester.pumpAndSettle();
      expect(h.sent?.location.lat, c.lat);
      expect(h.sent?.location.address, 'C address');
    });

    testWidgets('the name is up to 100 characters and the address is cut '
        'to 200', (tester) async {
      final h = await _pumpShare(tester);
      h.lookups.values.single.complete(PinLookup(address: 'a' * 250));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'n' * 101);
      await tester.tap(find.text('Send location'));
      await tester.pumpAndSettle();
      expect(find.text('Use 100 characters or fewer'), findsOneWidget);
      expect(h.sent, isNull);

      await tester.enterText(find.byType(TextField).first, 'n' * 100);
      await tester.tap(find.text('Send location'));
      await tester.pumpAndSettle();
      expect(h.sent?.location.name, 'n' * 100);
      expect(h.sent?.location.address, 'a' * 200);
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
      expect(quote.text, 'Location');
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
