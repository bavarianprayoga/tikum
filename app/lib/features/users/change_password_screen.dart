import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/tikum_api.dart' show apiProvider;
import '../../core/auth/auth_state.dart'
    show
        PasswordChangeErrors,
        authProvider,
        googleAccountMessage,
        passwordMismatchMessage;
import '../../core/models/json.dart' show asJson;
import '../../core/motion.dart';
import '../../core/providers.dart' show meProvider, readAnswer;
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart' show TikumIcons;
import '../../core/widgets/inputs.dart';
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

  final _touched = <TextEditingController>{};
  String? _currentError;
  String? _nextError;
  bool _saving = false;

  /// Updated: the button shows its check before the screen closes.
  bool _saved = false;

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
      final email = (await readAnswer(ref, meProvider.future)).email;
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

  PasswordChangeErrors get _errors {
    final local = ref
        .read(authProvider.notifier)
        .validatePasswordChange(_current.text, _next.text);
    return PasswordChangeErrors(
      current: local.current ?? _currentError,
      next: local.next ?? _nextError,
    );
  }

  String? get _confirmError =>
      _confirm.text.isEmpty || _confirm.text != _next.text
      ? passwordMismatchMessage
      : null;

  void _touch(TextEditingController field) =>
      setState(() => _touched.add(field));

  void _showErrors() =>
      setState(() => _touched.addAll([_current, _next, _confirm]));

  Future<void> _submit() async {
    if (_saving) return;
    if (!_errors.isEmpty || _confirmError != null) return _showErrors();
    final current = _current.text;
    final next = _next.text;
    setState(() => _saving = true);
    final errors = await ref
        .read(authProvider.notifier)
        .changePassword(current, next);
    if (!mounted) return;
    if (errors.isEmpty) {
      setState(() => _saved = true);
      await Future<void>.delayed(TikumMotion.doneHold);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      unawaited(toastAfterLeaving(navigator, passwordUpdatedMessage));
      navigator.pop();
      return;
    }
    setState(() {
      _saving = false;
      if (_current.text == current) _currentError = errors.current;
      if (_next.text == next) _nextError = errors.next;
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
              "Your account has no password yet. We'll email a link to "
              '$email so you can set one.',
        ),
      );
      bottomBar = TikumActionBar(
        primaryLabel: 'Send link',
        onPrimary: _sendingLink ? null : _sendLink,
        primaryBusy: _sendingLink,
      );
    } else {
      final errors = _errors;
      final canSubmit = !_saving && errors.isEmpty && _confirmError == null;
      body = SingleChildScrollView(
        padding: TikumInsets.pageAboveBar,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TikumSpace.lg,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TikumTextField(
                  label: 'Current password',
                  controller: _current,
                  obscureText: true,
                  errorText: _touched.contains(_current)
                      ? errors.current
                      : null,
                  textInputAction: TextInputAction.next,
                  onChanged: (_) => setState(() {
                    _touched.add(_current);
                    _currentError = null;
                  }),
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
              errorText: _touched.contains(_next) ? errors.next : null,
              helperText: 'At least 8 characters, with a letter and a number',
              textInputAction: TextInputAction.next,
              onTap: () => _touch(_next),
              onChanged: (_) => setState(() {
                _touched.add(_next);
                _nextError = null;
              }),
            ),
            TikumTextField(
              label: 'Confirm new password',
              controller: _confirm,
              obscureText: true,
              errorText: _touched.contains(_confirm) ? _confirmError : null,
              textInputAction: TextInputAction.done,
              onTap: () => _touch(_confirm),
              onChanged: (_) => _touch(_confirm),
            ),
          ],
        ),
      );
      bottomBar = TikumActionBar(
        primaryLabel: 'Update password',
        onPrimary: canSubmit ? _submit : null,
        onInvalidPrimary: _showErrors,
        primaryBusy: _saving && !_saved,
        primaryDone: _saved,
      );
    }
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Change password'),
      body: body,
      bottomNavigationBar: bottomBar,
    );
  }
}
