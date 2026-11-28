import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/inputs.dart';
import '../auth/auth_state.dart' show passwordMismatchMessage;

const String passwordUpdatedMessage = 'Password updated';

/// Change password ('/settings/password', Figma 2f / 2f error). The sample
/// API accepts any current password of 8+ characters.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final TextEditingController _current = TextEditingController();
  final TextEditingController _next = TextEditingController();
  final TextEditingController _confirm = TextEditingController();

  String? _currentError;
  String? _nextError;
  String? _confirmError;
  bool _saving = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _clearErrors() {
    if (_currentError == null && _nextError == null && _confirmError == null) {
      return;
    }
    setState(() {
      _currentError = null;
      _nextError = null;
      _confirmError = null;
    });
  }

  Future<void> _submit() async {
    final current = _current.text;
    final next = _next.text;
    if (next != _confirm.text) {
      setState(() => _confirmError = passwordMismatchMessage);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(settingsActionsProvider).changePassword(current, next);
      if (!mounted) return;
      showTikumToast(context, passwordUpdatedMessage);
      Navigator.of(context).pop();
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        if (e.message == wrongCurrentPasswordError) {
          _currentError = e.message;
        } else if (e.message == weakPasswordError) {
          _nextError = e.message;
        } else {
          showTikumToast(context, e.message);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Change password'),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            TikumTextField(
              label: 'Current password',
              controller: _current,
              obscureText: true,
              errorText: _currentError,
              textInputAction: TextInputAction.next,
              onChanged: (_) => _clearErrors(),
            ),
            TikumTextField(
              label: 'New password',
              controller: _next,
              obscureText: true,
              errorText: _nextError,
              helperText: 'At least 8 characters, with a letter and a number',
              textInputAction: TextInputAction.next,
              onChanged: (_) => _clearErrors(),
            ),
            TikumTextField(
              label: 'Confirm new password',
              controller: _confirm,
              obscureText: true,
              errorText: _confirmError,
              textInputAction: TextInputAction.done,
              onChanged: (_) => _clearErrors(),
            ),
          ],
        ),
      ),
      bottomNavigationBar: TikumActionBar(
        primaryLabel: 'Update password',
        onPrimary: _saving ? null : _submit,
      ),
    );
  }
}
