import 'dart:async' show Completer, unawaited;
import 'dart:io' show Directory;

import 'package:flutter/services.dart' show MethodCall, StandardMethodCodec;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/labels.dart' show TikumSectionTitle;
import 'package:go_router/go_router.dart';
import 'package:tikum/core/widgets/pull_to_refresh.dart';
import 'package:material_ui/material_ui.dart' show Scaffold, SnackBar;
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiTransport, TikumApiException;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/local_store.dart';
import 'package:tikum/core/clock.dart' show tikumNow;
import 'package:tikum/core/models/models.dart' show Json, Me, asItems, asJson;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart' show TikumTabBar;
import 'package:tikum/core/widgets/skeleton.dart' show TikumRowsSkeleton;
import 'package:tikum/main.dart';

import 'chat_server.dart' show MemoryStore;
import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend);

  final SampleBackend _backend;
  final paths = <String>[];

  /// The path of each POST, which [answerPosts] holds back when set.
  final posts = <String>[];
  Completer<void>? answerPosts;

  /// The `status` of each GET /friends: null (friends), `incoming` or
  /// `outgoing`.
  final friendStatuses = <String?>[];

  /// The `filter` of each GET /chats: `active`, `requests` or `archived`.
  final chatFilters = <String?>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET') {
      paths.add(path);
      if (path == '/friends') friendStatuses.add(query?['status']);
      if (path == '/chats') chatFilters.add(query?['filter']);
    }
    if (method == 'POST') {
      posts.add(path);
      await answerPosts?.future;
    }
    return _backend.handle(method, path, query: query, body: body);
  }

  /// How often each friend list has loaded: friends, requests to me,
  /// requests I sent.
  (int, int, int) get friendLoads => (
    friendStatuses.where((s) => s == null).length,
    friendStatuses.where((s) => s == 'incoming').length,
    friendStatuses.where((s) => s == 'outgoing').length,
  );
}

/// Answers each request from the sample backend once what [_held] returns
/// for it completes, or fails as that does.
class _HeldTransport implements ApiTransport {
  _HeldTransport(this._backend, this._held);

  final SampleBackend _backend;
  final Future<void> Function() _held;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    await _held();
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Answers with [answer], else from the sample backend, at the time of the
/// request; the answer to a held one ([holdNext]) arrives later.
class _LateTransport implements ApiTransport {
  _LateTransport(this._backend);

  final SampleBackend _backend;
  Object? Function(String path, Map<String, String>? query)? answer;
  final _held = <String, Completer<void>>{};

  /// The path of each GET, and the path and body of each POST.
  final paths = <String>[];
  final posts = <(String, Object?)>[];

  /// Holds back the answer to the next GET of [path] until it completes.
  Completer<void> holdNext(String path) => _held[path] = Completer<void>();

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET') paths.add(path);
    if (method == 'POST') posts.add((path, body));
    final held = method == 'GET' ? _held.remove(path) : null;
    final json =
        answer?.call(path, query) ??
        await _backend.handle(method, path, query: query, body: body);
    await held?.future;
    return json;
  }
}

/// Answers GET [path] from the sample backend, two items a page, each page
/// once the test lets it through ([waiting]). The rest is answered at once.
class _HeldPages implements ApiTransport {
  _HeldPages(this._backend, this.path);

  final SampleBackend _backend;
  final String path;

  /// The query of each GET of [path].
  final queries = <Map<String, String>>[];

  /// The pages asked for and not answered yet.
  final waiting = <Completer<void>>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (path != this.path) {
      return _backend.handle(method, path, query: query, body: body);
    }
    queries.add(query!);
    final page = Completer<void>();
    waiting.add(page);
    await page.future;
    // The cursors are this class's own: the backend gets none.
    final whole = {...query}..remove('cursor');
    final json = await _backend.handle(method, path, query: whole);
    final items = asItems(json);
    final start = int.parse(query['cursor'] ?? '0');
    return {
      ...asJson(json),
      'items': items.skip(start).take(2).toList(),
      'next_cursor': start + 2 < items.length ? '${start + 2}' : null,
    };
  }

  /// Answers every page, the one asked for last first.
  Future<void> answerAll() async {
    while (waiting.isNotEmpty) {
      waiting.removeLast().complete();
      await pumpEventQueue();
    }
  }
}

/// Hands the test the `show` callback main.dart passes to
/// [PushService.start].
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

