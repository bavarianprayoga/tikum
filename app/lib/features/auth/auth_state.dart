import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Sign-in state (milestone 2: no real auth, everything stays in memory).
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

/// Field errors returned by [AuthNotifier.signUp]; all null = success.
class SignUpErrors {
  const SignUpErrors({
    this.name,
    this.username,
    this.email,
    this.password,
    this.confirm,
  });

  final String? name;
  final String? username;
  final String? email;
  final String? password;
  final String? confirm;

  bool get isEmpty =>
      name == null &&
      username == null &&
      email == null &&
      password == null &&
      confirm == null;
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

/// A plausible email (name@domain.tld); the auth server has the final say.
bool isValidEmail(String email) =>
    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

/// Sign-in actions. They are async like the real auth calls, so screens
/// already wait, disable their buttons and handle failures.
class AuthNotifier extends Notifier<AuthState> {
  /// [initial] lets tests start signed in.
  AuthNotifier([this._initial = const AuthState()]);

  final AuthState _initial;

  @override
  AuthState build() => _initial;

  /// Any valid email with a password of 8+ characters signs in. Returns the
  /// error message, or null on success.
  Future<String?> signIn(String email, String password) async {
    if (!isValidEmail(email)) return invalidEmailMessage;
    if (password.length < 8) return wrongLoginMessage;
    state = const AuthState(signedIn: true);
    return null;
  }

  /// Returns the field errors; on success signs in and asks for onboarding.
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
    final errors = SignUpErrors(
      name: name.trim().isEmpty ? nameRequiredMessage : null,
      username: handle.isEmpty
          ? usernameRequiredMessage
          : handle == 'alvin'
          ? usernameTakenMessage
          : null,
      email: isValidEmail(email) ? null : invalidEmailMessage,
      password: strong ? null : weakPasswordMessage,
      confirm: confirm == password ? null : passwordMismatchMessage,
    );
    if (errors.isEmpty) {
      state = const AuthState(signedIn: true, needsOnboarding: true);
    }
    return errors;
  }

  Future<void> signInWithGoogle() async {
    state = const AuthState(signedIn: true);
  }

  /// Sends the reset link to [email]. Returns the error message, or null
  /// when it was sent.
  Future<String?> sendPasswordReset(String email) async =>
      isValidEmail(email) ? null : invalidEmailMessage;

  void signOut() {
    state = const AuthState();
  }

  void finishOnboarding() {
    state = state.copyWith(needsOnboarding: false);
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);
