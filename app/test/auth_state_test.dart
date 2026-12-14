import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
import 'package:tikum/core/api/tikum_api.dart'
    show
        ApiTransport,
        TikumApiException,
        apiTransportProvider,
        connectionErrorMessage;
import 'package:tikum/features/auth/auth_gateway.dart';
import 'package:tikum/features/auth/auth_state.dart';

/// Supabase Auth stand-in: fails with [failure] when set.
class FakeGateway implements AuthGateway {
  AuthFailure? failure;
  bool sessionOnSignUp = true;
  final ended = StreamController<void>.broadcast();
  final calls = <String>[];

  @override
  bool hasSession = false;

  @override
  Stream<void> get sessionEnded => ended.stream;

  @override
  Future<void> signIn(String email, String password) async {
    calls.add('signIn $email');
    final f = failure;
    if (f != null) throw f;
  }

  @override
  Future<bool> signUp({required String email, required String password}) async {
    calls.add('signUp $email');
    final f = failure;
    if (f != null) throw f;
    hasSession = sessionOnSignUp;
    return sessionOnSignUp;
  }

  @override
  Future<void> verifySignUpCode({
    required String email,
    required String code,
  }) async {
    calls.add('verify $email $code');
    final f = failure;
    if (f != null) throw f;
    hasSession = true;
  }

  @override
  Future<void> resendSignUpCode(String email) async {
    calls.add('resend $email');
    final f = failure;
    if (f != null) throw f;
  }

  /// What [setPassword] throws, apart from [failure].
  AuthFailure? setPasswordFailure;

  /// What [signInWithGoogle] returns: `false` = the picker was closed.
  bool googlePicked = true;

  @override
  Future<bool> signInWithGoogle() async {
    calls.add('google');
    final f = failure;
    if (f != null) throw f;
    return googlePicked;
  }

  @override
  Future<void> signOut() async => calls.add('signOut');

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    calls.add('changePassword');
    final f = failure;
    if (f != null) throw f;
  }

  final recovery = StreamController<void>.broadcast();

  @override
  Stream<void> get passwordRecovery => recovery.stream;

  @override
  Future<void> sendPasswordReset(
    String email, {
    required String redirectTo,
  }) async {
    calls.add('reset $email $redirectTo');
    final f = failure;
    if (f != null) throw f;
  }

  @override
  Future<void> setPassword(String password) async {
    calls.add('setPassword');
    final f = failure ?? setPasswordFailure;
    if (f != null) throw f;
  }

  @override
  String? metadataName = 'Dita';
}

/// Supabase's auth client with its auth events in [events] and the calls
/// the gateway makes recorded, so no request leaves the test.
class _StubAuth extends supabase.GoTrueClient {
  _StubAuth() : super(url: 'http://localhost', autoRefreshToken: false);

  final events = StreamController<supabase.AuthState>.broadcast();
  final calls = <String>[];

  @override
  Stream<supabase.AuthState> get onAuthStateChange => events.stream;

  @override
  Future<void> resetPasswordForEmail(
    String email, {
    String? redirectTo,
    String? captchaToken,
  }) async => calls.add('reset $email $redirectTo');

  @override
  Future<supabase.UserResponse> updateUser(
    supabase.UserAttributes attributes, {
    String? emailRedirectTo,
  }) async {
    calls.add('updateUser ${attributes.password}');
    return supabase.UserResponse.fromJson({});
  }
}

/// The API stand-in: records each request, throws [failure] when set.
class FakeTransport implements ApiTransport {
  Object? failure;
  final requests = <String>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    requests.add('$method $path');
    final f = failure;
    if (f != null) throw f;
    return null;
  }
}

