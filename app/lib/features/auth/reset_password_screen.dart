import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/inputs.dart';
import 'auth_frame.dart';
import 'auth_widgets.dart';

/// 1d Reset password. Sending pops back to Login with `true`, and Login shows
/// the "Reset link sent" toast.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key});

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _email = TextEditingController();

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
        const Semantics(
          header: true,
          child: Text('Reset password', style: TikumText.title24),
        ),
        Text(
          "Enter the email you signed up with. We'll send you a link to set a "
          'new password.',
          style: TikumText.body14.copyWith(color: TikumColors.inkMuted),
        ),
        TikumTextField(
          label: 'Email',
          hint: 'you@example.com',
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
        ),
        TikumButton(
          label: 'Send reset link',
          onPressed: () => _back(sent: true),
        ),
      ],
    );
  }
}
