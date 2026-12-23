import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/local_store.dart';
import 'package:tikum/core/models/models.dart' show Json;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/pull_to_refresh.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/chats/chat_navigation.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/discover/browse_session_card.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/main.dart' show TikumApp, TikumBrokenWidget;

import 'test_app.dart';

/// Answers from the sample backend. A GET of a path in [down] fails as it
/// does without a connection; one in [answers] gets that answer.
class _Network implements ApiTransport {
  _Network(this._backend);

  final SampleBackend _backend;
  final down = <String>{};
  final answers = <String, Json>{};

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET' && down.contains(path)) {
      throw const TikumApiException(0, connectionErrorMessage);
    }
    return answers[path] ??
        await _backend.handle(method, path, query: query, body: body);
  }
}

/// The device copies of [userId], none of them written yet.
class _EmptyStore extends Fake implements LocalStore {
  _EmptyStore(this.userId);

  @override
  final String userId;

  @override
  Future<Object?> read(String key) async => null;

  @override
  Future<void> write(String key, Object? json) async {}
}

Future<_Network> _pump(
  WidgetTester tester, {
  String location = '/home',
  Set<String> down = const {},
}) async {
  final backend = fileBackedBackend();
  final network = _Network(backend)..down.addAll(down);
  await pumpTikumApp(
    tester,
    api: TikumApi(backend: backend, live: network),
  );
  if (location != '/home') {
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go(location);
  }
  await _settle(tester);
  return network;
}

/// Past the automatic retries of a failed load (tikumRetry).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<void> _pull(WidgetTester tester) async {
  await tester.fling(
    find.byType(TikumPullToRefresh),
    const Offset(0, 500),
    1000,
  );
  await _settle(tester);
}

/// The app goes to the background and comes back, which reloads the lists.
Future<void> _leaveAndReturn(WidgetTester tester) async {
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
  await _settle(tester);
}

