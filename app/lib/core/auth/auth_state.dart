import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/push.dart' show pushServiceProvider;
import '../api/tikum_api.dart'
    show apiTransportProvider, connectionErrorMessage;
import '../providers.dart' show displayPrefsProvider, passwordPendingKey;
import 'auth_gateway.dart';

/// Where sign-in stands, and which account it is of: in memory on sample
/// data, or Supabase Auth through an [AuthGateway] when the app runs against
/// the API (`Env.live`). What belongs to an account (its device copies, the
/// API client, push) follows [userId].
sealed class AuthState {
  const AuthState(this.userId);

  /// The account's id (`auth.users.id`, also its profile's); null only when
  /// [SignedOut].
  final String? userId;

  /// In the account: not signed out, and not stopped at a new password.
  bool get signedIn => switch (this) {
    SignedOut() || SettingPassword() => false,
    NeedsProfile() || Suspended() || Ready() => true,
  };

  bool get suspended => this is Suspended;

  @override
  bool operator ==(Object other) =>
      other is AuthState &&
      other.runtimeType == runtimeType &&
      other.userId == userId;

  @override
  int get hashCode => Object.hash(runtimeType, userId);

  @override
  String toString() => '$runtimeType($userId)';
}

final class SignedOut extends AuthState {
  const SignedOut() : super(null);
}

/// A password reset link signed in, or the app closed before a sign-up's
/// password was set: only Set new password shows until the new one is saved.
final class SettingPassword extends AuthState {
  const SettingPassword(String super.userId);
}

/// The account has no profile yet (right after sign up, or the API answered
/// PROFILE_REQUIRED / PROFILE_NOT_FOUND): onboarding creates it.
final class NeedsProfile extends AuthState {
  const NeedsProfile(String super.userId);
}

/// The API answered `403 ACCOUNT_SUSPENDED`: only the suspension screen
/// shows until sign-out.
final class Suspended extends AuthState {
  const Suspended(String super.userId, this.until);

  /// When the suspension ends.
  final DateTime until;

  @override
  bool operator ==(Object other) =>
      other is Suspended && other.userId == userId && other.until == until;

  @override
  int get hashCode => Object.hash(userId, until);
}

/// Signed in. The API may still answer that there is no profile or that the
/// account is suspended.
final class Ready extends AuthState {
  const Ready(String super.userId);
}

/// The state a new scope starts in: the last scope's, which ended with
/// another account's reset link or a sign-out (`TikumRoot` in main.dart).
/// Null for the first one.
final startingAuthProvider = Provider<AuthState?>((ref) => null);

/// What [AuthNotifier.signUp] returned: errors on [password] and [confirm],
/// [form] for the rest (shown as a toast), or success. On success the app is
/// signed in, or with [codeSent] Supabase emailed a code to confirm the
/// email first.
class SignUpResult {
  const SignUpResult({
    this.password,
    this.confirm,
    this.form,
    this.codeSent = false,
  });

  final String? password;
  final String? confirm;
  final String? form;
  final bool codeSent;

