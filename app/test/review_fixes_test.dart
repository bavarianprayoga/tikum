import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/router.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/labels.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/main.dart';

/// Checks for the HIGH findings of the 2026-12-01 Flutter review.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only failures that can pass on their own are retried', () {
    expect(tikumRetry(0, const TikumApiException(404, 'x')), isNull);
    expect(
      tikumRetry(0, const TikumApiException(0, 'x')),
      const Duration(milliseconds: 200),
    );
    expect(
      tikumRetry(2, const TikumApiException(503, 'x')),
      const Duration(milliseconds: 800),
    );
    expect(tikumRetry(3, const TikumApiException(503, 'x')), isNull);
    expect(tikumRetry(0, StateError('bug')), isNull);
  });

  test('a failure without an API answer becomes status 0', () async {
    final api = TikumApi(
      backend: SampleBackend(
        loadAsset: (_) async => throw Exception('offline'),
      ),
    );
    await expectLater(
      api.get('/me'),
      throwsA(
        isA<TikumApiException>()
            .having((e) => e.statusCode, 'statusCode', 0)
            .having((e) => e.message, 'message', connectionErrorMessage),
      ),
    );
  });

  test('the next user after a sign-out gets a fresh API', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);

    await auth.signIn('a@mail.com', 'password1');
    final first = container.read(apiProvider);
    auth.signOut();
    await auth.signIn('b@mail.com', 'password1');

    expect(container.read(apiProvider), isNot(same(first)));
  });

  test('sign-up checks name and email; a reset needs a valid email', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);

    final errors = await auth.signUp(
      '',
      'newbie',
      'not-an-email',
      'secret123',
      'secret123',
    );
    expect(errors.name, nameRequiredMessage);
    expect(errors.email, invalidEmailMessage);
    expect(container.read(authProvider).signedIn, isFalse);

    expect(await auth.sendPasswordReset(''), invalidEmailMessage);
    expect(await auth.sendPasswordReset('a@mail.com'), isNull);
  });

  group('authRedirect', () {
    const signedOut = AuthState();
    const signedIn = AuthState(signedIn: true);
    String? go(AuthState auth, String uri) =>
        authRedirect(auth, Uri.parse(uri));

    test('a link opened signed out comes back after login', () {
      final login = go(signedOut, '/session/s1');
      expect(login, '/login?from=%2Fsession%2Fs1');
      expect(go(signedIn, login!), '/session/s1');
    });

    test('only in-app links are followed', () {
      expect(go(signedIn, '/login?from=%2F%2Fevil.com'), '/home');
      expect(go(signedIn, '/login?from=https%3A%2F%2Fevil.com'), '/home');
      expect(go(signedIn, '/login?from=%2Freset-password'), '/home');
      expect(go(signedIn, '/login?from=%2Fset-password'), '/home');
    });

    test('a reset link that signed in opens Set new password', () {
      const setting = AuthState(settingPassword: true);
      expect(go(setting, '/home'), '/set-password');
      expect(go(setting, 'tikum://auth-callback?code=c1'), '/set-password');
      expect(go(setting, '/set-password'), isNull);
      // Saved: signed in, on to Home.
      expect(go(signedIn, '/set-password'), '/home');
    });

    test('a reset link waits on Login; an expired one opens 1d', () {
      expect(go(signedOut, 'tikum://auth-callback?code=c1'), '/login');
      const expired =
          'tikum://auth-callback#error=access_denied&error_code=otp_expired'
          '&error_description=Email+link+is+invalid+or+has+expired';
      expect(go(signedOut, expired), '/reset-password?expired=1');
      expect(
        go(signedOut, 'tikum://auth-callback?error_code=otp_expired'),
        '/reset-password?expired=1',
      );
      expect(go(signedOut, '/reset-password?expired=1'), isNull);
      expect(go(signedIn, expired), '/home');
    });

    test('restoring a session waits on the splash screen', () {
      expect(
        go(const AuthState(initializing: true), '/session/s1'),
        '/splash?from=%2Fsession%2Fs1',
      );
      expect(go(signedIn, '/splash?from=%2Fsession%2Fs1'), '/session/s1');
      expect(
        go(signedOut, '/splash?from=%2Fsession%2Fs1'),
        '/login?from=%2Fsession%2Fs1',
      );
    });

    test('onboarding first; plain pages stay', () {
      expect(
        go(const AuthState(signedIn: true, needsOnboarding: true), '/home'),
        '/onboarding',
      );
      expect(go(signedIn, '/home'), isNull);
      expect(go(signedOut, '/home'), '/login');
    });
  });

  test('runOnce ignores a second tap while the first runs', () async {
    final gate = Completer<void>();
    var runs = 0;
    final first = runOnce(() async {
      runs++;
      await gate.future;
    });
    expect(await runOnce(() async => runs++), isFalse);
    gate.complete();
    expect(await first, isTrue);
    expect(runs, 1);
    expect(await runOnce(() async => runs++), isTrue);
  });

  testWidgets('a text field is read with its label', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        // The widgets read their colours from the theme's TikumPalette.
        theme: tikumTheme(),
        home: const Scaffold(
          body: TikumTextField(label: 'Email', hint: 'you@example.com'),
        ),
      ),
    );
    // Label, then the hint while it is empty: "Email, you@example.com,
    // edit box" (before the fix it was only the hint).
    expect(
      tester.getSemantics(find.byType(EditableText)),
      isSemantics(label: 'Email\nyou@example.com', isTextField: true),
    );
    semantics.dispose();
  });

  testWidgets('the in-app text size adds to the phone font size', (
    tester,
  ) async {
    late double seen;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [textScaleProvider.overrideWithValue(1.15)],
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: TikumTextScale(
            child: Builder(
              builder: (context) {
                seen = MediaQuery.textScalerOf(context).scale(10);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    expect(seen, closeTo(10 * 1.5 * 1.15, 0.001));
  });

  // Audit B8: a saved profile photo showed as initials everywhere.
  testWidgets('the avatar shows the photo, or the initials without one', (
    tester,
  ) async {
    Future<void> pump(String? photoUrl) => tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: TikumAvatar('AW', size: 72, photoUrl: photoUrl),
      ),
    );

    await pump('assets/images/sessions/board-game-night.jpg');
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('AW'), findsNothing);

    await pump(null);
    expect(find.byType(Image), findsNothing);
    expect(find.text('AW'), findsOneWidget);
  });

  // Audit B12: the active tab was the accent, 2.3:1 on the dark bar.
  testWidgets('the active tab is light purple in dark mode, accent in light', (
    tester,
  ) async {
    Future<Color?> activeLabelColor(Brightness brightness) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(brightness),
          home: Scaffold(
            bottomNavigationBar: TikumTabBar(currentIndex: 0, onTap: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle(); // the theme change animates
      return tester.widget<Text>(find.text('Home')).style?.color;
    }

    expect(await activeLabelColor(Brightness.dark), const Color(0xFFB7A3F0));
    expect(await activeLabelColor(Brightness.light), TikumColors.accent);
  });
}
