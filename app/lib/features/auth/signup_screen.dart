import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/inputs.dart';
import 'auth_frame.dart';
import 'auth_state.dart';
import 'auth_widgets.dart';
import 'password_field.dart';

/// 1b Sign up (with field errors). Success goes to onboarding (redirect).
class SignupScreen extends ConsumerStatefulWidget {
  const SignupScreen({super.key});

  @override
  ConsumerState<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends ConsumerState<SignupScreen>
    with SubmitOnce<SignupScreen> {
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  SignUpErrors _errors = const SignUpErrors();

  /// Name, username, email, password, confirm: the first field with an
  /// error scrolls into view, as Sign up sits below them all.
  final _fields = List.generate(5, (_) => GlobalKey());

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _signUp() => submit(() async {
    final errors = await ref
        .read(authProvider.notifier)
        .signUp(
          _name.text.trim(),
          _username.text.trim(),
          _email.text.trim(),
          _password.text,
          _confirm.text,
        );
    if (!mounted) return;
    setState(() => _errors = errors);
    final first = [
      errors.name,
      errors.username,
      errors.email,
      errors.password,
      errors.confirm,
    ].indexWhere((e) => e != null);
    if (first >= 0) {
      // After the frame that lays the error out.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final field = _fields[first].currentContext;
        if (field != null && field.mounted) {
          Scrollable.ensureVisible(
            field,
            duration: const Duration(milliseconds: 200),
          );
        }
      });
    }
    final form = errors.form;
    if (form != null) _showError(form);
  }, onError: _showError);

  Future<void> _signInWithGoogle() => submit(() async {
    final error = await ref.read(authProvider.notifier).signInWithGoogle();
    if (error != null && mounted) _showError(error);
  }, onError: _showError);

  void _showError(String message) => showTikumToast(context, message);

  @override
  Widget build(BuildContext context) {
    return TikumAuthFrame(
      footer: TikumAuthFooter(
        prompt: 'Already have an account?',
        link: 'Log in',
        onLink: () => context.go(withCurrentQuery(context, '/login')),
      ),
      children: [
        const Align(alignment: Alignment.centerLeft, child: TikumLogo()),
        Semantics(
          header: true,
          child: Text('Create your account', style: TikumText.title24),
        ),
        TikumTextField(
          key: _fields[0],
          label: 'Name',
          hint: 'Your full name',
          controller: _name,
          errorText: _errors.name,
          textInputAction: TextInputAction.next,
        ),
        TikumTextField(
          key: _fields[1],
          label: 'Username',
          hint: '@username',
          controller: _username,
          errorText: _errors.username,
          textInputAction: TextInputAction.next,
        ),
        TikumTextField(
          key: _fields[2],
          label: 'Email',
          hint: 'you@example.com',
          controller: _email,
          errorText: _errors.email,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
        ),
        TikumPasswordField(
          key: _fields[3],
          label: 'Password',
          hint: 'Create a password',
          controller: _password,
          errorText: _errors.password,
          helperText: 'At least 8 characters, with a letter and a number',
          textInputAction: TextInputAction.next,
        ),
        TikumPasswordField(
          key: _fields[4],
          label: 'Confirm password',
          hint: 'Repeat the password',
          controller: _confirm,
          errorText: _errors.confirm,
          textInputAction: TextInputAction.done,
        ),
        TikumButton(label: 'Sign up', onPressed: submitting ? null : _signUp),
        const TikumOrDivider(),
        TikumGoogleButton(onPressed: submitting ? null : _signInWithGoogle),
      ],
    );
  }
}
