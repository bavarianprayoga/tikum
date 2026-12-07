import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
  bool get hasSession => false;

  @override
  Stream<void> get sessionEnded => ended.stream;

  @override
  Future<void> signIn(String email, String password) async {
    calls.add('signIn $email');
    final f = failure;
    if (f != null) throw f;
  }

  @override
  Future<bool> signUp({
    required String name,
    required String username,
    required String email,
    required String password,
  }) async {
    calls.add('signUp $name $username $email');
    final f = failure;
    if (f != null) throw f;
    return sessionOnSignUp;
  }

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

  @override
  String? metadataName = 'Dita';

  @override
  String? metadataUsername = 'dita.w';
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
      expect(await notifier().signIn('a@b.c', 'x'), wrongLoginMessage);
      gateway.failure = AuthFailure.network;
      expect(await notifier().signIn('a@b.c', 'x'), connectionErrorMessage);
      expect(state().signedIn, isFalse);
    });

    test(
      'signs up with the username without @ and asks for onboarding',
      () async {
        final errors = await notifier().signUp(
          'Dio',
          '@Dio_975',
          'dio@example.com',
          'secret12',
          'secret12',
        );
        expect(errors.isEmpty, isTrue);
        expect(gateway.calls, ['signUp Dio dio_975 dio@example.com']);
        expect(state(), const AuthState(signedIn: true, needsOnboarding: true));
      },
    );

    test('checks the password locally before calling Supabase', () async {
      final errors = await notifier().signUp(
        'Dio',
        'dio',
        'd@e.f',
        'short',
        'x',
      );
      expect(errors.password, weakPasswordMessage);
      expect(errors.confirm, passwordMismatchMessage);
      expect(gateway.calls, isEmpty);
    });

    test('puts a taken email on the email field', () async {
      gateway.failure = AuthFailure.emailTaken;
      final errors = await notifier().signUp(
        'Dio',
        'dio',
        'd@e.f',
        'secret12',
        'secret12',
      );
      expect(errors.email, emailTakenMessage);
      expect(state().signedIn, isFalse);
    });

    test('asks to confirm the email when sign-up starts no session', () async {
      gateway.sessionOnSignUp = false;
      final errors = await notifier().signUp(
        'Dio',
        'dio',
        'd@e.f',
        'secret12',
        'secret12',
      );
      expect(errors.form, confirmEmailMessage);
      expect(state().signedIn, isFalse);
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

  group('on sample data (no gateway)', () {
    setUp(() {
      container = ProviderContainer();
      addTearDown(container.dispose);
    });

    test('keeps the in-memory rules', () async {
      expect(await notifier().signIn('a@b.c', 'short'), wrongLoginMessage);
      expect(await notifier().signIn('a@b.c', 'longenough'), isNull);
      expect(state().signedIn, isTrue);
      final errors = await notifier().signUp(
        'Alvin',
        '@alvin',
        'a@b.c',
        'secret12',
        'secret12',
      );
      expect(errors.username, usernameTakenMessage);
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
    });
  });
}
