import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/push.dart' show pushServiceProvider;
import '../../core/api/tikum_api.dart'
    show apiTransportProvider, connectionErrorMessage;
import 'auth_gateway.dart';

/// Sign-in state: in memory on sample data, or Supabase Auth through an
/// [AuthGateway] when the app runs against the API (`Env.live`).
class AuthState {
  const AuthState({
    this.signedIn = false,
    this.needsOnboarding = false,
    this.initializing = false,
    this.settingPassword = false,
  });

  final bool signedIn;

  /// True when the account has no profile yet (right after sign up, or the
  /// API answered PROFILE_REQUIRED / PROFILE_NOT_FOUND), until onboarding
  /// creates it.
  final bool needsOnboarding;

  /// True while a saved session is restored at launch (real auth). The
  /// router waits on the splash screen instead of flashing Login.
  final bool initializing;

  /// True after a password reset link signed in, until Set new password
  /// saves the new one.
  final bool settingPassword;

  AuthState copyWith({
    bool? signedIn,
    bool? needsOnboarding,
    bool? initializing,
  }) => AuthState(
    signedIn: signedIn ?? this.signedIn,
    needsOnboarding: needsOnboarding ?? this.needsOnboarding,
    initializing: initializing ?? this.initializing,
    settingPassword: settingPassword,
  );

  @override
  bool operator ==(Object other) =>
      other is AuthState &&
      other.signedIn == signedIn &&
      other.needsOnboarding == needsOnboarding &&
      other.initializing == initializing &&
      other.settingPassword == settingPassword;

  @override
  int get hashCode =>
      Object.hash(signedIn, needsOnboarding, initializing, settingPassword);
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

/// Errors returned by [AuthNotifier.changePassword]: [current] and [next]
/// for those fields, [form] for the rest (shown as a toast). All null =
/// success.
class PasswordChangeErrors {
  const PasswordChangeErrors({this.current, this.next, this.form});

  final String? current;
  final String? next;
  final String? form;