void main() {
  group('coming back offline keeps', () {
    testWidgets('Home', (tester) async {
      final network = await _pump(tester);
      expect(find.text('Your tickets'), findsOneWidget);

      network.down.addAll(['/home', '/me/sessions']);
      await _leaveAndReturn(tester);

      expect(find.text("Couldn't load Home"), findsNothing);
      expect(find.text('Your tickets'), findsOneWidget);
    });

    testWidgets('a category', (tester) async {
      final network = await _pump(
        tester,
        location: '/discover/category/sports',
      );
      expect(find.byType(BrowseSessionCard), findsWidgets);

      network.down.add('/sessions');
      await _leaveAndReturn(tester);

      expect(find.text("Couldn't load sessions"), findsNothing);
      expect(find.byType(BrowseSessionCard), findsWidgets);
    });

    testWidgets('search results', (tester) async {
      final network = await _pump(tester, location: '/discover');
      await tester.enterText(find.byType(EditableText), 'padel');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('Padel Fun Match'), findsOneWidget);

      network.down.add('/sessions');
      await _leaveAndReturn(tester);

      expect(find.text("Couldn't search sessions"), findsNothing);
      expect(find.text('Padel Fun Match'), findsOneWidget);
    });
  });

  // A reset link can sign someone else in while the app runs.
  testWidgets("Home never keeps another account's when mine doesn't load", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final backend = fileBackedBackend();
    final network = _Network(backend);
    final api = TikumApi(backend: backend, live: network);
    Future<void> openAs(String userId) => tester.pumpWidget(
      ProviderScope(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(api),
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(signedIn: true)),
          ),
          fixedLocation(),
          localStoreProvider.overrideWithValue(_EmptyStore(userId)),
        ],
        child: const TikumApp(),
      ),
    );
    await openAs('u-before');
    await tester.pumpAndSettle();
    expect(find.text('Your tickets'), findsOneWidget);

    network.down.addAll(['/home', '/me/sessions']);
    await openAs('u-next');
    await _settle(tester);
    expect(find.text("Couldn't load Home"), findsOneWidget);
    expect(find.text('Your tickets'), findsNothing);

    network.down.remove('/home');
    await tester.tap(find.text('Try again'));
    await _settle(tester);
    expect(find.text('Browse by category'), findsOneWidget);
    expect(find.text('Your tickets'), findsNothing);
  });

  // The old content stays, and nothing said it was old.
  testWidgets('a pull that fails says so, once', (tester) async {
    final network = await _pump(tester);
    network.down.addAll(['/home', '/me/sessions']);
    await _pull(tester);
    expect(find.text('Your tickets'), findsOneWidget);
    expect(find.text(connectionErrorMessage), findsOneWidget);
  });

  testWidgets('a pull on an error state leaves it at that', (tester) async {
    await _pump(tester, location: '/notifications', down: {'/notifications'});
    await _pull(tester);
    expect(
      find.text("Couldn't load your notifications. Pull down to try again."),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
  });

  // A failed load is tried again only while something listens to it. Without
  // a page that does, the chat never opened and no other action (runOnce)
  // worked until the app was restarted.
  testWidgets("a session's chat says it's offline, and opens later", (
    tester,
  ) async {
    final network = await _pump(tester, down: {'/sessions/s19'});
    final home = tester.element(find.byType(HomeScreen));
    void open() => unawaited(openSessionChat(home, home as WidgetRef, 's19'));
    open();
    await _settle(tester);
    expect(find.text(connectionErrorMessage), findsOneWidget);

    network.down.clear();
    open();
    await _settle(tester);
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  // A first load that fails can be tried again on the page itself.
  for (final (page, location, down, error, loaded) in [
    ('Home', '/home', '/home', "Couldn't load Home", 'Your tickets'),
    (
      "Discover's categories",
      '/discover',
      '/categories',
      "Couldn't load categories",
      'Sports',
    ),
    (
      'a category',
      '/discover/category/sports',
      '/sessions',
      "Couldn't load sessions",
      'Basketball 3x3',
    ),
    (
      'Notifications',
      '/notifications',
      '/notifications',
      "Couldn't load your notifications. Pull down to try again.",
      'Waiting for you',
    ),
    (
      "Who's going",
      '/session/s19/participants',
      '/sessions/s19/participants',
      "Couldn't load who's going",
      'Requests',
    ),
    // The people alone aren't enough: it stayed on its skeleton.
    (
      "Who's going without its session",
      '/session/s19/participants',
      '/sessions/s19',
      "Couldn't load who's going",
      'Requests',
    ),
    (
      'Attendance',
      '/session/s1/attendance',
      '/sessions/s1/participants',
      "Couldn't load who's going",
      'Check all',
    ),
    (
      'Invite friends',
      '/session/s19/invite',
      '/friends',
      "Couldn't load your friends",
      'Invite',
    ),
  ]) {
    testWidgets('$page loads after Try again', (tester) async {
      final network = await _pump(tester, location: location, down: {down});
      expect(find.text(error), findsOneWidget);
      expect(find.text(loaded), findsNothing);

      network.down.clear();
      await tester.tap(find.text('Try again'));
      await _settle(tester);

      expect(find.text(error), findsNothing);
      expect(find.text(loaded), findsWidgets);
    });
  }

  // It stands in for any widget, also one above the theme and the app.
  testWidgets('the release error widget needs no app around it', (
    tester,
  ) async {
    await tester.pumpWidget(const TikumBrokenWidget());
    expect(tester.takeException(), isNull);
    expect(find.text(genericErrorMessage), findsOneWidget);
  });

  testWidgets("Invite friends doesn't tell someone without friends that all "
      'of them are in', (tester) async {
    final network = await _pump(tester);
    network.answers['/friends'] = {'items': <Object?>[]};
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go('/session/s19/invite');
    await _settle(tester);

    expect(
      find.text('All your friends are already in this session'),
      findsNothing,
    );
    expect(find.text('No friends yet'), findsOneWidget);
  });
}
