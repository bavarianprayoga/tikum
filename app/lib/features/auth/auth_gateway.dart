import 'dart:async';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import '../../core/api/api_client.dart';
import '../../core/config.dart';

/// Why Supabase Auth refused, as the auth screens word it.
enum AuthFailure implements Exception {
  invalidCredentials,
  emailTaken,
  weakPassword,
  emailNotConfirmed,
  network,

  /// Google sign-in isn't set up in this build (no `GOOGLE_WEB_CLIENT_ID`)
  /// or on this platform.
  googleUnavailable,
  unknown,
}

/// Sign-in through Supabase Auth (docs/frontend/architecture.md §
/// Authentication). The sample mode has no gateway.
abstract interface class AuthGateway {
  /// Whether a stored session was restored at startup.
  bool get hasSession;

  /// Fires when the session ends without [signOut] here: the refresh token
  /// expired or was revoked.
  Stream<void> get sessionEnded;

  /// Fires when a password reset link signed in (Supabase's
  /// `passwordRecovery` event), so the user sets a new password.
  Stream<void> get passwordRecovery;

  /// Emails a password reset link that opens [redirectTo]. Throws
  /// [AuthFailure].
  Future<void> sendPasswordReset(String email, {required String redirectTo});

  /// Sets the password of the user a reset link signed in. Throws
  /// [AuthFailure].
  Future<void> setPassword(String password);

  /// Throws [AuthFailure].
  Future<void> signIn(String email, String password);

  /// Creates the account with the name and username in `user_metadata`, for
  /// onboarding to pre-fill. Returns whether a session started: `false` when
  /// the project asks to confirm the email first. Throws [AuthFailure].
  Future<bool> signUp({
    required String name,
    required String username,
    required String email,
    required String password,
  });

  /// "Continue with Google": Google's account picker, then its ID token to
  /// Supabase Auth (architecture.md § Authentication). Returns `false` when
  /// the person closed the picker. Throws [AuthFailure].
  Future<bool> signInWithGoogle();

  Future<void> signOut();

  /// Changes the signed-in user's password (architecture.md §
  /// Authentication: `auth.updateUser`; the API never sees the password).
  /// [currentPassword] is checked first with a sign-in as the current
  /// user's email. Throws [AuthFailure]: [AuthFailure.invalidCredentials]
  /// for a wrong current password, [AuthFailure.weakPassword].
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  });

  /// The name sign-up stored in `user_metadata`, for `POST /me`; null when
  /// there is none (signed out, or not set at sign-up).
  String? get metadataName;

  /// The username sign-up stored in `user_metadata`, for `POST /me`.
  String? get metadataUsername;
}

/// [AuthGateway] and the API client's [AuthTokens] on `supabase_flutter`,
/// which stores and refreshes the session.
class SupabaseAuthGateway implements AuthGateway, AuthTokens {
  SupabaseAuthGateway(this._auth);

  final supabase.GoTrueClient _auth;

  @override
  bool get hasSession => _auth.currentSession != null;

  @override
  Stream<void> get sessionEnded => _on(supabase.AuthChangeEvent.signedOut);

  @override
  Stream<void> get passwordRecovery =>
      _on(supabase.AuthChangeEvent.passwordRecovery);

  /// The stream also carries errors: a refresh that failed, or a reset link
  /// that expired (supabase_flutter reports it there). They're dropped, so
  /// none goes unhandled; the router shows an expired link from its URI.
  Stream<void> _on(supabase.AuthChangeEvent event) => _auth.onAuthStateChange
      .where((state) => state.event == event)
      .map((_) {})
      .handleError((Object _) {});

  @override
  String? get accessToken => _auth.currentSession?.accessToken;

  @override
  String? get metadataName => _metadata('name');

  @override
  String? get metadataUsername => _metadata('username');

  String? _metadata(String key) {
    final value = _auth.currentUser?.userMetadata?[key];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  @override
  Future<void> signIn(String email, String password) =>
      _mapped(() => _auth.signInWithPassword(email: email, password: password));

  @override
  Future<bool> signUp({
    required String name,
    required String username,
    required String email,
    required String password,
  }) async {
    final response = await _mapped(
      () => _auth.signUp(
        email: email,
        password: password,
        data: {'name': name, 'username': username},
      ),
    );
    return response.session != null;
  }

  /// [GoogleSignIn.initialize] may run only once per app.
  Future<void>? _googleReady;

  @override
  Future<bool> signInWithGoogle() async {
    final google = GoogleSignIn.instance;
    if (Env.googleWebClientId.isEmpty) throw AuthFailure.googleUnavailable;
    final String? idToken;
    try {
      await (_googleReady ??= google.initialize(
        serverClientId: Env.googleWebClientId,
      ));
      if (!google.supportsAuthenticate()) throw AuthFailure.googleUnavailable;
      idToken = (await google.authenticate()).authentication.idToken;
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) return false;
      throw AuthFailure.unknown;
    }
    if (idToken == null) throw AuthFailure.unknown;
    await _mapped(
      () => _auth.signInWithIdToken(
        provider: supabase.OAuthProvider.google,
        idToken: idToken!,
      ),
    );
    return true;
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final email = _auth.currentUser?.email;
    if (email == null) throw AuthFailure.unknown;
    await _mapped(
      () => _auth.signInWithPassword(email: email, password: currentPassword),
    );
    await _mapped(
      () => _auth.updateUser(supabase.UserAttributes(password: newPassword)),
    );
  }

  @override
  Future<void> sendPasswordReset(String email, {required String redirectTo}) =>
      _mapped(() => _auth.resetPasswordForEmail(email, redirectTo: redirectTo));

  @override
  Future<void> setPassword(String password) => _mapped(
    () => _auth.updateUser(supabase.UserAttributes(password: password)),
  );

  @override
  Future<bool> refresh() async {
    try {
      return (await _auth.refreshSession()).session != null;
    } on supabase.AuthException {
      return false;
    }
  }

  /// Ends the session here even when the server can't be told.
  @override
  Future<void> signOut() async {
    try {
      await _auth.signOut();
    } on supabase.AuthException {
      await _auth.signOut(scope: supabase.SignOutScope.local);
    }
  }

  Future<T> _mapped<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on supabase.AuthRetryableFetchException {
      throw AuthFailure.network;
    } on supabase.AuthException catch (error) {
      throw switch (error.code) {
        'invalid_credentials' => AuthFailure.invalidCredentials,
        'email_exists' || 'user_already_exists' => AuthFailure.emailTaken,
        'weak_password' => AuthFailure.weakPassword,
        'email_not_confirmed' => AuthFailure.emailNotConfirmed,
        _ => AuthFailure.unknown,
      };
    }
  }
}
