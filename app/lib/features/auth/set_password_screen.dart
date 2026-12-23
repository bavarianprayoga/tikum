import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../users/change_password_screen.dart' show passwordUpdatedMessage;
import 'auth_frame.dart';
import 'auth_widgets.dart';
import 'password_field.dart';

/// Set new password, opened by a password reset link
/// ([AuthState.settingPassword]). Saving signs in, and the router goes on
/// to Home.
class SetPasswordScreen extends ConsumerStatefulWidget {
  const SetPasswordScreen({super.key});

  @override
  ConsumerState<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends ConsumerState<SetPasswordScreen>
    with SubmitOnce<SetPasswordScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  String? _confirmError;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_password.text != _confirm.text) {
      setState(() => _confirmError = passwordMismatchMessage);
      return;
    }
    await submit(() async {
      final error = await ref
          .read(authProvider.notifier)
          .setNewPassword(_password.text);
      if (!mounted) return;
      if (error == null) {
        showTikumToast(context, passwordUpdatedMessage);
        setState(() => submitted = true);
      } else {
        setState(() => _error = error);
      }
    }, onError: (message) => setState(() => _error = message));
  }

  void _clearErrors(String _) {
    if (_error == null && _confirmError == null) return;
    setState(() => _error = _confirmError = null);
  }

  @override
  Widget build(BuildContext context) {
    return TikumAuthFrame(
      children: [
        const Align(alignment: Alignment.centerLeft, child: TikumLogo()),
        Semantics(
          header: true,
          child: Text('Set new password', style: TikumText.title24),
        ),
        TikumPasswordField(
          label: 'New password',
          hint: 'Create a password',
          controller: _password,
          errorText: _error,
          helperText: 'At least 8 characters, with a letter and a number',
          textInputAction: TextInputAction.next,
          onChanged: _clearErrors,
        ),
        TikumPasswordField(
          label: 'Confirm new password',
          hint: 'Enter the password again',
          controller: _confirm,
          errorText: _confirmError,
          textInputAction: TextInputAction.done,
          onChanged: _clearErrors,
        ),
        TikumButton(
          label: 'Update password',
          onPressed: submitting ? null : _save,
          busy: running(),
          done: submitted,
        ),
      ],
    );
  }
}