  bool get isEmpty => current == null && next == null && form == null;
}

/// At least 8 characters with a letter and a number (the sign-up rule).
bool isStrongPassword(String password) =>
    password.length >= 8 &&
    RegExp('[A-Za-z]').hasMatch(password) &&
    RegExp('[0-9]').hasMatch(password);

const String wrongLoginMessage =
    'Wrong email or password. Try again or reset your password.';
const String usernameTakenMessage = 'This username is taken. Try another one.';
const String weakPasswordMessage =
    'Too short: use at least 8 characters, with a letter and a number.';
const String passwordMismatchMessage = "Passwords don't match.";
const String wrongCurrentPasswordMessage = "That's not your current password";
const String invalidEmailMessage = 'Enter a valid email address.';
const String nameRequiredMessage = 'Enter your name.';
const String usernameRequiredMessage = 'Choose a username.';

/// POST /me's username rule (me.md): 3–30 of a–z, 0–9, `.` and `_`,
/// starting with a letter or digit.
const String invalidUsernameMessage =
    'Use 3–30 letters, numbers, . or _, starting with a letter or number.';
final RegExp _usernamePattern = RegExp(r'^[a-z0-9][a-z0-9._]{2,29}$');

/// Whether [username] (lowercase, without @) passes POST /me's rule.
bool isValidUsername(String username) => _usernamePattern.hasMatch(username);

/// POST /me's name limit (me.md: ≤ 50 characters).
const String nameTooLongMessage = 'Use 50 characters or fewer.';
const String emailTakenMessage =
    'An account with this email already exists. Log in instead.';
const String confirmEmailMessage =
    'Check your email to confirm your account, then log in.';
const String emailNotConfirmedMessage =
    'Confirm your email first. Check your inbox for the link.';
const String authFailedMessage = 'Something went wrong. Try again.';
const String googleUnavailableMessage =
    "Google sign-in isn't available yet. Use your email and password.";

/// Where a password reset link opens the app (supabase/config.jsonc
/// `additional_redirect_urls`, the manifest's intent filter).
const String authCallbackUrl = 'tikum://auth-callback';

/// The sample profile (assets/sample/me.json) that onboarding creates with
/// `POST /me` on sample data.
const String sampleProfileName = 'Alvin Wijaya';
const String sampleProfileUsername = 'alvin';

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
      // A reset link signed in: the router opens Set new password.
      final recovery = gateway.passwordRecovery.listen((_) {
        state = const AuthState(settingPassword: true);
      });
      ref.onDispose(recovery.cancel);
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
    final strong = isStrongPassword(password);
    final gateway = _gateway;
    final local = SignUpErrors(
      name: name.trim().isEmpty
          ? nameRequiredMessage
          : name.trim().length > 50
          ? nameTooLongMessage
          : null,
      username: handle.isEmpty
          ? usernameRequiredMessage
          : !isValidUsername(handle)
          ? invalidUsernameMessage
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

  /// Returns the error message, or null on success or when the person closed
  /// Google's account picker. Signs in on sample data. A new account gets
  /// onboarding like after email sign-in (`GET /me` → `404`).
  Future<String?> signInWithGoogle() async {
    final gateway = _gateway;
    if (gateway != null) {
      try {
        if (!await gateway.signInWithGoogle()) return null;
      } on AuthFailure catch (failure) {
        return switch (failure) {
          AuthFailure.googleUnavailable => googleUnavailableMessage,
          AuthFailure.network => connectionErrorMessage,
          _ => authFailedMessage,
        };
      }
    }
    state = const AuthState(signedIn: true);
    return null;
  }

  /// Emails a reset link to [email] that opens [authCallbackUrl]
  /// (architecture.md § Authentication). Returns the error message, or null
  /// when it was sent. On sample data nothing is sent.
  Future<String?> sendPasswordReset(String email) async {
    if (!isValidEmail(email)) return invalidEmailMessage;
    try {
      await _gateway?.sendPasswordReset(
        email.trim(),
        redirectTo: authCallbackUrl,
      );
    } on AuthFailure catch (failure) {
      return failure == AuthFailure.network
          ? connectionErrorMessage
          : authFailedMessage;
    }
    return null;
  }

  /// Saves the new password after a reset link signed in, with the sign-up
  /// rule, then posts the System tab notice like [changePassword]. Returns
  /// the error message, or null on success, which signs in.
  Future<String?> setNewPassword(String password) async {
    if (!isStrongPassword(password)) return weakPasswordMessage;
    try {
      await _gateway?.setPassword(password);
    } on AuthFailure catch (failure) {
      return switch (failure) {
        AuthFailure.weakPassword => weakPasswordMessage,
        AuthFailure.network => connectionErrorMessage,
        _ => authFailedMessage,
      };
    }
    await _notePasswordChanged();
    state = const AuthState(signedIn: true);
    return null;
  }

  /// Unregisters the push token first (me.md § DELETE /me/device-token); a
  /// failure there doesn't stop the sign-out.
  Future<void> signOut() async {
    final push = ref.read(pushServiceProvider);
    if (push != null) {
      try {
        await push.stop();
      } on Object catch (_) {
        // Sign out anyway.
      }
    }
    await _gateway?.signOut();
    state = const AuthState();
  }

  /// Changes the password: in Supabase Auth after checking [current], then
  /// `POST /me/password-changed` for the System tab notice (architecture.md
  /// § Authentication; the API never sees the password). On sample data any
  /// current password of 8+ characters is accepted and nothing is stored.
  /// Returns the errors; all null on success.
  Future<PasswordChangeErrors> changePassword(
    String current,
    String next,
  ) async {
    final gateway = _gateway;
    if (gateway == null) {
      if (current.length < 8) {
        return const PasswordChangeErrors(current: wrongCurrentPasswordMessage);
      }
      if (!isStrongPassword(next)) {
        return const PasswordChangeErrors(next: weakPasswordMessage);
      }
      return const PasswordChangeErrors();
    }
    if (current.isEmpty) {
      return const PasswordChangeErrors(current: wrongCurrentPasswordMessage);
    }
    if (!isStrongPassword(next)) {
      return const PasswordChangeErrors(next: weakPasswordMessage);
    }
    try {
      await gateway.changePassword(currentPassword: current, newPassword: next);
    } on AuthFailure catch (failure) {
      return switch (failure) {
        AuthFailure.invalidCredentials => const PasswordChangeErrors(
          current: wrongCurrentPasswordMessage,
        ),
        AuthFailure.weakPassword => const PasswordChangeErrors(
          next: weakPasswordMessage,
        ),
        AuthFailure.network => const PasswordChangeErrors(
          form: connectionErrorMessage,
        ),
        _ => const PasswordChangeErrors(form: authFailedMessage),
      };
    }
    await _notePasswordChanged();
    return const PasswordChangeErrors();
  }

  /// `POST /me/password-changed` after any password change in Supabase
  /// Auth, for the System tab notice (me.md). The transport, not
  /// apiProvider: that one watches this provider, which Riverpod refuses as
  /// circular. The password has changed already, so a failure is ignored.
  Future<void> _notePasswordChanged() async {
    try {
      await ref
          .read(apiTransportProvider)
          ?.request('POST', '/me/password-changed');
    } on Object catch (_) {
      // No notice; the change stands.
    }
  }

  void finishOnboarding() {
    state = state.copyWith(needsOnboarding: false);
  }

  /// The name and username for `POST /me` at the end of onboarding: what
  /// sign-up stored in `user_metadata` against the API, the sample
  /// profile's on sample data.
  ({String name, String username}) get onboardingProfile {
    final gateway = _gateway;
    if (gateway == null) {
      return (name: sampleProfileName, username: sampleProfileUsername);
    }
    return (
      name: gateway.metadataName ?? '',
      username: gateway.metadataUsername ?? '',
    );
  }

  /// The API answered `403 PROFILE_REQUIRED` or `404 PROFILE_NOT_FOUND`:
  /// the account has no profile yet (architecture.md § API client).
  void requireOnboarding() {
    if (state.signedIn) state = state.copyWith(needsOnboarding: true);
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);
