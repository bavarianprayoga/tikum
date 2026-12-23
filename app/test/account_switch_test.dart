import 'dart:async' show Completer, unawaited;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show Scaffold;
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/local_store.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart' show TikumTabBar;
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/login_screen.dart';
import 'package:tikum/features/auth/set_password_screen.dart';
import 'package:tikum/features/chats/inbox_screen.dart';
import 'package:tikum/main.dart';

import 'auth_state_test.dart' show FakeGateway;
import 'test_app.dart';

/// Answers from the sample backend, or never while [hold] is set: the next
/// account's answers are still on their way. A GET of a path in [down] fails
/// as without a connection.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  bool hold = false;
  final down = <String>{};

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (hold) return Completer<Object?>().future;
    if (method == 'GET' && down.contains(path)) {
      throw const TikumApiException(0, connectionErrorMessage);
    }
    return _backend.handle(method, path, query: query, body: body);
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

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(TikumTabBar), matching: find.text(label)),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  // architecture.md § Data freshness: signing out starts the app's state
  // again empty, so the next account never sees the last one's answers
  // while its own load.
  testWidgets('the next account sees nothing of the last one while it loads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final backend = fileBackedBackend();
    final transport = _Transport(backend);
    // What a new scope's sign-in state starts from, as Supabase's session
    // decides it in main().
    var hasSession = true;
    await tester.pumpWidget(
      TikumRoot(
        retry: tikumRetry,
        overrides: [
          // As in main(): the API follows the sign-in.
          apiProvider.overrideWith((ref) {
            ref.watch(authProvider.select((auth) => auth.signedIn));
            return TikumApi(backend: backend, live: transport);
          }),
          authProvider.overrideWith(
            () => AuthNotifier(AuthState(signedIn: hasSession)),
          ),
          fixedLocation(),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final name = _container(tester).read(meProvider).requireValue.name;
    await _openTab(tester, 'Social');
    await tester.pumpAndSettle();
    final chat = _container(tester).read(chatsProvider).requireValue.first;
    expect(find.text(chat.title), findsWidgets);

    hasSession = false;
    await _container(tester).read(authProvider.notifier).signOut();
    await tester.pumpAndSettle();
    expect(_container(tester).read(authProvider).signedIn, isFalse);

    transport.hold = true;
    await _container(tester)
        .read(authProvider.notifier)
        .signIn('next@example.com', 'password123');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(_container(tester).read(meProvider).hasValue, isFalse);
    await _openTab(tester, 'Home');
    expect(find.text(chat.title), findsNothing);
    await _openTab(tester, 'Social');
    expect(find.text(chat.title), findsNothing);
    _router(tester).push<void>('/profile');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(name), findsNothing);
  });

  // A reset link signs in without signedIn; the scope stays, or the new
  // one would read the session as a plain sign-in and go Home.
  testWidgets('a reset link while signed in still opens Set new password', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final gateway = FakeGateway()..hasSession = true;
    await tester.pumpWidget(
      TikumRoot(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(fileBackedApi()),
          authProvider.overrideWith(
            () =>
                AuthNotifier(AuthState(signedIn: gateway.hasSession), gateway),
          ),
          fixedLocation(),
        ],
      ),
    );
    await tester.pumpAndSettle();

    gateway.recovery.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(SetPasswordScreen), findsOneWidget);
  });

  // The scope stays, so its providers still hold the last answers.
  for (final (whose, next, stays) in [
    ("someone else's hides the last account's chats", 'u-next', false),
    ('my own keeps my chats', 'u-me', true),
  ]) {
    testWidgets('a reset link of $whose when they fail to load', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final backend = fileBackedBackend();
      final transport = _Transport(backend);
      final gateway = FakeGateway()..hasSession = true;
      var userId = 'u-me';
      await tester.pumpWidget(
        TikumRoot(
          retry: tikumRetry,
          overrides: [
            // Both as in main().
            apiProvider.overrideWith((ref) {
              ref.watch(authProvider.select((auth) => auth.signedIn));
              return TikumApi(backend: backend, live: transport);
            }),
            localStoreProvider.overrideWith(
              (ref) => ref.watch(authProvider.select((auth) => auth.signedIn))
                  ? _EmptyStore(userId)
                  : null,
            ),
            authProvider.overrideWith(
              () => AuthNotifier(
                AuthState(signedIn: gateway.hasSession),
                gateway,
              ),
            ),
            fixedLocation(),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await _openTab(tester, 'Social');
      await tester.pumpAndSettle();
      final chat = _container(tester).read(chatsProvider).requireValue.first;
      expect(find.text(chat.title), findsWidgets);

      userId = next;
      transport.down.add('/chats');
      gateway.recovery.add(null);
      await tester.pumpAndSettle();
      unawaited(
        _container(tester)
            .read(authProvider.notifier)
            .setNewPassword('password123'),
      );
      await tester.pumpAndSettle();
      await _openTab(tester, 'Social');
      // Past the automatic retries (tikumRetry).
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text(chat.title), stays ? findsWidgets : findsNothing);
      expect(
        find.text("Couldn't load your chats. Pull down to try again."),
        stays ? findsNothing : findsOneWidget,
      );
    });
  }

  // A session that ends on its own (a refresh that failed for good) signs
  // out without Log out: Log in keeps the tab it was on, as before the new
  // scope. (A page pushed over the tabs was never kept: the redirect runs
  // on the tab under it.)
  testWidgets('after a session ends on its own, logging in goes back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final gateway = FakeGateway()..hasSession = true;
    await tester.pumpWidget(
      TikumRoot(
        retry: tikumRetry,
        overrides: [
          apiProvider.overrideWithValue(fileBackedApi()),
          authProvider.overrideWith(
            () =>
                AuthNotifier(AuthState(signedIn: gateway.hasSession), gateway),
          ),
          fixedLocation(),
        ],
      ),
    );
    await tester.pumpAndSettle();
    _router(tester).go('/inbox');
    await tester.pumpAndSettle();
    expect(find.byType(InboxScreen), findsOneWidget);

    gateway.hasSession = false;
    gateway.ended.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);

    gateway.hasSession = true;
    await _container(tester)
        .read(authProvider.notifier)
        .signIn('alvin@mail.com', 'password123');
    await tester.pumpAndSettle();
    expect(find.byType(InboxScreen), findsOneWidget);
  });
}
