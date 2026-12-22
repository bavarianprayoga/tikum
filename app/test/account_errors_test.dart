import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/feedback.dart' show TikumLoadError;
import 'package:tikum/features/auth/login_screen.dart';

import 'test_app.dart';

/// Answers from the sample backend, except GETs of [failing], which throw
/// [failure], and DELETE /me, which waits for [deletion].
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  String? failing;
  TikumApiException failure = const TikumApiException(
    0,
    connectionErrorMessage,
  );
  final deletion = Completer<Object?>();

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET' && path == failing) throw failure;
    if (method == 'DELETE' && path == '/me') return deletion.future;
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// The app on [location], pushed over Home, with GETs of [failing] failing.
Future<_Transport> _open(
  WidgetTester tester,
  String location, {
  String? failing,
}) async {
  final backend = fileBackedBackend();
  final transport = _Transport(backend)..failing = failing;
  await pumpTikumApp(
    tester,
    api: TikumApi(backend: backend, live: transport),
  );
  unawaited(
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push(location),
  );
  // Past the automatic retries.
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
  return transport;
}

void main() {
  for (final (location, path, title) in const [
    ('/profile', '/me', "Couldn't load your profile"),
    ('/profile/edit', '/me', "Couldn't load your profile"),
    ('/user/u-raka', '/users/u-raka', "Couldn't load this profile"),
    (
      '/friends',
      '/friends',
      "Couldn't load your friends. Pull down to "
          'try again.',
    ),
    ('/friends/add', '/users/suggestions', "Couldn't load people"),
    ('/settings/blocked', '/blocks', "Couldn't load blocked users"),
    (
      '/user/u-raka/friends',
      '/users/u-raka/friends',
      "Couldn't load "
          'friends. Pull down to try again.',
    ),
    (
      '/user/u-yoga/sessions',
      '/users/u-yoga/sessions',
      "Couldn't load "
          'these sessions. Pull down to try again.',
    ),
  ]) {
    testWidgets('$location that failed to load has Try again', (tester) async {
      final transport = await _open(tester, location, failing: path);
      expect(find.text(title), findsOneWidget);

      transport.failing = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byType(TikumLoadError), findsNothing);
    });
  }

  testWidgets('a failed reload keeps their friends on screen, unless the list '
      'is hidden now', (tester) async {
    final transport = await _open(tester, '/user/u-raka/friends');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).last),
    );
    Future<void> reload() async {
      container.invalidate(userFriendsProvider('u-raka'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }

    transport.failing = '/users/u-raka/friends';
    await reload();
    expect(find.text('Andre Putra'), findsOneWidget);

    transport.failure = const TikumApiException(
      403,
      'Hidden',
      code: 'FRIENDS_HIDDEN',
    );
    await reload();
    expect(find.text('Andre Putra'), findsNothing);
    expect(find.text('This friends list is private'), findsOneWidget);
  });

  // The skeleton stayed forever, and Log out with it.
  testWidgets('Settings without a profile can try again and log out', (
    tester,
  ) async {
    final transport = await _open(tester, '/settings', failing: '/me');
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    transport.failing = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Change password'), findsOneWidget);
  });

  testWidgets('deleting the account signs out after Settings was left', (
    tester,
  ) async {
    final transport = await _open(tester, '/settings');
    await tester.ensureVisible(find.text('Delete account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Hold to delete').first),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 2));
    await hold.up();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Danger zone'), findsNothing);

    transport.deletion.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
