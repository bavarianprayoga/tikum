import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Sign-in state (milestone 2: no real auth, everything stays in memory).
class AuthState {
  const AuthState({this.signedIn = false, this.needsOnboarding = false});

  final bool signedIn;

  /// True right after sign up, until the interests screen is finished.
  final bool needsOnboarding;

  AuthState copyWith({bool? signedIn, bool? needsOnboarding}) => AuthState(
    signedIn: signedIn ?? this.signedIn,
    needsOnboarding: needsOnboarding ?? this.needsOnboarding,
  );

  @override
  bool operator ==(Object other) =>
      other is AuthState &&
      other.signedIn == signedIn &&
      other.needsOnboarding == needsOnboarding;

  @override
  int get hashCode => Object.hash(signedIn, needsOnboarding);
}

/// Field errors returned by [AuthNotifier.signUp]; all null = success.
class SignUpErrors {
  const SignUpErrors({this.username, this.password, this.confirm});

  final String? username;
  final String? password;
  final String? confirm;

  bool get isEmpty => username == null && password == null && confirm == null;
}

const String wrongLoginMessage =
    'Wrong email or password. Try again or reset your password.';
const String usernameTakenMessage = 'This username is taken. Try another one.';
const String weakPasswordMessage =
    'Too short: use at least 8 characters, with a letter and a number.';
const String passwordMismatchMessage = "Passwords don't match.";

class AuthNotifier extends Notifier<AuthState> {
  /// [initial] lets tests start signed in.
  AuthNotifier([this._initial = const AuthState()]);

  final AuthState _initial;

  @override
  AuthState build() => _initial;

  /// Any email with a password of 8+ characters signs in. Returns the error
  /// message, or null on success.
  String? signIn(String email, String password) {
    if (password.length < 8) return wrongLoginMessage;
    state = const AuthState(signedIn: true);
    return null;
  }

  /// Returns the field errors; on success signs in and asks for onboarding.
  SignUpErrors signUp(
    String name,
    String username,
    String email,
    String password,
    String confirm,
  ) {
    final handle = username.trim().replaceFirst('@', '').toLowerCase();
    final strong =
        password.length >= 8 &&
        RegExp('[A-Za-z]').hasMatch(password) &&
        RegExp('[0-9]').hasMatch(password);
    final errors = SignUpErrors(
      username: handle == 'alvin' ? usernameTakenMessage : null,
      password: strong ? null : weakPasswordMessage,
      confirm: confirm == password ? null : passwordMismatchMessage,
    );
    if (errors.isEmpty) {
      state = const AuthState(signedIn: true, needsOnboarding: true);
    }
    return errors;
  }

  void signInWithGoogle() {
    state = const AuthState(signedIn: true);
  }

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
