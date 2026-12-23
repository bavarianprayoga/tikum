import 'dart:async' show Timer;
import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/models/models.dart' show asJson;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/inputs.dart';
import 'auth_widgets.dart';
import 'password_field.dart';

enum _Step { email, password, create, code }

/// Seconds Supabase Auth waits before it sends another sign-up code to the
/// same address (backend architecture.md § Hosting).
const _resendSeconds = 60;

/// 1a Sign in, one step at a time (app-structure.md § Sign-in and
/// onboarding):
///
/// 1. The logo, Sign in with Google, and an email field.
///    `POST /accounts/lookup` picks the next step: Enter your password for
///    an account with a password, Create a password for a new one, or "This
///    account signs in with Google" on the field.
/// 2. Enter your password logs in, with Forgot password? (1d).
/// 3. Create a password creates the account. When the project confirms
///    emails, Check your email takes the 6-digit code Supabase sent, with
///    Resend code once a minute.
///
/// A new account goes on to onboarding and a login to Home (auth_redirect.dart).
/// The route stays `/login` throughout, so `?from=` (a link opened while
/// signed out) is kept.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with SubmitOnce<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirm = TextEditingController();
  final _code = TextEditingController();

  _Step _step = _Step.email;

  /// Whether the last step change went forward, for the slide direction.
  bool _forward = true;

  String? _emailError;
  String? _passwordError;
  String? _newPasswordError;
  String? _confirmError;
  String? _codeError;

  /// The address a sign-up code was sent to. Back to the email keeps it,
  /// and the password typed for it: the same address returns to the code,
  /// as Supabase refuses a second sign-up for a minute.
  String? _codeSentTo;

  /// Seconds until Resend code works again.
  int _resendIn = 0;
  Timer? _resendTimer;

  @override
  void dispose() {
    _resendTimer?.cancel();
    _email.dispose();
    _password.dispose();
    _newPassword.dispose();
    _confirm.dispose();
    _code.dispose();
    super.dispose();
  }

  String get _address => _email.text.trim();

  void _goTo(_Step step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _forward = step.index > _step.index;
      _step = step;
      if (step == _Step.email) {
        // Another email may come next: nothing typed for this one stays.
        for (final field in [_password, _confirm, _code]) {
          field.clear();
        }
        _passwordError = _newPasswordError = _confirmError = _codeError = null;
        if (_codeSentTo == null) _newPassword.clear();
      }
    });
  }

  /// Another address was entered: the code sent to the last one is off.
  void _dropCode() {
    _codeSentTo = null;
    _newPassword.clear();
    _resendTimer?.cancel();
    _resendIn = 0;
  }

  void _showError(String message) => showTikumToast(context, message);

  /// Resend code waits [_resendSeconds] after a code was sent.
  void _startResendWait() {
    _resendTimer?.cancel();
    setState(() => _resendIn = _resendSeconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _resendIn--);
      if (_resendIn == 0) timer.cancel();
    });
  }

  // ------------------------------------------------------------ actions

  Future<void> _lookUp() => submit(() async {
    if (!isValidEmail(_address)) {
      setState(() => _emailError = invalidEmailMessage);
      return;
    }
    if (_codeSentTo == _address.toLowerCase()) return _goTo(_Step.code);
    _dropCode();
    final String account;
    try {
      final json = await ref
          .read(apiProvider)
          .post('/accounts/lookup', body: {'email': _address});
      account = asJson(json)['account'] as String;
    } on TikumApiException catch (e) {
      if (mounted) _showError(e.message);
      return;
    }
    if (!mounted) return;
    switch (account) {
      case 'password':
        _goTo(_Step.password);
      case 'google':
        setState(() => _emailError = googleAccountMessage);
      default:
        _goTo(_Step.create);
    }
  }, onError: _showError);

  Future<void> _logIn() => submit(() async {
    final error = await ref
        .read(authProvider.notifier)
        .signIn(_address, _password.text);
    // On success the router redirects to Home (or the link that was opened).
    if (!mounted) return;
    setState(() {
      _passwordError = error;
      submitted = error == null;
    });
  }, onError: _showError);

  Future<void> _signUp() => submit(() async {
    final result = await ref
        .read(authProvider.notifier)
        .signUp(_address, _newPassword.text, _confirm.text);
    if (!mounted) return;
    setState(() {
      _newPasswordError = result.password;
      _confirmError = result.confirm;
    });
    final form = result.form;
    if (form != null) _showError(form);
    if (result.codeSent) {
      _codeSentTo = _address.toLowerCase();
      _goTo(_Step.code);
      _startResendWait();
    }
    // Signed in otherwise: the router opens onboarding.
  }, onError: _showError);

  void _clearSignUpErrors(String _) {
    if (_newPasswordError == null && _confirmError == null) return;
    setState(() => _newPasswordError = _confirmError = null);
  }

  Future<void> _verify() => submit(() async {
    final error = await ref
        .read(authProvider.notifier)
        .verifySignUpCode(_address, _code.text, _newPassword.text);
    if (!mounted) return;
    setState(() {
      _codeError = error;
      submitted = error == null;
    });
  }, onError: _showError);

  Future<void> _resend() => submit(
    () async {
      final error = await ref
          .read(authProvider.notifier)
          .resendSignUpCode(_address);
      if (!mounted) return;
      if (error != null) {
        _showError(error);
      } else {
        showTikumToast(context, codeResentMessage);
        _startResendWait();
      }
    },
    onError: _showError,
    button: 'resend',
  );

  Future<void> _signInWithGoogle() => submit(
    () async {
      final error = await ref.read(authProvider.notifier).signInWithGoogle();
      if (error != null && mounted) _showError(error);
    },
    onError: _showError,
    button: 'google',
  );

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == _Step.email,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !submitting) _goTo(_Step.email);
      },
      child: TikumStepSwitcher(
        forward: _forward,
        child: KeyedSubtree(
          key: ValueKey(_step),
          child: switch (_step) {
            _Step.email => _emailStep(context),
            _Step.password => _passwordStep(context),
            _Step.create => _createStep(context),
            _Step.code => _codeStep(context),
          },
        ),
      ),
    );
  }

  /// The logo in the middle, the ways in at the bottom; the column scrolls
  /// when the keyboard is up.
  Widget _emailStep(BuildContext context) {
    final padding = TikumInsets.page.copyWith(top: TikumSpace.xl);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: padding,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: max(0, constraints.maxHeight - padding.vertical),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox.shrink(),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: TikumSpace.xxl),
                    child: Center(child: TikumLogo()),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: TikumSpace.lg,
                    children: [
                      TikumGoogleButton(
                        onPressed: submitting ? null : _signInWithGoogle,
                        busy: running('google'),
                      ),
                      const TikumOrDivider(),
                      TikumTextField(
                        label: 'Email',
                        hint: 'you@example.com',
                        controller: _email,
                        errorText: _emailError,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.done,
                        onChanged: (_) {
                          if (_emailError != null) {
                            setState(() => _emailError = null);
                          }
                        },
                      ),
                      TikumButton(
                        label: 'Continue',
                        onPressed: submitting ? null : _lookUp,
                        busy: running(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A step after the email: Back, a title, the email under it, then
  /// [children].
  Widget _stepPage(
    BuildContext context, {
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    return Scaffold(
      appBar: TikumPageHeader(
        title: '',
        onLeading: submitting ? null : () => _goTo(_Step.email),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: TikumInsets.page,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: TikumSpace.lg,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: TikumSpace.xs,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title, style: TikumText.title24),
                  ),
                  Text(
                    subtitle,
                    style: TikumText.body14.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
                ],
              ),
              ...children,
            ],
          ),
        ),
      ),
    );
  }

  Widget _passwordStep(BuildContext context) => _stepPage(
    context,
    title: 'Enter your password',
    subtitle: _address,
    children: [
      TikumPasswordField(
        label: 'Password',
        hint: '••••••••',
        controller: _password,
        errorText: _passwordError,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_passwordError != null) setState(() => _passwordError = null);
        },
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TikumTextButton(
          label: 'Forgot password?',
          onPressed: () => context.push(
            Uri(
              path: '/reset-password',
              queryParameters: {'email': _address},
            ).toString(),
          ),
        ),
      ),
      TikumButton(
        label: 'Log in',
        onPressed: submitting ? null : _logIn,
        busy: running(),
        done: submitted,
      ),
    ],
  );

  Widget _createStep(BuildContext context) => _stepPage(
    context,
    title: 'Create a password',
    subtitle: _address,
    children: [
      TikumPasswordField(
        label: 'Password',
        hint: 'Create a password',
        controller: _newPassword,
        errorText: _newPasswordError,
        helperText: 'At least 8 characters, with a letter and a number',
        textInputAction: TextInputAction.next,
        onChanged: _clearSignUpErrors,
      ),
      TikumPasswordField(
        label: 'Confirm password',
        hint: 'Enter the password again',
        controller: _confirm,
        errorText: _confirmError,
        textInputAction: TextInputAction.done,
        onChanged: _clearSignUpErrors,
      ),
      TikumButton(
        label: 'Continue',
        onPressed: submitting ? null : _signUp,
        busy: running(),
      ),
    ],
  );

  Widget _codeStep(BuildContext context) => _stepPage(
    context,
    title: 'Check your email',
    subtitle: 'Enter the 6-digit code we sent to $_address',
    children: [
      TikumTextField(
        label: 'Code',
        hint: '123456',
        controller: _code,
        errorText: _codeError,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_codeError != null) setState(() => _codeError = null);
        },
      ),
      TikumButton(
        label: 'Verify',
        onPressed: submitting ? null : _verify,
        busy: running(),
        done: submitted,
      ),
      Center(
        child: TikumTextButton(
          label: _resendIn > 0 ? 'Resend code in $_resendIn s' : 'Resend code',
          onPressed: submitting || _resendIn > 0 ? null : _resend,
        ),
      ),
    ],
  );
}
