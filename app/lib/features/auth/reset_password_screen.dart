import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/inputs.dart';
import 'auth_frame.dart';
import 'auth_widgets.dart';

const String resetLinkSentMessage = 'Reset link sent. Check your email.';
const String resetLinkExpiredMessage = 'That link expired or was already used';

/// 1d Reset password. Sending shows the 1e "Reset link sent" toast and goes
/// back to Login. [expired]: opened by a reset link that expired or was used
/// (`/reset-password?expired=1`). [email]: the one Enter your password had
/// (`?email=`), filled in.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key, this.expired = false, this.email = ''});

  final bool expired;
  final String email;

  @override
  ConsumerState<ResetPasswordScreen> createState() =>
      _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen>
    with SubmitOnce<ResetPasswordScreen> {
  late final _email = TextEditingController(text: widget.email);
  String? _error;

  /// Goes back only once the link was really sent.
  Future<void> _send() => submit(() async {
    final error = await ref
        .read(authProvider.notifier)
        .sendPasswordReset(_email.text);
    if (!mounted) return;
    if (error == null) {
      await showSubmitted();
      if (!mounted) return;
      showTikumToast(context, resetLinkSentMessage);
      _back();
    } else {
      setState(() => _error = error);
    }
  }, onError: (message) => setState(() => _error = message));

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = TikumText.body14.copyWith(color: context.colors.inkMuted);
    return TikumAuthFrame(
      footer: TikumAuthFooter(
        prompt: 'Remember your password?',
        link: 'Log in',
        onLink: _back,
      ),
      children: [
        const Align(alignment: Alignment.centerLeft, child: TikumLogo()),
        Semantics(
          header: true,
          child: Text('Reset password', style: TikumText.title24),
        ),
        if (widget.expired)
          const TikumNotice(
            title: resetLinkExpiredMessage,
            body: 'Send a new one below',
          ),
        Text(
          "Enter the email you signed up with. We'll send you a link to set a "
          'new password.',
          style: muted,
        ),
        // PKCE: only this phone holds the code that completes the link.
        Text('Open the link on this phone', style: muted),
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
          busy: running(),
          done: submitted,
        ),
      ],
    );
  }
}
