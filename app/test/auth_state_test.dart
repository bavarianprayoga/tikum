import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
import 'package:tikum/core/api/tikum_api.dart'
    show
        ApiTransport,
        TikumApiException,
        apiTransportProvider,
        connectionErrorMessage;
import 'package:tikum/core/api/push.dart';
import 'package:tikum/core/auth/auth_gateway.dart';
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/providers.dart' show displayPrefsProvider;

import 'real_http.dart';
import 'test_app.dart' show devicePrefs;

/// Supabase Auth stand-in: fails with [failure] when set.
class FakeGateway implements AuthGateway {
  AuthFailure? failure;
  bool sessionOnSignUp = true;
  final ended = StreamController<void>.broadcast();
  final calls = <String>[];

  @override
  String? userId;

  @override
  Stream<void> get sessionEnded => ended.stream;

  @override
  Future<void> signIn(String email, String password) async {
    calls.add('signIn $email');
    final f = failure;
    if (f != null) throw f;
    userId ??= sampleUserId;
  }

  @override
  Future<bool> signUp({required String email, required String password}) async {
    calls.add('signUp $email');
    final f = failure;
    if (f != null) throw f;
    if (sessionOnSignUp) userId = sampleUserId;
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
    userId = sampleUserId;
  }

  @override
  Future<void> resendSignUpCode(String email) async {
    calls.add('resend $email');
    final f = failure;
    if (f != null) throw f;
  }

  /// What [setPassword] throws, apart from [failure].
  AuthFailure? setPasswordFailure;

  /// [setPassword] waits for this to complete.
  Completer<void>? holdSetPassword;

  /// What [signInWithGoogle] returns: `false` = the picker was closed.
  bool googlePicked = true;

  @override
  Future<bool> signInWithGoogle() async {
    calls.add('google');
    final f = failure;
    if (f != null) throw f;
    if (googlePicked) userId = sampleUserId;
    return googlePicked;
  }

  /// Signing out ends the session at once, then waits for this to complete.
  Completer<void>? holdSignOut;

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    userId = null;
    ended.add(null);
    await holdSignOut?.future;
  }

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
    await holdSetPassword?.future;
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
    current = attributes.currentPassword;
    return supabase.UserResponse.fromJson({});
  }

  /// The current password the last [updateUser] sent along.
  String? current;

  @override
  supabase.User? get currentUser => const supabase.User(
    id: sampleUserId,
    appMetadata: {},
    userMetadata: {},
    aud: 'authenticated',
    email: 'dio@example.com',
    createdAt: '2025-11-01T00:00:00Z',
  );

  @override
  Future<supabase.AuthResponse> signInWithPassword({
    String? email,
    String? phone,
    required String password,
    String? captchaToken,
  }) async {
    calls.add('signIn $email $password');
    return supabase.AuthResponse();
  }
}

/// A phone with the push token `this-phone`.
class _Push extends Fake implements PushService {
  @override
  Future<String?> tokenToKeep() async => 'this-phone';
}

/// The API stand-in: records each request, throws [failure] when set.
class FakeTransport implements ApiTransport {
  Object? failure;
  final requests = <String>[];

