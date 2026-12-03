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

/// 1a Login (error state; 1e toast after a reset link was sent).
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with SubmitOnce<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _logIn() => submit(() async {
    final error = await ref
        .read(authProvider.notifier)
        .signIn(_email.text.trim(), _password.text);
    // On success the router redirects to Home (or the link that was opened).
    if (mounted) setState(() => _error = error);
  }, onError: _showError);

  Future<void> _signInWithGoogle() => submit(() async {
    final error = await ref.read(authProvider.notifier).signInWithGoogle();
    if (error != null && mounted) _showError(error);
  }, onError: _showError);

  void _showError(String message) => setState(() => _error = message);

  Future<void> _forgotPassword() async {
    final sent = await context.push<bool>('/reset-password');
    if (sent == true && mounted) {
      showTikumToast(context, 'Reset link sent. Check your email.');
    }
  }

  void _clearError(String _) {
    if (_error != null) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    return TikumAuthFrame(
      footer: TikumAuthFooter(
        prompt: "Don't have an account?",
        link: 'Sign up',
        onLink: () => context.go('/signup'),
      ),
      children: [
        const Align(alignment: Alignment.centerLeft, child: TikumLogo()),
        Semantics(
          header: true,
          child: Text('Log in', style: TikumText.title24),
        ),
        TikumTextField(
          label: 'Email',
          hint: 'you@example.com',
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          onChanged: _clearError,
        ),
        TikumPasswordField(
          label: 'Password',
          hint: '••••••••',
          controller: _password,
          errorText: _error,
          textInputAction: TextInputAction.done,
          onChanged: _clearError,
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TikumTextButton(
            label: 'Forgot password?',
            onPressed: _forgotPassword,
          ),
        ),
        TikumButton(label: 'Log in', onPressed: submitting ? null : _logIn),
        const TikumOrDivider(),
        TikumGoogleButton(onPressed: submitting ? null : _signInWithGoogle),
      ],
    );
  }
}
