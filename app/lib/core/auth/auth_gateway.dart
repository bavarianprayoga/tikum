import 'dart:async';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import '../api/api_client.dart';
import '../api/tikum_api.dart' show TikumApiException, connectionErrorMessage;
import '../config.dart';

/// Why Supabase Auth refused, as the auth screens word it.
enum AuthFailure implements Exception {
  invalidCredentials,
  emailTaken,
  weakPassword,
  emailNotConfirmed,

  /// The sign-up code is wrong, expired or already used.
  invalidCode,

  /// Supabase Auth's email or request limit (backend architecture.md §
  /// Hosting).
  rateLimited,

  /// The new password is the one the account has.
  samePassword,
  network,

  /// Google sign-in isn't set up in this build (no `GOOGLE_WEB_CLIENT_ID`)
  /// or on this platform.
  googleUnavailable,
  unknown,
}

/// Sign-in through Supabase Auth (docs/frontend/architecture.md §
/// Authentication). The sample mode has no gateway.
abstract interface class AuthGateway {
  /// The account of the session: one restored at startup, or the one a
  /// sign-in, a sign-up code or a reset link started. Null without one.
  String? get userId;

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

  /// Creates the account. Returns whether a session started: `false` when
  /// the project confirms the email first, and Supabase emailed a code.
  /// Throws [AuthFailure].
  Future<bool> signUp({required String email, required String password});

  /// Confirms the email with the sign-up code, which starts the session.
  /// Throws [AuthFailure].
  Future<void> verifySignUpCode({required String email, required String code});

  /// Emails a new sign-up code. Throws [AuthFailure].
  Future<void> resendSignUpCode(String email);

  /// "Sign in with Google": Google's account picker, then its ID token to
  /// Supabase Auth (architecture.md § Authentication). Returns `false` when
  /// the person closed the picker. Throws [AuthFailure].
  Future<bool> signInWithGoogle();

  Future<void> signOut();

  /// Changes the signed-in user's password (architecture.md §
  /// Authentication: `auth.updateUser`; the API never sees the password).
  /// [currentPassword] is checked first with a sign-in as the current
  /// user's email, and sent along for the project's "require current
  /// password" setting. Throws [AuthFailure]:
  /// [AuthFailure.invalidCredentials] for a wrong current password,
  /// [AuthFailure.weakPassword].
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  });

  /// The name in `user_metadata`, which a Google sign-up brings, for
  /// onboarding to pre-fill; null without one.
  String? get metadataName;
}

/// [AuthGateway] and the API client's [AuthTokens] on `supabase_flutter`,
/// which stores and refreshes the session.
class SupabaseAuthGateway implements AuthGateway, AuthTokens {
  SupabaseAuthGateway(this._auth);

  final supabase.GoTrueClient _auth;

  @override
  String? get userId => _auth.currentSession?.user.id;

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
  String? get metadataName {
    final value = _auth.currentUser?.userMetadata?['name'];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  @override
  Future<void> signIn(String email, String password) =>
      _mapped(() => _auth.signInWithPassword(email: email, password: password));

  @override
  Future<bool> signUp({required String email, required String password}) async {
    final response = await _mapped(
      () => _auth.signUp(email: email, password: password),
    );
    return response.session != null;
  }

  /// `email`: `signup` is deprecated for verifyOTP (Supabase: verifyOtp).
  @override
  Future<void> verifySignUpCode({
    required String email,
    required String code,
  }) => _mapped(
    () => _auth.verifyOTP(
      type: supabase.OtpType.email,
      email: email,
      token: code,
    ),
  );

  @override
  Future<void> resendSignUpCode(String email) =>
      _mapped(() => _auth.resend(type: supabase.OtpType.signup, email: email));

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
      () => _auth.updateUser(
        supabase.UserAttributes(
          password: newPassword,
          currentPassword: currentPassword,
        ),
      ),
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
    } on supabase.AuthRetryableFetchException {
      // Auth unreachable or a 5xx: gotrue keeps the session, so the app
      // does too, and the request fails as a connection error.
      throw const TikumApiException(0, connectionErrorMessage);
    } on supabase.AuthException {
      return false;
    }
  }

  /// Ends the session here even when the server can't be told: gotrue removes
  /// it before it asks the server. By the time that fails, the session can be
  /// the next account's.
  @override
  Future<void> signOut() async {
    try {
      await _auth.signOut();
    } on supabase.AuthException {
      // Signed out here already.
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
        'otp_expired' => AuthFailure.invalidCode,
        'over_email_send_rate_limit' ||
        'over_request_rate_limit' => AuthFailure.rateLimited,
        'same_password' => AuthFailure.samePassword,
        _ => AuthFailure.unknown,
      };
    }
  }
}
