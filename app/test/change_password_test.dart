import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show Scaffold, TextField;
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_gateway.dart' show AuthFailure;
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/auth/reset_password_screen.dart'
    show resetLinkSentMessage;
import 'package:tikum/main.dart';

import 'auth_state_test.dart' show FakeGateway;
import 'test_app.dart';

/// The sample backend, with `POST /accounts/lookup` answering [account].
class _Lookup implements ApiTransport {
  _Lookup(this._backend, this.account);

  final SampleBackend _backend;
  final String account;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'POST' && path == '/accounts/lookup') {
      return {'account': account};
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Signed in on Supabase Auth's stand-in, with my account answering
/// [account] to the lookup, on Change password.
Future<FakeGateway> _open(WidgetTester tester, String account) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final gateway = FakeGateway()..hasSession = true;
  final backend = fileBackedBackend();
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: _Lookup(backend, account)),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(signedIn: true), gateway),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  GoRouter.of(tester.element(find.byType(Scaffold).first))
      .push<void>('/settings/password');
  await tester.pumpAndSettle();
  return gateway;
}

void main() {
  // An account made with Google has no current password to type: the
  // screen sends the link that sets one instead.
  testWidgets('a Google account gets the link that sets a password', (
    tester,
  ) async {
    final gateway = await _open(tester, 'google');

    expect(find.text(googleAccountMessage), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Send link'));
    await tester.pumpAndSettle();

    expect(gateway.calls, ['reset alvin@mail.com $authCallbackUrl']);
    expect(find.text(resetLinkSentMessage), findsOneWidget);
  });

  // It appeared as soon as the empty field was tapped.
  testWidgets("That's not your current password shows only once refused", (
    tester,
  ) async {
    final gateway = await _open(tester, 'password');
    final fields = find.byType(TextField);
    await tester.tap(fields.first);
    await tester.pumpAndSettle();
    expect(find.text(wrongCurrentPasswordMessage), findsNothing);

    await tester.enterText(fields.at(0), 'wrongpass1');
    await tester.enterText(fields.at(1), 'newpass12');
    await tester.enterText(fields.at(2), 'newpass12');
    await tester.pumpAndSettle();
    expect(find.text(wrongCurrentPasswordMessage), findsNothing);
    gateway.failure = AuthFailure.invalidCredentials;
    await tester.tap(find.text('Update password'));
    await tester.pumpAndSettle();
    expect(find.text(wrongCurrentPasswordMessage), findsOneWidget);
  });

  testWidgets('an account with a password can ask for the link too', (
    tester,
  ) async {
    final gateway = await _open(tester, 'password');

    expect(find.text('Current password'), findsOneWidget);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();

    expect(gateway.calls, ['reset alvin@mail.com $authCallbackUrl']);
    expect(find.text(resetLinkSentMessage), findsOneWidget);
  });
}
