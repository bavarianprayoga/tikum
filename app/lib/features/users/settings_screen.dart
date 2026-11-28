import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show textSizeLabel;
import '../../core/models/models.dart'
    show Me, NotificationSetting, isNotificationEnabled;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/profile_widgets.dart';
import '../../core/widgets/rows.dart';
import '../auth/auth_state.dart';

const String languageComingLaterMessage = 'Bahasa Indonesia is coming later';
const String lightThemeComingLaterMessage = 'Light theme is coming later';

String _languageLabel(String code) =>
    code == 'id' ? 'Bahasa Indonesia' : 'English';

/// The app is dark only for now: "system" follows the device, shown as
/// "Same as device"; everything else is Dark.
String _themeLabel(String theme) =>
    theme == 'system' ? 'Same as device' : 'Dark';

String _messagePermissionLabel(String value) => switch (value) {
  'friends' => 'Friends',
  'nobody' => 'Nobody',
  _ => 'Everyone',
};

/// Settings ('/settings', Figma 2e / 2i): account, push and email
/// notification toggles (PUT /me/notification-settings), display (language,
/// text size, theme), privacy & safety, about, log out and delete account.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// Toggle values changed here, shown before the PUT answers.
  final Map<String, bool> _pending = {};

  SettingsActions get _actions => ref.read(settingsActionsProvider);

  Future<void> _run(Future<Object?> Function() action) async {
    try {
      await action();
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
  }

  // ------------------------------------------------------------ toggles

  bool _enabled(
    List<NotificationSetting> settings,
    String channel,
    String type,
  ) =>
      _pending['$channel/$type'] ??
      isNotificationEnabled(settings, channel, type);

  Future<void> _setToggle(String channel, String type, bool value) async {
    final key = '$channel/$type';
    setState(() => _pending[key] = value);
    try {
      await _actions.updateSettings([
        NotificationSetting(channel: channel, type: type, isEnabled: value),
      ]);
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
    if (mounted) setState(() => _pending.remove(key));
  }

  Widget _toggle(
    List<NotificationSetting> settings,
    String channel,
    String type,
    TikumIcons icon,
    String label, [
    String? description,
  ]) {
    return TikumSettingsRow(
      key: ValueKey('setting-$channel-$type'),
      icon: icon,
      label: label,
      description: description,
      trailing: TikumSettingsTrailing.toggle,
      toggleValue: _enabled(settings, channel, type),
      onChanged: (v) => _setToggle(channel, type, v),
    );
  }

  // ------------------------------------------------------------ sheets

  /// RadioRows + Done / Cancel. Pops with the chosen value on Done.
  Future<String?> _choose({
    required String title,
    String? subtitle,
    required List<(String, String)> options,
    required String current,
  }) {
    return showTikumSheet<String>(
      context,
      builder: (_) => _ChoiceSheet(
        title: title,
        subtitle: subtitle,
        options: options,
        current: current,
      ),
    );
  }

  void _showEmail(Me me) {
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Email',
        subtitle: me.email ?? '',
        showCancel: false,
        children: [
          Text(
            'To change your email, contact support at support@tikum.app. '
            'We confirm the change with both addresses.',
            style: TikumText.body14.copyWith(color: TikumColors.inkMuted),
          ),
          const SizedBox(height: 8),
          TikumButton(
            label: 'OK',
            variant: TikumButtonVariant.secondary,
            onPressed: () => Navigator.of(sheetContext).pop(),
          ),
        ],
      ),
    );
  }

  Future<void> _pickHomeArea(Me me) async {
    final areas = await ref.read(areasNearProvider(null).future);
    if (!mounted) return;
    final picked = await _choose(
      title: 'Home area',
      subtitle: 'Used for distance when location is off.',
      options: [for (final a in areas) ('${a.id}', a.nameWithCity)],
      current: '${me.homeArea?.id ?? ''}',
    );
    final id = picked == null ? null : int.tryParse(picked);
    if (id == null || id == me.homeArea?.id || !mounted) return;
    await _run(() => _actions.updateProfile(homeAreaId: id));
  }

  Future<void> _pickLanguage(Me me) async {
    final picked = await _choose(
      title: 'Language',
      subtitle: 'Changes the language of the whole app.',
      options: const [('en', 'English'), ('id', 'Bahasa Indonesia')],
      current: me.language,
    );
    if (picked == null || !mounted) return;
    if (picked == 'id') {
      showTikumToast(context, languageComingLaterMessage);
    }
  }

  Future<void> _pickTextSize(Me me) async {
    final picked = await _choose(
      title: 'Text size',
      subtitle: 'Makes all text in the app smaller or larger.',
      options: const [
        ('small', 'Small'),
        ('default', 'Default'),
        ('large', 'Large'),
        ('extra_large', 'Extra large'),
      ],
      current: me.textSize,
    );
    if (picked == null || picked == me.textSize || !mounted) return;
    await _run(() => _actions.setTextSize(picked));
  }

  Future<void> _pickTheme(Me me) async {
    final picked = await _choose(
      title: 'Theme',
      subtitle: 'Light is easier to read in bright places.',
      options: const [
        ('dark', 'Dark'),
        ('light', 'Light'),
        ('system', 'Same as device'),
      ],
      current: me.theme == 'light' ? 'dark' : me.theme,
    );
    if (picked == null || !mounted) return;
    if (picked == 'light') {
      showTikumToast(context, lightThemeComingLaterMessage);
      return;
    }
    if (picked == me.theme) return;
    await _run(() => _actions.updateProfile(theme: picked));
  }

  Future<void> _pickMessagePermission(Me me) async {
    final picked = await _choose(
      title: 'Who can message me',
      subtitle: 'People you block can never message you.',
      options: const [
        ('everyone', 'Everyone'),
        ('friends', 'Friends'),
        ('nobody', 'Nobody'),
      ],
      current: me.messagePermission,
    );
    if (picked == null || picked == me.messagePermission || !mounted) return;
    await _run(() => _actions.updateProfile(messagePermission: picked));
  }

  // ------------------------------------------------------------ account

  void _signOut() {
    ref.read(authProvider.notifier).signOut();
    context.go('/login');
  }

  void _confirmLogOut() {
    showTikumDialog<void>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: 'Log out?',
        confirmLabel: 'Log out',
        onConfirm: () {
          Navigator.of(dialogContext).pop();
          _signOut();
        },
      ),
    );
  }

  void _confirmDelete() {
    showTikumDialog<void>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: 'Delete your account?',
        body:
            'Your profile, friends and messages will be removed and sessions '
            "you host cancelled. This can't be undone.",
        cancelLabel: 'Keep',
        confirmLabel: 'Delete account',
        onConfirm: () async {
          Navigator.of(dialogContext).pop();
          try {
            await _actions.deleteAccount();
          } on TikumApiException catch (e) {
            if (mounted) showTikumToast(context, e.message);
            return;
          }
          if (mounted) _signOut();
        },
      ),
    );
  }

  // ------------------------------------------------------------ build

  Widget _gap() => const SizedBox(height: 24);

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider).value;
    final settings = ref.watch(notificationSettingsProvider).value ?? const [];
    final blocked = ref.watch(blockedUsersProvider).value;

    if (me == null) {
      return const Scaffold(
        appBar: TikumPageHeader(title: 'Settings'),
        body: Center(
          child: CircularProgressIndicator(color: TikumColors.accent),
        ),
      );
    }

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Settings'),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TikumSettingsSection(
              label: 'Account',
              children: [
                TikumSettingsRow(
                  icon: TikumIcons.mail,
                  label: 'Email',
                  value: me.email,
                  onTap: () => _showEmail(me),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.key,
                  label: 'Change password',
                  onTap: () => context.push('/settings/password'),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.pin,
                  label: 'Home area',
                  description: 'For distance when location is off',
                  value: me.homeArea?.nameWithCity,
                  onTap: () => _pickHomeArea(me),
                ),
              ],
            ),
            _gap(),
            TikumSettingsSection(
              label: 'Push notifications',
              children: [
                _toggle(
                  settings,
                  'push',
                  'session_updates',
                  TikumIcons.ticket,
                  'Session updates',
                  'Approvals, changes, price changes, cancellations',
                ),
                _toggle(
                  settings,
                  'push',
                  'reminders',
                  TikumIcons.clock,
                  'Reminders',
                  'Before the confirmation deadline and before start',
                ),
                _toggle(
                  settings,
                  'push',
                  'messages',
                  TikumIcons.chat,
                  'Messages',
                ),
                _toggle(
                  settings,
                  'push',
                  'invitations',
                  TikumIcons.userPlus,
                  'Invitations & friend requests',
                ),
                _toggle(
                  settings,
                  'push',
                  'recommendations',
                  TikumIcons.star,
                  'Recommendations',
                  'New sessions matching your interests',
                ),
              ],
            ),
            _gap(),
            TikumSettingsSection(
              label: 'Email notifications',
              children: [
                _toggle(
                  settings,
                  'email',
                  'session_updates',
                  TikumIcons.ticket,
                  'Session updates',
                ),
                _toggle(
                  settings,
                  'email',
                  'reminders',
                  TikumIcons.clock,
                  'Reminders',
                ),
                _toggle(
                  settings,
                  'email',
                  'invitations',
                  TikumIcons.userPlus,
                  'Invitations & friend requests',
                ),
              ],
            ),
            _gap(),
            TikumSettingsSection(
              label: 'Display',
              children: [
                TikumSettingsRow(
                  icon: TikumIcons.discover,
                  label: 'Language',
                  value: _languageLabel(me.language),
                  onTap: () => _pickLanguage(me),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.fileText,
                  label: 'Text size',
                  value: textSizeLabel(me.textSize),
                  onTap: () => _pickTextSize(me),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.eye,
                  label: 'Theme',
                  value: _themeLabel(me.theme),
                  onTap: () => _pickTheme(me),
                ),
              ],
            ),
            _gap(),
            TikumSettingsSection(
              label: 'Privacy & safety',
              children: [
                TikumSettingsRow(
                  icon: TikumIcons.chat,
                  label: 'Who can message me',
                  value: _messagePermissionLabel(me.messagePermission),
                  onTap: () => _pickMessagePermission(me),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.ban,
                  label: 'Blocked users',
                  value: blocked == null ? null : '${blocked.length}',
                  onTap: () => context.push('/settings/blocked'),
                ),
              ],
            ),
            _gap(),
            TikumSettingsSection(
              label: 'About',
              children: [
                TikumSettingsRow(
                  icon: TikumIcons.help,
                  label: 'Help & feedback',
                  onTap: () => showTikumToast(
                    context,
                    'Write to support@tikum.app and we will get back to you',
                  ),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.shield,
                  label: 'Terms & privacy policy',
                  onTap: () => showTikumToast(
                    context,
                    'The full terms open on tikum.app',
                  ),
                ),
              ],
            ),
            _gap(),
            TikumSettingsRow(
              icon: TikumIcons.logout,
              label: 'Log out',
              trailing: TikumSettingsTrailing.none,
              onTap: _confirmLogOut,
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TikumTextButton(
                label: 'Delete account',
                icon: TikumIcons.trash,
                tone: TikumTone.alert,
                onPressed: _confirmDelete,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sheet with a title, RadioRows and Done / Cancel. Pops with the chosen
/// value on Done.
class _ChoiceSheet extends StatefulWidget {
  const _ChoiceSheet({
    required this.title,
    this.subtitle,
    required this.options,
    required this.current,
  });

  final String title;
  final String? subtitle;

  /// (value, label) pairs.
  final List<(String, String)> options;
  final String current;

  @override
  State<_ChoiceSheet> createState() => _ChoiceSheetState();
}

class _ChoiceSheetState extends State<_ChoiceSheet> {
  late String _value = widget.current;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.85),
      child: Material(
        color: TikumColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 28 + media.padding.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: TikumColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(widget.title, style: TikumText.title18Bold),
              if (widget.subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  widget.subtitle!,
                  style: TikumText.body13.copyWith(color: TikumColors.inkMuted),
                ),
              ],
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (value, label) in widget.options)
                        TikumRadioRow(
                          label: label,
                          selected: _value == value,
                          onTap: () => setState(() => _value = value),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TikumButton(
                label: 'Done',
                onPressed: () => Navigator.of(context).pop(_value),
              ),
              const SizedBox(height: 8),
              TikumButton(
                label: 'Cancel',
                variant: TikumButtonVariant.secondary,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
