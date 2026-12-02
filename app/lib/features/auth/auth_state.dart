import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/tikum_api.dart' show connectionErrorMessage;
import 'auth_gateway.dart';

/// Sign-in state: in memory on sample data, or Supabase Auth through an
/// [AuthGateway] when the app runs against the API (`Env.live`).
class AuthState {
  const AuthState({
    this.signedIn = false,
    this.needsOnboarding = false,
    this.initializing = false,
  });

  final bool signedIn;

  /// True right after sign up, until the interests screen is finished.
  final bool needsOnboarding;

  /// True while a saved session is restored at launch (real auth). The
  /// router waits on the splash screen instead of flashing Login.
  final bool initializing;

  AuthState copyWith({
    bool? signedIn,
    bool? needsOnboarding,
    bool? initializing,
  }) => AuthState(
    signedIn: signedIn ?? this.signedIn,
    needsOnboarding: needsOnboarding ?? this.needsOnboarding,
    initializing: initializing ?? this.initializing,
  );

  @override
  bool operator ==(Object other) =>
      other is AuthState &&
      other.signedIn == signedIn &&
      other.needsOnboarding == needsOnboarding &&
      other.initializing == initializing;

  @override
  int get hashCode => Object.hash(signedIn, needsOnboarding, initializing);
}

/// Errors returned by [AuthNotifier.signUp]: per field, and [form] for the
/// rest (shown as a toast). All null = success.
class SignUpErrors {
  const SignUpErrors({
    this.name,
    this.username,
    this.email,
    this.password,
    this.confirm,
    this.form,
  });

  final String? name;
  final String? username;
  final String? email;
  final String? password;
  final String? confirm;
  final String? form;

  bool get isEmpty =>
      name == null &&
      username == null &&
      email == null &&
      password == null &&
      confirm == null &&
      form == null;
}

const String wrongLoginMessage =
    'Wrong email or password. Try again or reset your password.';
const String usernameTakenMessage = 'This username is taken. Try another one.';
const String weakPasswordMessage =
    'Too short: use at least 8 characters, with a letter and a number.';
const String passwordMismatchMessage = "Passwords don't match.";
const String invalidEmailMessage = 'Enter a valid email address.';
const String nameRequiredMessage = 'Enter your name.';
const String usernameRequiredMessage = 'Choose a username.';
const String emailTakenMessage =
    'An account with this email already exists. Log in instead.';
const String confirmEmailMessage =
    'Check your email to confirm your account, then log in.';
const String emailNotConfirmedMessage =
    'Confirm your email first. Check your inbox for the link.';
const String authFailedMessage = 'Something went wrong. Try again.';
const String googleUnavailableMessage =
    "Google sign-in isn't available yet. Use your email and password.";
const String resetUnavailableMessage =
    "Password reset isn't available yet. Ask the Tikum team for help.";

/// A plausible email (name@domain.tld); the auth server has the final say.
bool isValidEmail(String email) =>
    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

/// Sign-in actions. They are async like the real auth calls, so screens
/// already wait, disable their buttons and handle failures.
class AuthNotifier extends Notifier<AuthState> {
  /// [initial] lets tests start signed in. Without a [gateway] sign-in is
  /// simulated in memory (sample mode).
  AuthNotifier([this._initial = const AuthState(), this._gateway]);

  final AuthState _initial;
  final AuthGateway? _gateway;

  @override
  AuthState build() {
    final gateway = _gateway;
    if (gateway != null) {
      // A refresh that failed for good ends the session (architecture.md §
      // From session to profile, step 3).
      final ended = gateway.sessionEnded.listen((_) {
        state = const AuthState();
      });
      ref.onDispose(ended.cancel);
    }
    return _initial;
  }

  /// Returns the error message, or null on success. On sample data any
  /// valid email with a password of 8+ characters signs in.
  Future<String?> signIn(String email, String password) async {
    if (!isValidEmail(email)) return invalidEmailMessage;
    final gateway = _gateway;
    if (gateway == null) {
      if (password.length < 8) return wrongLoginMessage;
    } else {
      try {
        await gateway.signIn(email.trim(), password);
      } on AuthFailure catch (failure) {
        return switch (failure) {
          AuthFailure.invalidCredentials => wrongLoginMessage,
          AuthFailure.emailNotConfirmed => emailNotConfirmedMessage,
          AuthFailure.network => connectionErrorMessage,
          _ => authFailedMessage,
        };
      }
    }
    state = const AuthState(signedIn: true);
    return null;
  }

  /// Returns the errors; on success signs in and asks for onboarding. Against
  /// the API the username is checked when onboarding creates the profile
  /// (`POST /me`, `409 USERNAME_TAKEN`); sample data takes "alvin" as taken.
  Future<SignUpErrors> signUp(
    String name,
    String username,
    String email,
    String password,
    String confirm,
  ) async {
    final handle = username.trim().replaceFirst('@', '').toLowerCase();
    final strong =
        password.length >= 8 &&
        RegExp('[A-Za-z]').hasMatch(password) &&
        RegExp('[0-9]').hasMatch(password);
    final gateway = _gateway;
    final local = SignUpErrors(
      name: name.trim().isEmpty ? nameRequiredMessage : null,
      username: handle.isEmpty
          ? usernameRequiredMessage
          : gateway == null && handle == 'alvin'
          ? usernameTakenMessage
          : null,
      email: isValidEmail(email) ? null : invalidEmailMessage,
      password: strong ? null : weakPasswordMessage,
      confirm: confirm == password ? null : passwordMismatchMessage,
    );
    if (!local.isEmpty) return local;
    if (gateway != null) {
      try {
        final signedIn = await gateway.signUp(
          name: name.trim(),
          username: handle,
          email: email.trim(),
          password: password,
        );
        if (!signedIn) return const SignUpErrors(form: confirmEmailMessage);
      } on AuthFailure catch (failure) {
        return switch (failure) {
          AuthFailure.emailTaken => const SignUpErrors(
            email: emailTakenMessage,
          ),
          AuthFailure.weakPassword => const SignUpErrors(
            password: weakPasswordMessage,
          ),
          AuthFailure.network => const SignUpErrors(
            form: connectionErrorMessage,
          ),
          _ => const SignUpErrors(form: authFailedMessage),
        };
      }
    }
    state = const AuthState(signedIn: true, needsOnboarding: true);
    return const SignUpErrors();
  }

  /// Returns the error message, or null on success. Signs in on sample data;
  /// against the API it needs `google_sign_in` and `GOOGLE_WEB_CLIENT_ID`
  /// (architecture.md § Authentication), not set up yet.
  Future<String?> signInWithGoogle() async {
    if (_gateway != null) return googleUnavailableMessage;
    state = const AuthState(signedIn: true);
    return null;
  }

  /// Sends the reset link to [email]. Returns the error message, or null
  /// when it was sent. Against the API the link needs the
  /// `tikum://auth-callback` deep link (architecture.md § Authentication),
  /// not set up yet.
  Future<String?> sendPasswordReset(String email) async {
    if (!isValidEmail(email)) return invalidEmailMessage;
    if (_gateway != null) return resetUnavailableMessage;
    return null;
  }

  Future<void> signOut() async {
    await _gateway?.signOut();
    state = const AuthState();
  }

  void finishOnboarding() {
    state = state.copyWith(needsOnboarding: false);
  }

  /// The API answered `403 PROFILE_REQUIRED`: the account has no profile yet
  /// (architecture.md § API client).
  void requireOnboarding() {
    if (state.signedIn) state = state.copyWith(needsOnboarding: true);
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);