Future<_RecordingTransport> _pumpHome(
  WidgetTester tester, {
  PushService? push,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const Ready(sampleUserId)),
        ),
        fixedLocation(),
        if (push != null) pushServiceProvider.overrideWithValue(push),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

int _homeLoads(_RecordingTransport t) =>
    t.paths.where((p) => p == '/home').length;

int _loads(_RecordingTransport t, String path) =>
    t.paths.where((p) => p == path).length;

int _chatLoads(_RecordingTransport t, String filter) =>
    t.chatFilters.where((f) => f == filter).length;

Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(TikumTabBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

int _searches(_RecordingTransport t) =>
    t.paths.where((p) => p == '/sessions').length;

Future<void> _openDiscover(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(TikumTabBar),
      matching: find.text('Discover'),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pullDown(WidgetTester tester) async {
  await tester.fling(
    find.byType(TikumPullToRefresh),
    const Offset(0, 500),
    1000,
  );
  await tester.pumpAndSettle();
}

void _resume(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  // architecture.md § Data freshness: lists load on open, on
  // pull-to-refresh and when the app returns to the foreground.
  testWidgets('pulling Home down loads it again', (tester) async {
    final transport = await _pumpHome(tester);
    expect(_homeLoads(transport), 1);

    await tester.fling(
      find.byType(Scrollable).first,
      const Offset(0, 500),
      1000,
    );
    await tester.pumpAndSettle();

    expect(_homeLoads(transport), 2);
  });

  testWidgets('returning to the foreground loads Home again', (tester) async {
    final transport = await _pumpHome(tester);
    expect(_homeLoads(transport), 1);

    _resume(tester);
    await tester.pumpAndSettle();

    expect(_homeLoads(transport), 2);
  });

  // The notification shade and system dialogs only make the app inactive:
  // nothing changed meanwhile.
  testWidgets("closing the notification shade doesn't load Home again", (
    tester,
  ) async {
    final transport = await _pumpHome(tester);

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(_homeLoads(transport), 1);
  });

  // The other person accepts or declines from their own phone, so Social →
  // Friends loads friends, requests to me and requests I sent again.
  group('Social → Friends', () {
    Future<_RecordingTransport> openFriends(
      WidgetTester tester, {
      PushService? push,
    }) async {
      final transport = await _pumpHome(tester, push: push);
      await tester.tap(
        find.descendant(
          of: find.byType(TikumTabBar),
          matching: find.text('Social'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Friends'));
      await tester.pumpAndSettle();
      expect(find.text('Sent requests'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(TikumSectionTitle, 'Sent requests'),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      return transport;
    }

    void expectReloaded(_RecordingTransport t, (int, int, int) before) {
      final (friends, requests, sent) = before;
      expect(t.friendLoads, (friends + 1, requests + 1, sent + 1));
    }

    testWidgets('loads the friend lists again when pulled down', (
      tester,
    ) async {
      final transport = await openFriends(tester);
      final before = transport.friendLoads;
      await _pullDown(tester);
      expectReloaded(transport, before);
    });

    testWidgets('loads them again when the app returns to the foreground', (
      tester,
    ) async {
      final transport = await openFriends(tester);
      final before = transport.friendLoads;
      _resume(tester);
      await tester.pumpAndSettle();
      expectReloaded(transport, before);
    });

    testWidgets('loads them again when a friend_accepted push arrives', (
      tester,
    ) async {
      final push = _FakePush();
      final transport = await openFriends(tester, push: push);
      final before = transport.friendLoads;
      push.show(
        const PushMessage(
          title: 'Lina accepted your friend request',
          data: {'type': 'friend_accepted'},
        ),
      );
      await tester.pumpAndSettle();
      expectReloaded(transport, before);
    });
  });

  // BB-01-08: the Discover lists load again too.
  group('a category list', () {
    Future<_RecordingTransport> openSports(WidgetTester tester) async {
      final transport = await _pumpHome(tester);
      await _openDiscover(tester);
      await tester.tap(find.text('Sports'));
      await tester.pumpAndSettle();
      expect(_searches(transport), 1);
      return transport;
    }

    testWidgets('loads again when pulled down', (tester) async {
      final transport = await openSports(tester);
      await _pullDown(tester);
      expect(_searches(transport), 2);
    });

    testWidgets('loads again when the app returns to the foreground', (
      tester,
    ) async {
      final transport = await openSports(tester);
      _resume(tester);
      await tester.pumpAndSettle();
      expect(_searches(transport), 2);
    });

    testWidgets('loads again when reopened', (tester) async {
      final transport = await openSports(tester);
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sports'));
      await tester.pumpAndSettle();
      expect(_searches(transport), 2);
    });
  });

  testWidgets('search results load again when pulled down', (tester) async {
    final transport = await _pumpHome(tester);
    await _openDiscover(tester);
    await tester.enterText(find.byType(EditableText), 'badminton');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(_searches(transport), 1);

    await _pullDown(tester);
    expect(_searches(transport), 2);
  });

  // BB-05-04: the host's session page keeps its participants, so
  // Participants and Mark attendance load them again each time they open.
  for (final (id, card) in [
    ('s19', "Manage who's going"),
    // s1 is under way at the sample "now", so attendance is open.
    ('s1', 'Mark attendance'),
  ]) {
    testWidgets('$card loads the participants each time it opens', (
      tester,
    ) async {
      final transport = await _pumpHome(tester);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      int loads() => transport.paths
          .where((p) => p == '/sessions/$id/participants')
          .length;

      unawaited(router.push('/session/$id'));
      await tester.pumpAndSettle();
      final onPage = loads();
      expect(onPage, 1);

      for (var opens = 1; opens <= 2; opens++) {
        await tester.tap(find.text(card));
        await tester.pumpAndSettle();
        expect(loads(), onPage + opens);
        router.pop();
        await tester.pumpAndSettle();
      }
    });
  }

  // Closing the session drops its participants, also after Invite friends
  // (which reads them).
  testWidgets('reopening a hosted session loads its participants again', (
    tester,
  ) async {
    final transport = await _pumpHome(tester);
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    int loads() =>
        transport.paths.where((p) => p == '/sessions/s19/participants').length;

    unawaited(router.push('/session/s19'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Manage who's going"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Invite friends'));
    await tester.pumpAndSettle();
    final before = loads();

    for (var i = 0; i < 3; i++) {
      router.pop();
      await tester.pumpAndSettle();
    }
    unawaited(router.push('/session/s19'));
    await tester.pumpAndSettle();
    expect(loads(), before + 1);
  });

  // An invitation changes only who is invited, which Invite friends shows by
  // itself until it closes.
  group('Invite friends', () {
    const participants = '/sessions/s19/participants';
    final invite = find.text('Invite');
    final invited = find.text('Invited');

    Future<_RecordingTransport> open(WidgetTester tester) async {
      final transport = await _pumpHome(tester);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      unawaited(router.push('/session/s19'));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Manage who's going"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invite friends'));
      await tester.pumpAndSettle();
      expect(invite, findsNWidgets(5));
      transport.paths.clear();
      return transport;
    }

    Future<void> inviteAll(WidgetTester tester) async {
      while (invite.evaluate().isNotEmpty) {
        await tester.ensureVisible(invite.first);
        await tester.tap(invite.first);
        await tester.pumpAndSettle();
      }
    }

    Future<void> swipeBack(WidgetTester tester) async {
      for (final (method, progress) in [
        ('startBackGesture', 0.0),
        ('updateBackGestureProgress', 0.5),
        ('commitBackGesture', 0.5),
      ]) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, {
              'touchOffset': <double>[400, 300],
              'progress': progress,
              'swipeEdge': 1,
            }),
          ),
          (_) {},
        );
        await tester.pump();
      }
    }

    for (final (how, leave) in <(String, Future<void> Function(WidgetTester))>[
      ('its back button', (t) => t.tap(find.bySemanticsLabel('Back').last)),
      ('the system back', (t) => t.binding.handlePopRoute()),
      ('a back swipe', swipeBack),
    ]) {
      testWidgets('loads the participants once, when $how closes it', (
        tester,
      ) async {
        final transport = await open(tester);

        await inviteAll(tester);
        expect(transport.posts, List.filled(5, '/sessions/s19/invitations'));
        expect(transport.paths, isEmpty);
        expect(invited, findsNWidgets(5));

        await leave(tester);
        await tester.pumpAndSettle();
        expect(invited, findsNothing);
        expect(transport.paths, [participants]);

        await tester.tap(find.text('Invite friends'));
        await tester.pumpAndSettle();
        expect(invited, findsNWidgets(5));
        expect(invite, findsNothing);
      });
    }

    testWidgets('loads nothing when it closes without an invitation', (
      tester,
    ) async {
      final transport = await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(invite, findsNothing);
      expect(transport.paths, isEmpty);
    });

    testWidgets('closed before the answer, still shows Invited next time', (
      tester,
    ) async {
      final transport = await open(tester);
      final answer = transport.answerPosts = Completer<void>();
      await tester.tap(invite.first);
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      answer.complete();
      await tester.pumpAndSettle();
      expect(transport.paths, [participants]);

      await tester.tap(find.text('Invite friends'));
      await tester.pumpAndSettle();
      expect(invited, findsOneWidget);
      expect(invite, findsNWidgets(4));
    });

    testWidgets('loads the session again when an invitation is refused', (
      tester,
    ) async {
      final transport = await open(tester);
      // Cancelled on another phone.
      await transport._backend.handle(
        'POST',
        '/sessions/s19/cancel',
        body: {'reason': 'Not enough people'},
      );
      await tester.tap(invite.first);
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(invited, findsNothing);
      expect(
        transport.paths,
        containsAll(<String>['/sessions/s19', participants]),
      );
    });
  });

  // The friends are kept on the device, so the pages that list them to pick
  // from open on the copy, as Friends does.
  group('the kept friends', () {
    const participants = '/sessions/s19/participants';
    late _LateTransport transport;
    late MemoryStore store;
    late List<Json> friends;

    setUp(() {
      transport = _LateTransport(fileBackedBackend());
      store = MemoryStore();
    });

    /// Keeps my friends on the device, as an earlier run of the app did.
    Future<void> keepFriends() async {
      final json = await transport._backend.handle('GET', '/friends');
      store.kept['friends'] = friends = asItems(json);
    }

    List<Json> without(String userId) => [
      for (final f in friends)
        if (asJson(f['user'])['id'] != userId) f,
    ];

    /// Long enough for a page to open; a skeleton never settles.
    Future<void> wait(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    Future<void> open(WidgetTester tester, String location) async {
      await pumpTikumApp(
        tester,
        api: TikumApi(backend: transport._backend, live: transport),
        store: store,
      );
      unawaited(
        GoRouter.of(tester.element(find.byType(Scaffold).first)).push(location),
      );
      await wait(tester);
    }

    for (final (page, location, row) in [
      ('New message', '/new-message', 'friend-u-dimas'),
      ('New group', '/new-message/group', 'group-friend-u-dimas'),
      ('Invite friends', '/session/s19/invite', 'friend-u-dimas'),
    ]) {
      final dimas = find.byKey(ValueKey(row));

      testWidgets('show on $page while the current ones load', (tester) async {
        await keepFriends();
        transport.answer = (path, _) =>
            path == '/friends' ? {'items': without('u-dimas')} : null;
        final answer = transport.holdNext('/friends');
        await open(tester, location);
        expect(dimas, findsOneWidget);

        answer.complete();
        await wait(tester);
        expect(dimas, findsNothing);
        expect(find.text('Tika'), findsOneWidget);
      });

      testWidgets('stay on $page offline', (tester) async {
        await keepFriends();
        transport.answer = (path, _) => path == '/friends'
            ? throw const TikumApiException(0, connectionErrorMessage)
            : null;
        await open(tester, location);
        await wait(tester);
        expect(dimas, findsOneWidget);
        expect(find.text("Couldn't load your friends"), findsNothing);
      });

      for (final (copy, kept) in [
        ('no copy', null),
        ('an empty copy', <Json>[]),
      ]) {
        testWidgets('with $copy, $page waits for the answer', (tester) async {
          if (kept != null) store.kept['friends'] = kept;
          final answer = transport.holdNext('/friends');
          await open(tester, location);
          expect(find.byType(TikumRowsSkeleton), findsOneWidget);
          expect(find.text('No friends yet'), findsNothing);

          answer.complete();
          await wait(tester);
          expect(find.byType(TikumRowsSkeleton), findsNothing);
          expect(dimas, findsOneWidget);
        });
      }
    }

    // It has no row to uncheck then, and the API refuses the whole group
    // (403 NOT_FRIENDS).
    testWidgets("New group leaves out a checked person who isn't a friend "
        'anymore', (tester) async {
      await keepFriends();
      transport.answer = (path, _) =>
          path == '/friends' ? {'items': without('u-sari')} : null;
      final answer = transport.holdNext('/friends');
      await open(tester, '/new-message/group');
      await tester.enterText(find.byType(EditableText).first, 'Crew');
      await tester.tap(find.text('Sari'));
      await tester.tap(find.text('Tika'));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);

      answer.complete();
      await wait(tester);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.text('Create group'));
      await wait(tester);
      final (_, body) = transport.posts.singleWhere((p) => p.$1 == '/chats');
      expect(asJson(body)['member_ids'], ['u-tika']);
    });

    testWidgets("Add members doesn't add only people who aren't friends "
        'anymore', (tester) async {
      await keepFriends();
      transport.answer = (path, _) =>
          path == '/friends' ? {'items': without('u-tika')} : null;
      final answer = transport.holdNext('/friends');
      await open(tester, '/chat/c-sunmori/members/add');
      await tester.tap(find.text('Tika'));
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);

      answer.complete();
      await wait(tester);
      expect(find.textContaining('selected'), findsNothing);
      await tester.tap(find.text('Add'));
      await wait(tester);
      expect(
        transport.posts.where((p) => p.$1 == '/chats/c-sunmori/members'),
        isEmpty,
      );
    });

    testWidgets('and the participants load at the same time for Invite '
        'friends', (tester) async {
      transport
        ..holdNext('/friends')
        ..holdNext(participants);
      await open(tester, '/session/s19/invite');
      expect(transport.paths, containsAll(<String>['/friends', participants]));
    });

    testWidgets("don't offer Invite again before the participants answer", (
      tester,
    ) async {
      await keepFriends();
      await open(tester, '/session/s19/participants');
      await tester.tap(find.text('Invite friends'));
      await wait(tester);
      await tester.tap(find.text('Invite').first);
      await wait(tester);
      expect(find.text('Invited'), findsOneWidget);

      final answer = transport.holdNext(participants);
      await tester.binding.handlePopRoute();
      await wait(tester);
      await tester.tap(find.text('Invite friends'));
      await wait(tester);
      expect(find.text('Invite'), findsNothing);

      answer.complete();
      await wait(tester);
      expect(find.text('Invited'), findsOneWidget);
    });
  });

  // architecture.md § Data freshness: the user's own actions reload the
  // lists they change.
  group("the user's own action", () {
    ProviderContainer container(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(TikumApp)));

    // Joining and leaving add me to the session chat or take me out. A
    // refused join reloads the lists too.
    testWidgets('on a session loads Messages and Me again', (tester) async {
      final transport = await _pumpHome(tester);
      await _openTab(tester, 'Social');
      final active = _chatLoads(transport, 'active');
      final me = _loads(transport, '/me');

      try {
        await container(tester).read(sessionActionsProvider).join('s1');
      } on TikumApiException {
        // Refused or not, the lists load again.
      }
      await tester.pumpAndSettle();

      expect(_chatLoads(transport, 'active'), active + 1);
      expect(_loads(transport, '/me'), me + 1);
    });

    // Cancelling archives the session chat.
    testWidgets('as the host loads Messages again', (tester) async {
      final transport = await _pumpHome(tester);
      await _openTab(tester, 'Social');
      final active = _chatLoads(transport, 'active');

      await container(tester)
          .read(hostActionsProvider)
          .cancel('s19', 'Not enough people');
      await tester.pumpAndSettle();

      expect(_chatLoads(transport, 'active'), active + 1);
    });

    // A block leaves the other's sessions out of search both ways.
    testWidgets('blocking someone loads the search results again', (
      tester,
    ) async {
      final transport = await _pumpHome(tester);
      await _openDiscover(tester);
      await tester.enterText(find.byType(EditableText), 'badminton');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(_searches(transport), 1);

      await container(tester).read(socialActionsProvider).block('u-tika');
      await tester.pumpAndSettle();

      expect(_searches(transport), 2);
    });
  });

  // architecture.md § Push notifications, Foreground: a push in the
  // foreground loads the lists of its area again.
  group('a push in the foreground', () {
    testWidgets('a message push loads Messages and Message requests again', (
      tester,
    ) async {
      final push = _FakePush();
      final transport = await _pumpHome(tester, push: push);
      await _openTab(tester, 'Social');
      final active = _chatLoads(transport, 'active');
      final requests = _chatLoads(transport, 'requests');
      expect(requests, greaterThan(0));

      // A message request's first message is a `message` push too.
      push.show(
        const PushMessage(
          title: 'Kevin',
          body: 'Kevin wants to send you a message',
          data: {
            'type': 'message',
            'chat_room_id': 'c-new',
            'message_id': 'm-new',
          },
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));

      expect(_chatLoads(transport, 'active'), greaterThan(active));
      expect(_chatLoads(transport, 'requests'), greaterThan(requests));
    });

    testWidgets('a session push loads Home and Sessions again', (tester) async {
      final push = _FakePush();
      final transport = await _pumpHome(tester, push: push);
      await _openTab(tester, 'Sessions');
      final home = _homeLoads(transport);
      final mine = _loads(transport, '/me/sessions');

      push.show(
        const PushMessage(
          title: 'Board Game Night',
          body: 'Your request to join was approved.',
          data: {
            'type': 'request_approved',
            'notification_id': 'n-new',
            'session_id': 's1',
          },
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));

      // Sessions, on screen, loads at once; Home when it's shown again.
      expect(_loads(transport, '/me/sessions'), greaterThan(mine));
      await _openTab(tester, 'Home');
      expect(_homeLoads(transport), home + 1);
    });

    // No banner shows on the session's own page, so the page loads again
    // instead.
    testWidgets('a push for the open session loads its page again', (
      tester,
    ) async {
      final push = _FakePush();
      final transport = await _pumpHome(tester, push: push);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      unawaited(router.push('/session/s19'));
      await tester.pumpAndSettle();
      final page = _loads(transport, '/sessions/s19');

      push.show(
        const PushMessage(
          title: 'Coffee Cupping',
          body: 'Nadia asked to join.',
          data: {
            'type': 'join_request',
            'notification_id': 'n-new',
            'session_id': 's19',
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nadia asked to join.'), findsNothing);
      expect(_loads(transport, '/sessions/s19'), page + 1);
    });
  });

  group('an answer that comes late', () {
    late SampleBackend backend;
    setUp(() => backend = fileBackedBackend());

    ProviderContainer container(ApiTransport live) {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWithValue(TikumApi(backend: backend, live: live)),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    // Me loads again (the app came back) while a profile change is saved:
    // the load asked before the change, so it has the old name.
    test("of a reload doesn't undo a change made meanwhile", () async {
      final live = _LateTransport(backend);
      final app = container(live);
      app.listen(meProvider, (_, _) {});
      await app.read(meProvider.future);

      final reload = live.holdNext('/me');
      app.invalidate(meProvider);
      await pumpEventQueue();
      await app.read(meProvider.notifier).patch({'name': 'New Name'});
      expect(app.read(meProvider).value!.name, 'New Name');
      reload.complete();
      await pumpEventQueue();

      expect(app.read(meProvider).value!.name, 'New Name');
      expect((await app.read(meProvider.future)).name, 'New Name');
    });

    // The next page was asked for the list as it was before the refresh.
    test(
      "of a next page doesn't bring back the rows from before a refresh",
      () async {
        Json page(String id, {String? next}) => {
          'items': [
            {
              'id': id,
              'type': 'system',
              'tab': 'system',
              'title': id,
              'content': id,
              'is_read': true,
              'needs_action': false,
              'sent_at': '2026-11-14T10:00:00Z',
              'refs': <String, Object?>{},
            },
          ],
          'next_cursor': next,
          'unread_counts': {'sessions': 0, 'friends': 0, 'system': 0},
        };
        final live = _LateTransport(backend);
        var first = page('old', next: 'c1');
        live.answer = (path, query) => switch (query) {
          _ when path != '/notifications' => null,
          {'needs_action': 'true'} => {...page('x'), 'items': <Object?>[]},
          {'cursor': _} => page('older'),
          _ => first,
        };
        final app = container(live);
        final system = notificationsProvider('system');
        app.listen(system, (_, _) {});
        await app.read(system.future);

        final more = live.holdNext('/notifications');
        final loading = app.read(system.notifier).loadMore();
        first = page('new', next: 'c2');
        app.invalidate(system);
        await app.read(system.future);
        more.complete();
        await loading;

        expect(app.read(system).requireValue.items.map((n) => n.id), ['new']);
      },
    );
  });

  // Neither half needs the other: asked for in turn, people wait twice.
  group('a list the API gives in two halves', () {
    late SampleBackend backend;
    setUp(() => backend = fileBackedBackend());

    ProviderContainer container(ApiTransport live) {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWithValue(TikumApi(backend: backend, live: live)),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    for (final (name, path, first, second, load, order) in [
      (
        'Messages',
        '/chats',
        {'filter': 'active'},
        {'filter': 'archived'},
        (ProviderContainer app) async =>
            (await app.read(chatsProvider.future)).map((c) => c.id),
        (List<String> active, List<String> archived) => [
          ...active,
          ...archived,
        ],
      ),
      (
        'Sessions',
        '/me/sessions',
        {'scope': 'upcoming'},
        {'scope': 'past'},
        (ProviderContainer app) async =>
            (await app.read(mySessionsProvider.future)).map((s) => s.id),
        // The API gives the past ones latest first.
        (List<String> upcoming, List<String> past) => [
          ...past.reversed,
          ...upcoming,
        ],
      ),
      (
        'Notifications',
        '/notifications',
        {'tab': 'sessions', 'needs_action': 'true'},
        {'tab': 'sessions', 'needs_action': 'false'},
        (ProviderContainer app) async {
          final tab = await app.read(notificationsProvider('sessions').future);
          return [...tab.needsAction, ...tab.items].map((n) => n.id);
        },
        // The others load a page at a time as the tab scrolls.
        (List<String> needsAction, List<String> others) => [
          ...needsAction,
          ...others.take(2),
        ],
      ),
    ]) {
      test('$name asks for both at once and keeps their order', () async {
        Future<List<String>> ids(Map<String, String> half) async => [
          for (final item in asItems(
            await backend.handle('GET', path, query: half),
          ))
            item['id'] as String,
        ];
        final expected = order(await ids(first), await ids(second));

        final live = _HeldPages(backend, path);
        final list = load(container(live));
        await pumpEventQueue();
        expect(live.queries, [first, second]);

        await live.answerAll();
        expect(await list, expected);
        // Each page once.
        expect(
          live.queries.map((q) => '$q').toSet(),
          hasLength(live.queries.length),
        );
      });

      test('$name fails as its failing half does', () async {
        final live = _HeldPages(backend, path);
        final list = load(container(live));
        await pumpEventQueue();
        expect(live.waiting, hasLength(2));

        final failed = expectLater(list, throwsA(isA<TikumApiException>()));
        live.waiting.removeLast().completeError(
          const TikumApiException(500, genericErrorMessage),
        );
        await pumpEventQueue();
        await live.answerAll();
        await failed;
      });
    }
  });

  // architecture.md § Data freshness: the app opens on the device copy of
  // the last answers while it loads the current ones.
  group('the device copy', () {
    late Directory root;
    late Json me;
    late SampleBackend backend;
    setUp(() async {
      root = Directory.systemTemp.createTempSync('tikum_store');
      backend = SampleBackend();
      me = asJson(await backend.handle('GET', '/me'));
    });
    tearDown(() => root.deleteSync(recursive: true));

    /// A container whose GET /me waits for [held], with [store] for the
    /// device copies.
    ProviderContainer container(LocalStore store, Future<void> held) {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(
              backend: backend,
              live: _HeldTransport(backend, () => held),
            ),
          ),
          localStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    /// The first state of Me with a value.
    Future<AsyncValue<Me>> firstValue(ProviderContainer container) {
      final shown = Completer<AsyncValue<Me>>();
      container.listen(meProvider, (_, next) {
        if (next.hasValue && !shown.isCompleted) shown.complete(next);
      });
      return shown.future;
    }

    test('shows while the answer loads, then the answer is kept', () async {
      final store = LocalStore(root, me['id'] as String);
      await store.write('me', {...me, 'name': 'Kept copy'});
      final answer = Completer<void>();
      final app = container(store, answer.future);
      // A one-shot read, as an action makes: it gets the answer, not the
      // copy.
      final read = app.read(meProvider.future);

      final shown = await firstValue(app);
      expect(shown.isLoading, isTrue);
      expect(shown.value!.name, 'Kept copy');
      expect(app.read(meProvider.notifier).showsCopy, isTrue);

      answer.complete();
      expect((await read).name, me['name']);
      expect(app.read(meProvider.notifier).showsCopy, isFalse);
      expect(asJson(await store.read('me'))['name'], me['name']);
    });

    test('stays when the answer fails (offline)', () async {
      final store = LocalStore(root, me['id'] as String);
      await store.write('me', {...me, 'name': 'Kept copy'});
      final answer = Completer<void>();
      final app = container(store, answer.future);
      await firstValue(app);

      answer.completeError(const TikumApiException(0, connectionErrorMessage));
      await expectLater(
        app.read(meProvider.future),
        throwsA(isA<TikumApiException>()),
      );
      final state = app.read(meProvider);
      expect(state.hasError, isTrue);
      expect(state.value!.name, 'Kept copy');
      expect(app.read(meProvider.notifier).showsCopy, isTrue);
    });

    test(
      "an answer loaded before a sign-in isn't kept for the next user",
      () async {
        final answers = <Completer<void>>[];
        final api = apiProvider.overrideWithValue(
          TikumApi(
            backend: backend,
            live: _HeldTransport(backend, () {
              final answer = Completer<void>();
              answers.add(answer);
              return answer.future;
            }),
          ),
        );
        final app = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            api,
            localStoreProvider.overrideWithValue(LocalStore(root, 'u-before')),
          ],
        );
        addTearDown(app.dispose);
        app.listen(meProvider, (_, _) {});
        while (answers.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }

        // The next user signs in while the last user's GET /me loads.
        final next = LocalStore(root, 'u-next');
        app.updateOverrides([api, localStoreProvider.overrideWithValue(next)]);
        while (answers.length < 2) {
          await Future<void>.delayed(Duration.zero);
        }
        answers.first.complete();
        await pumpEventQueue();

        expect(await next.read('me'), isNull);
      },
    );

    test("of a session takes the action's answer", () async {
      final store = LocalStore(root, me['id'] as String);
      final live = _RecordingTransport(backend);
      final app = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWithValue(TikumApi(backend: backend, live: live)),
          localStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(app.dispose);
      final before = await app.read(sessionProvider('s2').future);
      expect(before.isJoined, isFalse);

      await app.read(sessionActionsProvider).join('s2');
      final copy = asJson(await store.read('session/s2'));
      expect(copy['my_participation_status'], 'joined');
      expect(copy['distance_km'], before.distanceKm);
      expect(app.read(sessionProvider('s2')).requireValue.isJoined, isTrue);
      expect(live.paths.where((p) => p == '/sessions/s2'), hasLength(1));

      // A session no page has loaded isn't loaded for the answer.
      await app.read(sessionActionsProvider).join('s26');
      expect(app.read(sessionProvider('s26').exists), isFalse);
      expect(live.paths, isNot(contains('/sessions/s26')));
    });

    test("is only the signed-in user's", () async {
      await LocalStore(root, 'u-before').write('me', me);

      // Opening the next user's store deletes the copies of the one before
      // (whose sign-out was cut short).
      expect(await LocalStore(root, 'u-next').read('me'), isNull);
      expect(await LocalStore(root, 'u-before').read('me'), isNull);
    });

    // The one copy that is the answer: the API isn't asked for a day.
    group('of the districts', () {
      late LocalStore store;
      late _RecordingTransport live;
      setUp(() {
        store = LocalStore(root, me['id'] as String);
        live = _RecordingTransport(backend);
      });
      tearDown(() => store.close());

      Json copy({required Duration age}) => {
        'kept_at': tikumNow().subtract(age).toIso8601String(),
        'items': [
          {'code': '31.74.01', 'name': 'Kept copy', 'city_label': 'Jakarta'},
        ],
      };

      /// The first district of a new app run with [store].
      Future<String> first(LocalStore? store) async {
        final app = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            apiProvider.overrideWithValue(
              TikumApi(backend: backend, live: live),
            ),
            localStoreProvider.overrideWithValue(store),
          ],
        );
        addTearDown(app.dispose);
        return (await app.read(districtsProvider.future)).first.name;
      }

      test('answers without a request while younger than a day', () async {
        await store.write(
          'districts',
          copy(age: const Duration(hours: 23, minutes: 59)),
        );
        expect(await first(store), 'Kept copy');
        expect(live.paths, isEmpty);
      });

      test('is replaced once a day old', () async {
        await store.write('districts', copy(age: const Duration(days: 1)));
        expect(await first(store), isNot('Kept copy'));
        expect(live.paths, ['/areas/districts']);

        // The next app run opens on the new copy.
        expect(await first(store), isNot('Kept copy'));
        expect(live.paths, ['/areas/districts']);
      });

      test("counts as none when it can't be used", () async {
        final young = copy(age: Duration.zero);
        final unusable = <Object>[
          copy(age: const Duration(minutes: -1)), // the clock was set back
          {...young}..remove('kept_at'),
          {...young, 'kept_at': 'yesterday'},
          {...young}..remove('items'),
          {
            ...young,
            'items': [
              {'name': 'Kept copy'},
            ],
          },
          young['items']!,
        ];
        for (final json in unusable) {
          live.paths.clear();
          await store.write('districts', json);
          expect(await first(store), isNot('Kept copy'), reason: '$json');
          expect(live.paths, ['/areas/districts'], reason: '$json');
        }
      });

      test('is neither read nor kept without a store', () async {
        await first(null);
        await first(null);
        expect(live.paths, ['/areas/districts', '/areas/districts']);
      });
    });
  });
}
