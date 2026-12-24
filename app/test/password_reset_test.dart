import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/api_client.dart';
import 'package:tikum/core/api/tikum_api.dart';
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/auth/login_screen.dart';
import 'package:tikum/features/auth/onboarding_screen.dart';
import 'package:tikum/features/auth/password_field.dart';
import 'package:tikum/features/auth/reset_password_screen.dart';
import 'package:tikum/features/auth/set_password_screen.dart';
import 'package:tikum/features/auth/suspended_screen.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/main.dart';

import 'api_client_test.dart' show FakeAdapter, FakeTokens;
import 'auth_state_test.dart' show FakeGateway;
import 'test_app.dart';

/// The app signed out, with Supabase Auth replaced by [gateway].
Future<void> _pump(WidgetTester tester, FakeGateway gateway) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        authProvider.overrideWith(
          () => AuthNotifier(const SignedOut(), gateway),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(LoginScreen), findsOneWidget);
}

/// [link] opening the app, as Android hands it to Flutter's router.
Future<void> _openLink(WidgetTester tester, String link) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.navigation.name,
    SystemChannels.navigation.codec.encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': link, 'state': null}),
    ),
    (_) {},
  );
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumPasswordField, label),
  matching: find.byType(TextField),
);

void main() {
  testWidgets('Forgot password? sends the link and says so on Login', (
    tester,
  ) async {
    final gateway = FakeGateway();
    await _pump(tester, gateway);

    // The sample profile's email has a password.
    await tester.enterText(find.byType(TextField), 'alvin@mail.com');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.byType(ResetPasswordScreen), findsOneWidget);
    expect(find.text('Open the link on this phone'), findsOneWidget);
    expect(find.text(resetLinkExpiredMessage), findsNothing);
    // The email typed on Login is filled in.
    expect(find.text('alvin@mail.com'), findsOneWidget);

    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();

    expect(gateway.calls, ['reset alvin@mail.com tikum://auth-callback']);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text(resetLinkSentMessage), findsOneWidget);
  });

  testWidgets('a reset link opens Set new password, and saving goes Home', (
    tester,
  ) async {
    final gateway = FakeGateway();
    await _pump(tester, gateway);

    await _openLink(tester, 'tikum://auth-callback?code=c1');
    expect(find.byType(LoginScreen), findsOneWidget);
    // supabase_flutter exchanged the code for a session.
    gateway.userId = sampleUserId;
    gateway.recovery.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(SetPasswordScreen), findsOneWidget);

    // The sign-up rule: a letter and a number.
    await tester.enterText(_field('New password'), 'abcdefgh');
    await tester.enterText(_field('Confirm new password'), 'abcdefgh');
    await tester.tap(find.text('Update password'));
    await tester.pumpAndSettle();
    expect(find.text(weakPasswordMessage), findsOneWidget);
    expect(gateway.calls, isEmpty);

    await tester.enterText(_field('New password'), 'newpass12');
    await tester.enterText(_field('Confirm new password'), 'newpass13');
    await tester.tap(find.text('Update password'));
    await tester.pumpAndSettle();
    expect(find.text(passwordMismatchMessage), findsOneWidget);
    expect(gateway.calls, isEmpty);

    await tester.enterText(_field('Confirm new password'), 'newpass12');
    await tester.tap(find.text('Update password'));
    await tester.pumpAndSettle();
    expect(gateway.calls, ['setPassword']);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('Password updated'), findsOneWidget);
  });

  testWidgets('an expired reset link opens 1d to send a new one', (
    tester,
  ) async {
    final gateway = FakeGateway();
    await _pump(tester, gateway);

    await _openLink(
      tester,
      'tikum://auth-callback#error=access_denied&error_code=otp_expired'
      '&error_description=Email+link+is+invalid+or+has+expired',
    );
    expect(find.byType(ResetPasswordScreen), findsOneWidget);
    expect(find.text(resetLinkExpiredMessage), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TikumTextField, 'Email'),
      'dio@example.com',
    );
    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();
    expect(gateway.calls, ['reset dio@example.com tikum://auth-callback']);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text(resetLinkSentMessage), findsOneWidget);
  });

  testWidgets('a suspended account at launch sees only the suspension '
      'screen until it signs out', (tester) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final gateway = FakeGateway()..userId = sampleUserId;
    // GET /me goes to the API, which answers ACCOUNT_SUSPENDED.
    final adapter = FakeAdapter()
      ..reply(403, {
        'statusCode': 403,
        'error': 'Forbidden',
        'code': 'ACCOUNT_SUSPENDED',
        'message': 'This account is suspended',
        'suspended_until': '2026-12-18T07:00:00.000Z',
      });
    await tester.pumpWidget(
      ProviderScope(
        retry: tikumRetry,
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const Ready(sampleUserId), gateway),
          ),
          apiTransportProvider.overrideWith(
            (ref) => ApiClient(
              apiUrl: 'http://10.0.2.2:3000',
              tokens: FakeTokens('token-1'),
              onSuspended: (until) =>
                  ref.read(authProvider.notifier).suspend(until),
              dio: Dio()..httpClientAdapter = adapter,
            ),
          ),
          apiProvider.overrideWith(
            (ref) => TikumApi(
              backend: fileBackedBackend(),
              live: ref.watch(apiTransportProvider),
              routes: const {'GET /me'},
            ),
          ),
          fixedLocation(),
        ],
        child: const TikumApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(adapter.requests.single.path, '/me');
    expect(find.byType(SuspendedScreen), findsOneWidget);
    expect(find.text('Your account is suspended'), findsOneWidget);
    // 07:00 UTC is 14:00 in Jakarta, the same day.
    expect(
      find.text('You can use Tikum again on Fri 18 Dec 2026'),
      findsOneWidget,
    );
    expect(find.byType(HomeScreen), findsNothing);

    // A link can't open the app around it.
    await _openLink(tester, 'tikum://app/s/s1');
    expect(find.byType(SuspendedScreen), findsOneWidget);

    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(gateway.calls, ['signOut']);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  // The account stays the same, so nothing else asks for Me again.
  for (final (what, code, screen) in [
    ('a suspended account', 'ACCOUNT_SUSPENDED', SuspendedScreen),
    ('an account without a profile', 'PROFILE_REQUIRED', OnboardingScreen),
  ]) {
    testWidgets('$what is still that after its own reset link', (tester) async {
      tester.view.physicalSize = const Size(1236, 2751);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final gateway = FakeGateway()..userId = sampleUserId;
      final adapter = FakeAdapter();
      // At launch, for POST /me/password-changed and after the new password.
      for (var i = 0; i < 3; i++) {
        adapter.reply(403, {
          'code': code,
          'message': what,
          'suspended_until': '2026-12-18T07:00:00.000Z',
        });
      }
      await tester.pumpWidget(
        ProviderScope(
          retry: tikumRetry,
          overrides: [
            authProvider.overrideWith(() => AuthNotifier(null, gateway)),
            apiTransportProvider.overrideWith(
              (ref) => ApiClient(
                apiUrl: 'http://10.0.2.2:3000',
                tokens: FakeTokens('token-1'),
                onProfileRequired: () =>
                    ref.read(authProvider.notifier).requireOnboarding(),
                onSuspended: (until) =>
                    ref.read(authProvider.notifier).suspend(until),
                dio: Dio()..httpClientAdapter = adapter,
              ),
            ),
            apiProvider.overrideWith(
              (ref) => TikumApi(
                backend: fileBackedBackend(),
                live: ref.watch(apiTransportProvider),
                routes: const {'GET /me', 'POST /me/password-changed'},
              ),
            ),
            fixedLocation(),
          ],
          child: const TikumApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(screen), findsOneWidget);

      gateway.recovery.add(null);
      await tester.pumpAndSettle();
      await tester.enterText(_field('New password'), 'newpass12');
      await tester.enterText(_field('Confirm new password'), 'newpass12');
      await tester.tap(find.text('Update password'));
      await tester.pumpAndSettle();
      expect(gateway.calls, ['setPassword']);
      expect(find.byType(screen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
    });
  }
}