  bool get failed => password != null || confirm != null || form != null;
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

const String wrongPasswordMessage = 'Wrong password. Try again or reset it.';
const String usernameTakenMessage = 'This username is taken. Try another one.';
const String weakPasswordMessage =
    'Use at least 8 characters, with a letter and a number';
const String passwordMismatchMessage = "Passwords don't match";
const String wrongCurrentPasswordMessage = "That's not your current password";
const String currentPasswordRequiredMessage = 'Enter your current password';
const String samePasswordMessage =
    'This is your current password. Try another one.';
const String invalidEmailMessage = 'Enter a valid email address';
const String nameRequiredMessage = 'Enter your name';
const String usernameRequiredMessage = 'Choose a username';

/// POST /me's username rule (me.md): 3–30 of a–z, 0–9, `.` and `_`,
/// starting with a letter or digit.
const String invalidUsernameMessage =
    'Use 3–30 letters, numbers, dots or underscores, '
    'starting with a letter or number';
final RegExp _usernamePattern = RegExp(r'^[a-z0-9][a-z0-9._]{2,29}$');

/// Whether [username] (lowercase, without @) passes POST /me's rule.
bool isValidUsername(String username) => _usernamePattern.hasMatch(username);

/// The username onboarding offers for [name]: its letters and digits in
/// lowercase, up to 30 ("Alvin Wijaya" → `alvinwijaya`). Empty when fewer
/// than 3 are left.
String usernameFromName(String name) {
  final letters = name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  if (letters.length < 3) return '';
  return letters.length > 30 ? letters.substring(0, 30) : letters;
}

/// POST /me's name limit (me.md: ≤ 50 characters).
const String nameTooLongMessage = 'Use 50 characters or fewer';
const String emailTakenMessage =
    'An account with this email already exists. Log in instead.';
const String emailNotConfirmedMessage =
    'Confirm your email first. Check your inbox for the code.';

/// The email has an account that only signs in with Google
/// (POST /accounts/lookup `google`).
const String googleAccountMessage = 'Log in to this account with Google';
const String codeRequiredMessage = 'Enter the 6-digit code';
const String invalidCodeMessage =
    'That code is wrong or expired. Send a new one.';
const String rateLimitedMessage =
    'Too many tries. Wait a minute and try again.';
const String codeResentMessage = 'New code sent';
const String authFailedMessage = 'Something went wrong. Try again.';
const String googleUnavailableMessage =
    "Google sign-in isn't available yet. Use your email and password.";

/// Where a password reset link opens the app (supabase/config.jsonc
/// `additional_redirect_urls`, the manifest's intent filter).
const String authCallbackUrl = 'tikum://auth-callback';

/// The name onboarding pre-fills on sample data: the sample profile's
/// (assets/sample/me.json).
const String sampleProfileName = 'Alvin Wijaya';

/// The account on sample data: the sample profile's id.
const String sampleUserId = 'u-alvin';

/// A plausible email (name@domain.tld); the auth server has the final say.
bool isValidEmail(String email) =>
    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

/// Sign-in actions. They are async like the real auth calls, so screens
/// already wait, disable their buttons and handle failures.
class AuthNotifier extends Notifier<AuthState> {
  /// Starts from the [gateway]'s session; [initial] lets tests start
  /// elsewhere. Without a [gateway] sign-in is simulated in memory (sample
  /// mode).
  AuthNotifier([this._initial, this._gateway]);

  final AuthState? _initial;
  final AuthGateway? _gateway;

  /// The account that just signed in.
  String get _userId {
    final gateway = _gateway;
    return gateway == null ? sampleUserId : gateway.userId!;
  }

  /// The email [verifySignUpCode] confirmed, lowercase: a retry skips the
  /// used code only for that address, since the session is that account's.
  String? _verifiedEmail;

  /// Whether a sign-up code may have started the session without the password
  /// being set after it ([verifySignUpCode]). Kept on the phone, so that the
  /// next start still asks for it when the app closes in between.
  bool get _passwordPending =>
      ref.read(displayPrefsProvider)?.getBool(passwordPendingKey) ?? false;

  Future<void> _setPasswordPending(bool pending) async {
    try {
      final prefs = ref.read(displayPrefsProvider);
      await (pending
          ? prefs?.setBool(passwordPendingKey, true)
          : prefs?.remove(passwordPendingKey));
    } on Object catch (_) {
      // A broken store doesn't stop the sign-up.
    }
  }

  @override
  AuthState build() {
    final gateway = _gateway;
    if (gateway != null) {
      // Supabase hands a new listener every auth event since launch, and
      // each sign-out starts a new notifier (TikumRoot in main.dart): an
      // event counts only while the session agrees with it.
      // A refresh that failed for good ends the session (architecture.md §
      // From session to profile, step 3).
      final ended = gateway.sessionEnded.listen((_) {
        if (gateway.userId == null) state = const SignedOut();
      });
      ref.onDispose(ended.cancel);
      // A reset link signed in: the router opens Set new password.
      final recovery = gateway.passwordRecovery.listen((_) {
        if (gateway.userId case final id?) state = SettingPassword(id);
      });
      ref.onDispose(recovery.cancel);
    }
    return ref.read(startingAuthProvider) ??
        _initial ??
        switch (gateway?.userId) {
          final id? when _passwordPending => SettingPassword(id),
          final id? => Ready(id),
          null => const SignedOut(),
        };
  }

