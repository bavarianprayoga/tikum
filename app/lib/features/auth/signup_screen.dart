import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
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

class _SignupScreenState extends ConsumerState<SignupScreen> {
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  SignUpErrors _errors = const SignUpErrors();

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _signUp() {
    final errors = ref
        .read(authProvider.notifier)
        .signUp(
          _name.text.trim(),
          _username.text.trim(),
          _email.text.trim(),
          _password.text,
          _confirm.text,
        );
    setState(() => _errors = errors);
  }

  @override
  Widget build(BuildContext context) {
    return TikumAuthFrame(
      footer: TikumAuthFooter(
        prompt: 'Already have an account?',
        link: 'Log in',
        onLink: () => context.go('/login'),
      ),
      children: [
        const Align(alignment: Alignment.centerLeft, child: TikumLogo()),
        const Semantics(
          header: true,
          child: Text('Create your account', style: TikumText.title24),
        ),
        TikumTextField(
          label: 'Name',
          hint: 'Your full name',
          controller: _name,
          textInputAction: TextInputAction.next,
        ),
        TikumTextField(
          label: 'Username',
          hint: '@username',
          controller: _username,
          errorText: _errors.username,
          textInputAction: TextInputAction.next,
        ),
        TikumTextField(
          label: 'Email',
          hint: 'you@example.com',
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
        ),
        TikumPasswordField(
          label: 'Password',
          hint: 'Create a password',
          controller: _password,
          errorText: _errors.password,
          helperText: 'At least 8 characters, with a letter and a number',
          textInputAction: TextInputAction.next,
        ),
        TikumPasswordField(
          label: 'Confirm password',
          hint: 'Repeat the password',
          controller: _confirm,
          errorText: _errors.confirm,
          textInputAction: TextInputAction.done,
        ),
        TikumButton(label: 'Sign up', onPressed: _signUp),
        const TikumOrDivider(),
        TikumGoogleButton(
          onPressed: () => ref.read(authProvider.notifier).signInWithGoogle(),
        ),
      ],
    );
  }
}
