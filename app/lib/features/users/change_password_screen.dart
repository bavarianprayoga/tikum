import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/tikum_api.dart' show apiProvider;
import '../../core/models/json.dart' show asJson;
import '../../core/providers.dart' show meProvider;
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart' show TikumIcons;
import '../../core/widgets/inputs.dart';
import '../auth/auth_state.dart'
    show authProvider, googleAccountMessage, passwordMismatchMessage;
import '../auth/reset_password_screen.dart' show resetLinkSentMessage;

const String passwordUpdatedMessage = 'Password updated';

/// Change password ('/settings/password', Figma 2f / 2f error), through
/// Supabase Auth (`AuthNotifier.changePassword`). On sample data any
/// current password of 8+ characters is accepted.
///
/// An account made with Google has no password to change (`POST
/// /accounts/lookup` answers `google`): the screen offers the reset link
/// instead, which sets one (architecture.md § Authentication). Forgot
/// password? sends the same link to an account that has one.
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

  /// Whether the lookup has answered (or failed, which shows the form).
  bool _checked = false;

  /// `POST /accounts/lookup`'s `account` for my email; null when it failed.
  String? _account;
  bool _sendingLink = false;

  @override
  void initState() {
    super.initState();
    unawaited(_checkAccount());
  }

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _checkAccount() async {
    String? account;
    try {
      final email = (await ref.read(meProvider.future)).email;
      if (email != null) {
        final json = await ref
            .read(apiProvider)
            .post('/accounts/lookup', body: {'email': email});
        account = asJson(json)['account'] as String?;
      }
    } on Object catch (_) {
      // The form, with Forgot password? for the link.
    }
    if (mounted) {
      setState(() {
        _account = account;
        _checked = true;
      });
    }
  }

  /// Emails the reset link to my address; it opens Set new password.
  Future<void> _sendLink() async {
    final email = ref.read(meProvider).value?.email;
    if (email == null || _sendingLink) return;
    setState(() => _sendingLink = true);
    final error = await ref
        .read(authProvider.notifier)
        .sendPasswordReset(email);
    if (!mounted) return;
    setState(() => _sendingLink = false);
    showTikumToast(context, error ?? resetLinkSentMessage);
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
    final errors = await ref
        .read(authProvider.notifier)
        .changePassword(current, next);
    if (!mounted) return;
    if (errors.isEmpty) {
      showTikumToast(context, passwordUpdatedMessage);
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = false;
      _currentError = errors.current;
      _nextError = errors.next;
    });
    final form = errors.form;
    if (form != null) showTikumToast(context, form);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    Widget? bottomBar;
    if (!_checked) {
      body = Center(
        child: CircularProgressIndicator(color: context.colors.accent),
      );
    } else if (_account == 'google') {
      final email = ref.watch(meProvider).value?.email ?? 'your email';
      body = SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.key,
          title: googleAccountMessage,
          body:
              "It has no password yet. We'll email a link to $email to set "
              'one.',
        ),
      );
      bottomBar = TikumActionBar(
        primaryLabel: 'Send link',
        onPrimary: _sendingLink ? null : _sendLink,
        primaryBusy: _sendingLink,
      );
    } else {
      body = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TikumTextField(
                  label: 'Current password',
                  controller: _current,
                  obscureText: true,
                  errorText: _currentError,
                  textInputAction: TextInputAction.next,
                  onChanged: (_) => _clearErrors(),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TikumTextButton(
                    label: 'Forgot password?',
                    onPressed: _sendingLink ? null : _sendLink,
                  ),
                ),
              ],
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
      );
      bottomBar = TikumActionBar(
        primaryLabel: 'Update password',
        onPrimary: _saving ? null : _submit,
        primaryBusy: _saving,
      );
    }
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Change password'),
      body: body,
      bottomNavigationBar: bottomBar,
    );
  }
}