  /// The body of the last request.
  Object? body;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    requests.add('$method $path');
    this.body = body;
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
            () => AuthNotifier(const SignedOut(), gateway),
          ),
        ],
      );
      addTearDown(container.dispose);
      state(); // builds the notifier and subscribes to sessionEnded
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
      expect(state(), const NeedsProfile(sampleUserId));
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
      expect(state(), const NeedsProfile(sampleUserId));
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

    // The next start went on to onboarding, and the password typed at sign-up
    // was never saved.
    group('when the app closes before the password of a sign-up is set', () {
      /// The app starting on what the phone kept: its settings, and the
      /// session in [gateway].
      Future<void> start() async {
        final prefs = await devicePrefs();
        container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(() => AuthNotifier(null, gateway)),
            displayPrefsProvider.overrideWithValue(prefs),
          ],
        );
        addTearDown(container.dispose);
        state();
      }

      setUp(() async {
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        gateway.sessionOnSignUp = false;
        await start();
        await notifier().signUp('d@e.f', 'secret12', 'secret12');
      });

      test('after a lost connection, the next start asks for one', () async {
        gateway.setPasswordFailure = AuthFailure.network;
        expect(
          await notifier().verifySignUpCode('d@e.f', '123456', 'secret12'),
          connectionErrorMessage,
        );

        await start();
        expect(state(), const SettingPassword(sampleUserId));
        // Until it's saved, however often the app starts.
        expect(
          await notifier().setNewPassword('newpass12'),
          connectionErrorMessage,
        );
        await start();
        expect(state(), const SettingPassword(sampleUserId));

        gateway.setPasswordFailure = null;
        expect(await notifier().setNewPassword('newpass12'), isNull);
        expect(state(), const Ready(sampleUserId));
        await start();
        expect(state(), const Ready(sampleUserId));
      });

      test('while Supabase still saves it, the next start asks for one, and '
          'the one it saved is fine', () async {
        gateway.holdSetPassword = Completer();
        unawaited(notifier().verifySignUpCode('d@e.f', '123456', 'secret12'));
        await pumpEventQueue();
        expect(gateway.calls.last, 'setPassword');

        await start();
        expect(state(), const SettingPassword(sampleUserId));
        gateway
          ..holdSetPassword = null
          ..setPasswordFailure = AuthFailure.samePassword;
        expect(await notifier().setNewPassword('secret12'), isNull);
        expect(state(), const Ready(sampleUserId));
      });

      test('a finished sign-up, or signing in to an account, asks for '
          'nothing', () async {
        await notifier().verifySignUpCode('d@e.f', '123456', 'secret12');
        await start();
        expect(state(), const Ready(sampleUserId));

        for (final signIn in [
          () => notifier().signIn('g@h.i', 'secret12'),
          () => notifier().signInWithGoogle(),
        ]) {
          gateway
            ..userId = null
            ..setPasswordFailure = AuthFailure.network;
          await start();
          await notifier().verifySignUpCode('d@e.f', '123456', 'secret12');
          expect(await signIn(), isNull);
          await start();
          expect(state(), const Ready(sampleUserId));
        }
      });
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

    // TikumRoot starts a new scope as soon as the session ends.
    test('a slow sign-out outlives its scope', () async {
      await notifier().signIn('dio@example.com', 'secret12');
      final hold = gateway.holdSignOut = Completer<void>();
      final signOut = notifier().signOut();
      await Future<void>.delayed(Duration.zero);
      expect(state().signedIn, isFalse);
      container.dispose();
      hold.complete();
      await signOut; // throws when it still writes the state
    });

    test('PROFILE_REQUIRED sends a signed-in user to onboarding', () async {
      await notifier().signIn('dio@example.com', 'secret12');
      notifier().requireOnboarding();
      expect(state(), const NeedsProfile(sampleUserId));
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

    // Without the token, the account's other phones would keep its push.
    for (final (push, token) in [(_Push(), 'this-phone'), (null, null)]) {
      test('a changed password leaves push on $token only', () async {
        final transport = FakeTransport();
        container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(
              () => AuthNotifier(const Ready(sampleUserId), gateway),
            ),
            apiTransportProvider.overrideWithValue(transport),
            pushServiceProvider.overrideWithValue(push),
          ],
        );
        addTearDown(container.dispose);

        await notifier().changePassword('oldpass12', 'newpass12');
        expect(transport.body, {'device_token': token});
      });
    }

    test('a changed password posts the System tab notice', () async {
      final transport = FakeTransport();
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const Ready(sampleUserId), gateway),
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
            () => AuthNotifier(const SignedOut(), gateway),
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

    // Both said "Something went wrong", which sends people into a loop.
    test('the rate limit and the password they have say so', () async {
      gateway.failure = AuthFailure.rateLimited;
      expect(
        await notifier().sendPasswordReset('dio@example.com'),
        rateLimitedMessage,
      );
      gateway.failure = AuthFailure.samePassword;
      expect(await notifier().setNewPassword('newpass12'), samePasswordMessage);
      expect(
        (await notifier().changePassword('newpass12', 'newpass12')).next,
        samePasswordMessage,
      );
    });

    // Supabase hands a new listener every auth event since launch, and
    // each sign-out starts a new notifier.
    test("a reset link from before a sign-out doesn't ask again", () async {
      gateway.recovery.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(state(), const SignedOut());
    });

    test(
      "a sign-out from before a reset link doesn't end its session",
      () async {
        gateway.userId = sampleUserId;
        gateway.recovery.add(null);
        gateway.ended.add(null);
        await Future<void>.delayed(Duration.zero);
        expect(state(), const SettingPassword(sampleUserId));
      },
    );

    test('the new password follows the sign-up rule', () async {
      gateway.userId = sampleUserId;
      gateway.recovery.add(null);
      await Future<void>.delayed(Duration.zero);

      expect(await notifier().setNewPassword('abcdefgh'), weakPasswordMessage);
      expect(gateway.calls, isEmpty);
      expect(state(), isA<SettingPassword>());

      expect(await notifier().setNewPassword('newpass12'), isNull);
      expect(gateway.calls, ['setPassword']);
      expect(state(), const Ready(sampleUserId));
    });

    test('a saved new password posts the System tab notice once', () async {
      final transport = FakeTransport();
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const SignedOut(), gateway),
          ),
          apiTransportProvider.overrideWithValue(transport),
        ],
      );
      addTearDown(container.dispose);
      state();
      gateway.userId = sampleUserId;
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
      expect(state(), const Ready(sampleUserId));
    });

    test('a failed notice still saves the new password', () async {
      final transport = FakeTransport()
        ..failure = const TikumApiException(404, 'Not found');
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(
            () => AuthNotifier(const SettingPassword(sampleUserId), gateway),
          ),
          apiTransportProvider.overrideWithValue(transport),
        ],
      );
      addTearDown(container.dispose);

      expect(await notifier().setNewPassword('newpass12'), isNull);
      expect(transport.requests, ['POST /me/password-changed']);
      expect(state(), const Ready(sampleUserId));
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

    // "Require current password" refuses a change without it.
    test('sends the current password with the new one', () async {
      final auth = _StubAuth();
      await SupabaseAuthGateway(
        auth,
      ).changePassword(currentPassword: 'oldpass12', newPassword: 'newpass12');

      expect(auth.calls, [
        'signIn dio@example.com oldpass12',
        'updateUser newpass12',
      ]);
      expect(auth.current, 'oldpass12');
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

    // Two people share a phone: the first one's sign-out reaches Auth late,
    // and fails, once the next one is signed in.
    test(
      'a sign-out that fails late leaves the next account signed in',
      () async {
        useRealHttp();
        final loggingOut = Completer<void>();
        final failLogout = Completer<void>();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          final body = await utf8.decodeStream(request);
          final response = request.response
            ..headers.contentType = ContentType.json;
          if (request.uri.path == '/logout') {
            if (!loggingOut.isCompleted) loggingOut.complete();
            await failLogout.future;
            response
              ..statusCode = 503
              ..write('{}');
          } else {
            final id = (jsonDecode(body) as Map)['email'] as String;
            response.write(
              jsonEncode({
                'access_token': 'token-$id',
                'token_type': 'bearer',
                'expires_in': 3600,
                'refresh_token': 'refresh-$id',
                'user': {
                  'id': id,
                  'aud': 'authenticated',
                  'created_at': '2025-11-01T00:00:00Z',
                  'app_metadata': <String, Object?>{},
                  'user_metadata': <String, Object?>{},
                },
              }),
            );
          }
          await response.close();
        });
        final auth = supabase.GoTrueClient(
          url: 'http://127.0.0.1:${server.port}',
          autoRefreshToken: false,
        );
        final gateway = SupabaseAuthGateway(auth);

        await gateway.signIn('first', 'password123');
        final signOut = gateway.signOut();
        await loggingOut.future;
        expect(gateway.userId, isNull); // signed out here already
        await gateway.signIn('next', 'password123');
        failLogout.complete();
        await signOut;

        expect(gateway.userId, 'next');
      },
    );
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
}