void main() {
  late FakeGateway gateway;
  late ProviderContainer container;

  AuthNotifier notifier() => container.read(authProvider.notifier);
  AuthState state() => container.read(authProvider);

  group('with a gateway (Supabase Auth)', () {
    setUp(() {
      gateway = FakeGateway();
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(), gateway),
          ),
        ],
      );
      addTearDown(container.dispose);
      state(); // builds the notifier and subscribes to sessionEnded
    });

    test('signs in through the gateway', () async {
      expect(await notifier().signIn('dio@example.com', 'secret12'), isNull);
      expect(gateway.calls, ['signIn dio@example.com']);
      expect(state().signedIn, isTrue);
    });

    test('words a refused sign-in by its failure', () async {
      gateway.failure = AuthFailure.invalidCredentials;
      expect(await notifier().signIn('a@b.c', 'x'), wrongPasswordMessage);
      gateway.failure = AuthFailure.network;
      expect(await notifier().signIn('a@b.c', 'x'), connectionErrorMessage);
      expect(state().signedIn, isFalse);
    });

    test('a sign-up with a session asks for onboarding', () async {
      final result = await notifier().signUp(
        ' dio@example.com ',
        'secret12',
        'secret12',
      );
      expect(result.failed || result.codeSent, isFalse);
      expect(gateway.calls, ['signUp dio@example.com']);
      expect(state(), const AuthState(signedIn: true, needsOnboarding: true));
    });

    test('checks the password locally before calling Supabase', () async {
      final result = await notifier().signUp('d@e.f', 'short', 'x');
      expect(result.password, weakPasswordMessage);
      expect(result.confirm, passwordMismatchMessage);
      expect(gateway.calls, isEmpty);
    });

    test('a refused sign-up says why', () async {
      gateway.failure = AuthFailure.emailTaken;
      expect(
        (await notifier().signUp('d@e.f', 'secret12', 'secret12')).form,
        emailTakenMessage,
      );
      gateway.failure = AuthFailure.rateLimited;
      expect(
        (await notifier().signUp('d@e.f', 'secret12', 'secret12')).form,
        rateLimitedMessage,
      );
      expect(state().signedIn, isFalse);
    });

    test('a sign-up without a session asks for the code, which signs in and '
        'sets the password again', () async {
      gateway.sessionOnSignUp = false;
      final result = await notifier().signUp('d@e.f', 'secret12', 'secret12');
      expect(result.codeSent, isTrue);
      expect(state().signedIn, isFalse);

      expect(
        await notifier().verifySignUpCode('d@e.f', '12345', 'secret12'),
        codeRequiredMessage,
      );
      gateway.failure = AuthFailure.invalidCode;
      expect(
        await notifier().verifySignUpCode('d@e.f', '123456', 'secret12'),
        invalidCodeMessage,
      );
      expect(state().signedIn, isFalse);

      gateway.failure = null;
      // The password matches what an earlier sign-up set: Supabase says
      // same_password, which is fine.
      gateway.setPasswordFailure = AuthFailure.samePassword;
      expect(
        await notifier().verifySignUpCode('d@e.f', ' 123456 ', 'secret12'),
        isNull,
      );
      expect(gateway.calls, [
        'signUp d@e.f',
        'verify d@e.f 123456',
        'verify d@e.f 123456',
        'setPassword',
      ]);
      expect(state(), const AuthState(signedIn: true, needsOnboarding: true));
    });

    test('a retry after the password failed skips the used code', () async {
      gateway.sessionOnSignUp = false;
      await notifier().signUp('d@e.f', 'secret12', 'secret12');
      gateway.setPasswordFailure = AuthFailure.network;
      expect(
        await notifier().verifySignUpCode('d@e.f', '123456', 'secret12'),
        connectionErrorMessage,
      );
      gateway.setPasswordFailure = null;
      expect(
        await notifier().verifySignUpCode('d@e.f', '123456', 'secret12'),
        isNull,
      );
      expect(gateway.calls, [
        'signUp d@e.f',
        'verify d@e.f 123456',
        'setPassword',
        'setPassword',
      ]);
    });

    test(
      'Google sign-in signs in; a closed picker or a failure does not',
      () async {
        gateway.googlePicked = false;
        expect(await notifier().signInWithGoogle(), isNull);
        expect(state().signedIn, isFalse);

        gateway.googlePicked = true;
        gateway.failure = AuthFailure.googleUnavailable;
        expect(await notifier().signInWithGoogle(), googleUnavailableMessage);
        gateway.failure = AuthFailure.network;
        expect(await notifier().signInWithGoogle(), connectionErrorMessage);
        expect(state().signedIn, isFalse);

        gateway.failure = null;
        expect(await notifier().signInWithGoogle(), isNull);
        expect(state().signedIn, isTrue);
      },
    );

    test('signs out through the gateway', () async {
      await notifier().signIn('dio@example.com', 'secret12');
      await notifier().signOut();
      expect(gateway.calls.last, 'signOut');
      expect(state().signedIn, isFalse);
    });

    test('a session that ends elsewhere signs out', () async {
      await notifier().signIn('dio@example.com', 'secret12');
      gateway.ended.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(state().signedIn, isFalse);
    });

    test('PROFILE_REQUIRED sends a signed-in user to onboarding', () async {
      await notifier().signIn('dio@example.com', 'secret12');
      notifier().requireOnboarding();
      expect(state(), const AuthState(signedIn: true, needsOnboarding: true));
    });

    test('changes the password through the gateway', () async {
      expect(
        (await notifier().changePassword('oldpass12', 'newpass12')).isEmpty,
        isTrue,
      );
      expect(gateway.calls, ['changePassword']);
      gateway.failure = AuthFailure.invalidCredentials;
      expect(
        (await notifier().changePassword('wrongpass1', 'newpass12')).current,
        wrongCurrentPasswordMessage,
      );
      expect(
        (await notifier().changePassword('oldpass12', 'abcdefgh')).next,
        weakPasswordMessage,
      );
      expect(gateway.calls, ['changePassword', 'changePassword']);
    });

    test('a changed password posts the System tab notice', () async {
      final transport = FakeTransport();
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(signedIn: true), gateway),
          ),
          apiTransportProvider.overrideWithValue(transport),
        ],
      );
      addTearDown(container.dispose);

      expect(
        (await notifier().changePassword('oldpass12', 'newpass12')).isEmpty,
        isTrue,
      );
      expect(transport.requests, ['POST /me/password-changed']);

      // The password changed anyway, so a failed call still succeeds.
      transport.failure = const TikumApiException(404, 'Not found');
      expect(
        (await notifier().changePassword('oldpass12', 'newpass12')).isEmpty,
        isTrue,
      );
      expect(transport.requests, hasLength(2));

      // No notice when Supabase Auth refused the change.
      gateway.failure = AuthFailure.invalidCredentials;
      await notifier().changePassword('wrongpass1', 'newpass12');
      expect(transport.requests, hasLength(2));
    });
  });

  group('password reset, with a gateway', () {
    setUp(() {
      gateway = FakeGateway();
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(), gateway),
          ),
        ],
      );
      addTearDown(container.dispose);
      state(); // builds the notifier and subscribes to passwordRecovery
    });

    test('the link opens tikum://auth-callback', () async {
      expect(await notifier().sendPasswordReset(' dio@example.com '), isNull);
      expect(gateway.calls, ['reset dio@example.com tikum://auth-callback']);
    });

    test('a bad email or a failure says so', () async {
      expect(await notifier().sendPasswordReset('dio'), invalidEmailMessage);
      gateway.failure = AuthFailure.network;
      expect(
        await notifier().sendPasswordReset('dio@example.com'),
        connectionErrorMessage,
      );
      gateway.failure = AuthFailure.unknown;
      expect(
        await notifier().sendPasswordReset('dio@example.com'),
        authFailedMessage,
      );
    });

    test('a reset link that signed in asks for a new password', () async {
      gateway.hasSession = true; // the link's code became a session
      gateway.recovery.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(state(), const AuthState(settingPassword: true));
    });

    // Supabase hands a new listener every auth event since launch, and
    // each sign-out starts a new notifier.
    test("a reset link from before a sign-out doesn't ask again", () async {
      gateway.recovery.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(state(), const AuthState());
    });

    test(
      "a sign-out from before a reset link doesn't end its session",
      () async {
        gateway.hasSession = true;
        gateway.recovery.add(null);
        gateway.ended.add(null);
        await Future<void>.delayed(Duration.zero);
        expect(state(), const AuthState(settingPassword: true));
      },
    );

    test('the new password follows the sign-up rule', () async {
      gateway.hasSession = true;
      gateway.recovery.add(null);
      await Future<void>.delayed(Duration.zero);

      expect(await notifier().setNewPassword('abcdefgh'), weakPasswordMessage);
      expect(gateway.calls, isEmpty);
      expect(state().settingPassword, isTrue);

      expect(await notifier().setNewPassword('newpass12'), isNull);
      expect(gateway.calls, ['setPassword']);
      expect(state(), const AuthState(signedIn: true));
    });

    test('a saved new password posts the System tab notice once', () async {
      final transport = FakeTransport();
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(), gateway),
          ),
          apiTransportProvider.overrideWithValue(transport),
        ],
      );
      addTearDown(container.dispose);
      state();
      gateway.hasSession = true;
      gateway.recovery.add(null);
      await Future<void>.delayed(Duration.zero);

      // Refused by the rule or by Supabase Auth: no notice.
      await notifier().setNewPassword('abcdefgh');
      gateway.failure = AuthFailure.network;
      await notifier().setNewPassword('newpass12');
      expect(transport.requests, isEmpty);

      gateway.failure = null;
      expect(await notifier().setNewPassword('newpass12'), isNull);
      expect(transport.requests, ['POST /me/password-changed']);
      expect(state(), const AuthState(signedIn: true));
    });

    test('a failed notice still saves the new password', () async {
      final transport = FakeTransport()
        ..failure = const TikumApiException(404, 'Not found');
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(settingPassword: true), gateway),
          ),
          apiTransportProvider.overrideWithValue(transport),
        ],
      );
      addTearDown(container.dispose);

      expect(await notifier().setNewPassword('newpass12'), isNull);
      expect(transport.requests, ['POST /me/password-changed']);
      expect(state(), const AuthState(signedIn: true));
    });
  });

  group('SupabaseAuthGateway', () {
    test('passes the reset link and the new password to Supabase', () async {
      final auth = _StubAuth();
      final gateway = SupabaseAuthGateway(auth);

      await gateway.sendPasswordReset(
        'dio@example.com',
        redirectTo: authCallbackUrl,
      );
      await gateway.setPassword('newpass12');

      expect(auth.calls, [
        'reset dio@example.com tikum://auth-callback',
        'updateUser newpass12',
      ]);
    });

    test('an expired link on the auth stream is dropped, a valid one '
        'reports passwordRecovery', () async {
      final auth = _StubAuth();
      final gateway = SupabaseAuthGateway(auth);
      var recoveries = 0;
      var ended = 0;
      gateway.passwordRecovery.listen((_) => recoveries++);
      gateway.sessionEnded.listen((_) => ended++);

      // What supabase_flutter adds for tikum://auth-callback#error=…
      auth.events.addError(
        const supabase.AuthException(
          'Email link is invalid or has expired',
          statusCode: 'otp_expired',
          code: 'access_denied',
        ),
      );
      auth.events.add(
        const supabase.AuthState(
          supabase.AuthChangeEvent.passwordRecovery,
          null,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // An unhandled error would fail the test.
      expect(recoveries, 1);
      expect(ended, 0);
    });
  });

  test('the username from a name passes POST /me\'s rule or is empty', () {
    expect(usernameFromName('Alvin Wijaya'), 'alvinwijaya');
    expect(usernameFromName("D'Angelo Putra-2"), 'dangeloputra2');
    expect(usernameFromName('Al'), '');
    expect(usernameFromName('A' * 40), hasLength(30));
    for (final name in ['Alvin Wijaya', "D'Angelo Putra-2", 'A' * 40]) {
      expect(isValidUsername(usernameFromName(name)), isTrue);
    }
  });

  group('on sample data (no gateway)', () {
    setUp(() {
      container = ProviderContainer();
      addTearDown(container.dispose);
    });

    test('keeps the in-memory rules', () async {
      expect(await notifier().signIn('a@b.c', 'short'), wrongPasswordMessage);
      expect(await notifier().signIn('a@b.c', 'longenough'), isNull);
      expect(state().signedIn, isTrue);
      expect(
        (await notifier().signUp('a@b.c', 'secret12', 'secret12')).codeSent,
        isFalse,
      );
      expect(state(), const AuthState(signedIn: true, needsOnboarding: true));
      expect(await notifier().signInWithGoogle(), isNull);
      expect(
        (await notifier().changePassword('short', 'abc12345')).current,
        wrongCurrentPasswordMessage,
      );
      expect(
        (await notifier().changePassword('oldpass123', 'abcdefgh')).next,
        weakPasswordMessage,
      );
      expect(
        (await notifier().changePassword('oldpass123', 'newpass123')).isEmpty,
        isTrue,
      );
      expect(await notifier().sendPasswordReset('a@b.c'), isNull);
    });
  });
}