  /// Returns the error message, or null on success. On sample data any
  /// valid email with a password of 8+ characters signs in.
  Future<String?> signIn(String email, String password) async {
    if (!isValidEmail(email)) return invalidEmailMessage;
    final gateway = _gateway;
    if (gateway == null) {
      if (password.length < 8) return wrongPasswordMessage;
    } else {
      try {
        await gateway.signIn(email.trim(), password);
      } on AuthFailure catch (failure) {
        return switch (failure) {
          AuthFailure.invalidCredentials => wrongPasswordMessage,
          AuthFailure.emailNotConfirmed => emailNotConfirmedMessage,
          AuthFailure.rateLimited => rateLimitedMessage,
          AuthFailure.network => connectionErrorMessage,
          _ => authFailedMessage,
        };
      }
      // This session isn't an interrupted sign-up's.
      await _setPasswordPending(false);
    }
    state = Ready(_userId);
    return null;
  }

  /// Creates the account after the password check here. On success it
  /// signs in and asks for onboarding, or, when the project confirms emails,
  /// returns [SignUpResult.codeSent] for the code step
  /// ([verifySignUpCode]). Signs in on sample data.
  Future<SignUpResult> signUp(
    String email,
    String password,
    String confirm,
  ) async {
    final local = SignUpResult(
      password: isStrongPassword(password) ? null : weakPasswordMessage,
      confirm: confirm == password ? null : passwordMismatchMessage,
    );
    if (local.failed) return local;
    final gateway = _gateway;
    if (gateway != null) {
      try {
        if (!await gateway.signUp(email: email.trim(), password: password)) {
          return const SignUpResult(codeSent: true);
        }
      } on AuthFailure catch (failure) {
        return switch (failure) {
          AuthFailure.emailTaken => const SignUpResult(form: emailTakenMessage),
          AuthFailure.weakPassword => const SignUpResult(
            password: weakPasswordMessage,
          ),
          AuthFailure.rateLimited => const SignUpResult(
            form: rateLimitedMessage,
          ),
          AuthFailure.network => const SignUpResult(
            form: connectionErrorMessage,
          ),
          _ => const SignUpResult(form: authFailedMessage),
        };
      }
      await _setPasswordPending(false);
    }
    state = NeedsProfile(_userId);
    return const SignUpResult();
  }

  /// The code step after [signUp]: confirms [email] with [code], which signs
  /// in, then sets [password] again. Supabase keeps the first password of an
  /// earlier unconfirmed sign-up with the same email, so this makes the
  /// password the one the person who owns the inbox chose. A retry after
  /// that second call failed skips the used code. If the app closes before
  /// it succeeds, the next start opens Set new password
  /// ([_passwordPending]). Returns the error message, or null on success,
  /// which asks for onboarding.
  Future<String?> verifySignUpCode(
    String email,
    String code,
    String password,
  ) async {
    final digits = code.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(digits)) return codeRequiredMessage;
    final gateway = _gateway;
    if (gateway != null) {
      final address = email.trim();
      try {
        // Not on any session: after a failed password step, Back and a
        // sign-up with another email would set its password on the first
        // account.
        if (gateway.userId == null || _verifiedEmail != address.toLowerCase()) {
          await _setPasswordPending(true);
          await gateway.verifySignUpCode(email: address, code: digits);
          _verifiedEmail = address.toLowerCase();
        }
        await gateway.setPassword(password);
      } on AuthFailure catch (failure) {
        if (failure != AuthFailure.samePassword) {
          return switch (failure) {
            AuthFailure.invalidCode => invalidCodeMessage,
            AuthFailure.rateLimited => rateLimitedMessage,
            AuthFailure.network => connectionErrorMessage,
            _ => authFailedMessage,
          };
        }
      }
      await _setPasswordPending(false);
    }
    state = NeedsProfile(_userId);
    return null;
  }

