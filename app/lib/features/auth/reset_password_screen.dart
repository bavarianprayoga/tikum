import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/inputs.dart';
import 'auth_frame.dart';
import 'auth_state.dart';
import 'auth_widgets.dart';

/// 1d Reset password. Sending pops back to Login with `true`, and Login shows
/// the "Reset link sent" toast.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key});

  @override
  ConsumerState<ResetPasswordScreen> createState() =>
      _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen>
    with SubmitOnce<ResetPasswordScreen> {
  final _email = TextEditingController();
  String? _error;

  /// Pops back only once the link was really sent.
  Future<void> _send() => submit(() async {
    final error = await ref
        .read(authProvider.notifier)
        .sendPasswordReset(_email.text);
    if (!mounted) return;
    if (error == null) {
      _back(sent: true);
    } else {
      setState(() => _error = error);
    }
  }, onError: (message) => setState(() => _error = message));

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _back({bool sent = false}) {
    if (context.canPop()) {
      context.pop(sent);
    } else {
      context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    return TikumAuthFrame(
      footer: TikumAuthFooter(
        prompt: 'Remembered it?',
        link: 'Log in',
        onLink: _back,
      ),
      children: [
        const Align(alignment: Alignment.centerLeft, child: TikumLogo()),
        Semantics(
          header: true,
          child: Text('Reset password', style: TikumText.title24),
        ),
        Text(
          "Enter the email you signed up with. We'll send you a link to set a "
          'new password.',
          style: TikumText.body14.copyWith(color: context.colors.inkMuted),
        ),
        TikumTextField(
          label: 'Email',
          hint: 'you@example.com',
          controller: _email,
          errorText: _error,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        TikumButton(
          label: 'Send reset link',
          onPressed: submitting ? null : _send,
        ),
      ],
    );
  }
}
