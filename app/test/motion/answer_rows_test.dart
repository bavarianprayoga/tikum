import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiTransport, TikumApiException;
import 'package:tikum/core/models/json.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/core/widgets/profile_widgets.dart';
import 'package:tikum/features/chats/inbox_screen.dart';
import 'package:tikum/features/users/blocked_users_screen.dart';
import 'package:tikum/features/users/friends_screen.dart';

import '../test_app.dart';

const _failure = 'Could not save. Try again.';

/// Answers from the sample backend. Writes can wait [writeDelay] or fail;
/// [hideRequests] drops the message requests from chat lists.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  Duration writeDelay = Duration.zero;
  bool failWrites = false;
  bool hideRequests = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method != 'GET') {
      if (writeDelay > Duration.zero) await Future<void>.delayed(writeDelay);
      if (failWrites) throw const TikumApiException(500, _failure);
    }
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    if (hideRequests && method == 'GET' && path.startsWith('/chats')) {
      return _withoutRequests(answer);
    }
    return answer;
  }
}

Object? _withoutRequests(Object? answer) {
  bool keep(Json c) => c['is_incoming_request'] != true;
  if (answer is List) {
    return [
      for (final c in asJsonList(answer))
        if (keep(c)) c,
    ];
  }
  if (answer is Map<String, Object?> && answer['items'] is List) {
    return {
      ...answer,
      'items': [
        for (final c in asJsonList(answer['items']))
          if (keep(c)) c,
      ],
    };
  }
  return answer;
}

Future<_Transport> _pump(WidgetTester tester, String location) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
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
        path: '/friends',
        builder: (context, state) => const FriendsScreen(),
      ),
      GoRoute(
        path: '/settings/blocked',
        builder: (context, state) => const BlockedUsersScreen(),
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
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

/// Height of the fold around [finder].
double _foldHeight(WidgetTester tester, Finder finder) => tester
    .getSize(
      find
          .ancestor(
            of: finder,
            matching: find.byType(TikumCollapsible, skipOffstage: false),
          )
          .first,
    )
    .height;

/// Pumps 16 ms frames until the fold around [finder] is part-way, or
/// [finder] is gone. Returns whether it was seen part-way.
Future<bool> _seenFolding(
  WidgetTester tester,
  Finder finder,
  double full,
) async {
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isEmpty) return false;
    final h = _foldHeight(tester, finder);
    if (h > 0 && h < full) return true;
  }
  return false;
}

// Nadia's pending request.
final _nadia = find.byKey(
  const ValueKey('friend-request-f-5'),
  skipOffstage: false,
);

Finder _inNadia(Finder matching) =>
    find.descendant(of: _nadia, matching: matching, skipOffstage: false);

void main() {
  group('Friend requests answer, then fold', () {
    testWidgets('accept shows Friends then folds', (tester) async {
      final transport = await _pump(tester, '/friends');
      transport.writeDelay = const Duration(milliseconds: 300);
      final allFriends = find.text('All friends');
      final before = tester.getTopLeft(allFriends).dy;
      final full = _foldHeight(tester, _nadia);

      await tester.tap(_inNadia(find.text('Accept')));
      await tester.pump();
      // Busy: the spinner replaces Accept's label.
      expect(_inNadia(find.byType(CircularProgressIndicator)), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(_inNadia(find.text('Friends')), findsOneWidget);

      // The confirmation holds before the fold.
      await tester.pump(const Duration(milliseconds: 200));
      expect(_foldHeight(tester, _nadia), full);
      expect(_inNadia(find.text('Friends')), findsOneWidget);
      expect(_inNadia(find.text('Accept')), findsNothing);

      final tops = <double>[];
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        tops.add(tester.getTopLeft(allFriends).dy);
      }
      await tester.pumpAndSettle();
      expect(_nadia, findsNothing);
      final after = tester.getTopLeft(allFriends).dy;
      expect(after, lessThan(before));
      // "All friends" moved up through the frames, not in one jump.
      expect(tops.any((y) => y < before - 1 && y > after + 1), isTrue);
      expect(find.text('You and Nadia are now friends'), findsOneWidget);
    });

    testWidgets('decline folds without holding for an answer', (tester) async {
      await _pump(tester, '/friends');
      final full = _foldHeight(tester, _nadia);
      await tester.tap(_inNadia(find.text('Decline')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(_foldHeight(tester, _nadia), lessThan(full));

      await tester.pumpAndSettle();
      expect(_nadia, findsNothing);
      expect(find.text('Friend request declined'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(_nadia, findsOneWidget);
    });

    testWidgets('failure keeps the row and shows the existing error toast', (
      tester,
    ) async {
      final transport = await _pump(tester, '/friends');
      transport.failWrites = true;

      await tester.tap(_inNadia(find.text('Accept')));
      await tester.pumpAndSettle();

      expect(_nadia, findsOneWidget);
      expect(_inNadia(find.text('Accept')), findsOneWidget);
      expect(_inNadia(find.text('Friends')), findsNothing);
      expect(find.text(_failure), findsOneWidget);
    });
  });

  // Flutter runs animations at 5% of their length then, clocks included
  // (a MediaQuery override doesn't do that).
  testWidgets("the answer shows for its 400 ms with the phone's animations "
      'off', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(
          body: TikumAnswerButtons(
            onDecline: () {},
            onAccept: () {},
            foldAfterAnswer: true,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Accept'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_foldHeight(tester, find.text('Friends')), greaterThan(0));
    await tester.pumpAndSettle();
    expect(_foldHeight(tester, find.text('Friends')), 0);
  });

  testWidgets('blocked user row folds on Unblock', (tester) async {
    await _pump(tester, '/settings/blocked');
    final rows = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('blocked-u'),
      skipOffstage: false,
    );
    expect(rows, findsWidgets);
    final row = find.byKey(tester.widget(rows.first).key!, skipOffstage: false);
    final full = _foldHeight(tester, row);
    expect(full, greaterThan(0));

    await tester.tap(find.descendant(of: row, matching: find.text('Unblock')));
    await tester.pump();
    expect(await _seenFolding(tester, row, full), isTrue);

    await tester.pumpAndSettle();
    expect(row, findsNothing);
  });
}