  /// Emails a new sign-up code. Returns the error message, or null when it
  /// was sent. Supabase sends one a minute per address.
  Future<String?> resendSignUpCode(String email) async {
    try {
      await _gateway?.resendSignUpCode(email.trim());
    } on AuthFailure catch (failure) {
      return switch (failure) {
        AuthFailure.rateLimited => rateLimitedMessage,
        AuthFailure.network => connectionErrorMessage,
        _ => authFailedMessage,
      };
    }
    return null;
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
      await _setPasswordPending(false);
    }
    state = Ready(_userId);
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
      return switch (failure) {
        AuthFailure.rateLimited => rateLimitedMessage,
        AuthFailure.network => connectionErrorMessage,
        _ => authFailedMessage,
      };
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
      // After an interrupted sign-up the password they chose then is fine,
      // as in [verifySignUpCode].
      if (failure != AuthFailure.samePassword || !_passwordPending) {
        return switch (failure) {
          AuthFailure.weakPassword => weakPasswordMessage,
          AuthFailure.samePassword => samePasswordMessage,
          AuthFailure.rateLimited => rateLimitedMessage,
          AuthFailure.network => connectionErrorMessage,
          _ => authFailedMessage,
        };
      }
    }
    await _setPasswordPending(false);
    await _notePasswordChanged();
    // Unless the session ended meanwhile.
    if (state case SettingPassword(:final userId?)) state = Ready(userId);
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
        // Log out anyway.
      }
    }
    await _gateway?.signOut();
    // The session ends before the server answers, and the app's state may
    // have started again since (TikumRoot).
    if (ref.mounted) state = const SignedOut();
  }

  /// Checks only what is known locally; whether [current] is right shows
  /// when [changePassword] is refused.
  PasswordChangeErrors validatePasswordChange(String current, String next) =>
      PasswordChangeErrors(
        current: current.isEmpty ? currentPasswordRequiredMessage : null,
        next: isStrongPassword(next) ? null : weakPasswordMessage,
      );

  /// Changes the password: in Supabase Auth after checking [current], then
  /// `POST /me/password-changed` for the System tab notice (architecture.md
  /// § Authentication; the API never sees the password). On sample data any
  /// current password of 8+ characters is accepted and nothing is stored.
  /// Returns the errors; all null on success.
  Future<PasswordChangeErrors> changePassword(
    String current,
    String next,
  ) async {
    final errors = validatePasswordChange(current, next);
    if (!errors.isEmpty) return errors;
    final gateway = _gateway;
    if (gateway == null) {
      return PasswordChangeErrors(
        current: current.length < 8 ? wrongCurrentPasswordMessage : null,
      );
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
        AuthFailure.samePassword => const PasswordChangeErrors(
          next: samePasswordMessage,
        ),
        AuthFailure.rateLimited => const PasswordChangeErrors(
          form: rateLimitedMessage,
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
  /// Auth, for the System tab notice and to stop push on the account's other
  /// devices: only this one's token stays (me.md). The transport, not
  /// apiProvider: that one watches this provider, which Riverpod refuses as
  /// circular. The password has changed already, so a failure is ignored.
  Future<void> _notePasswordChanged() async {
    final token = await ref.read(pushServiceProvider)?.tokenToKeep();
    try {
      await ref
          .read(apiTransportProvider)
          ?.request(
            'POST',
            '/me/password-changed',
            body: {'device_token': token},
          );
    } on Object catch (_) {
      // Neither; the change stands.
    }
  }

  void finishOnboarding() {
    if (state case NeedsProfile(:final userId?)) state = Ready(userId);
  }

  /// The name onboarding pre-fills: Google's for a Google sign-up, none
  /// after an email sign-up, the sample profile's on sample data.
  String get onboardingName {
    final gateway = _gateway;
    if (gateway == null) return sampleProfileName;
    return gateway.metadataName ?? '';
  }

  /// The API answered `403 PROFILE_REQUIRED` or `404 PROFILE_NOT_FOUND`:
  /// the account has no profile yet (architecture.md § API client).
  void requireOnboarding() {
    if (state case Ready(:final userId?)) state = NeedsProfile(userId);
  }

  /// The API answered `403 ACCOUNT_SUSPENDED` (architecture.md § API
  /// client): only the suspension screen shows until [signOut].
  void suspend(DateTime until) {
    if (state case AuthState(signedIn: true, :final userId?)) {
      state = Suspended(userId, until);
    }
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);
