import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/format.dart' show textScaleFor, textSizeLabel;
import '../../core/models/models.dart' show Area, Me;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/display_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/profile_widgets.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import 'push_settings_screen.dart' show pushSummary;

/// "system" follows the device, shown as "Same as device"; anything other
/// than light is Dark.
String _themeLabel(String theme) => switch (theme) {
  'light' => 'Light',
  'system' => 'Same as device',
  _ => 'Dark',
};

String _messagePermissionLabel(String value) => switch (value) {
  'friends' => 'Friends',
  'nobody' => 'Nobody',
  _ => 'Everyone',
};

String _friendsVisibilityLabel(String value) => switch (value) {
  'friends' => 'Friends',
  'nobody' => 'Only me',
  _ => 'Everyone',
};

String _lastSeenVisibilityLabel(String value) => switch (value) {
  'friends' => 'Friends',
  'nobody' => 'Nobody',
  _ => 'Everyone',
};

/// The last seen setting is reciprocal (me.md § Last seen).
const _lastSeenNote =
    "If you choose Nobody, you won't see others' last seen either";

/// Settings ('/settings', Figma 2e / 2i): account, push notifications (how
/// many are on; the toggles have their own page), display (text size,
/// theme, accent), privacy & safety, about, log out and delete account.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// Labels of the values picked here, by row, shown while they save. A
  /// refusal takes the label out again, so the row rolls back.
  final Map<String, String> _picked = {};

  SettingsActions get _actions => ref.read(settingsActionsProvider);

  /// Shows [label] on [row] at once and saves it with [action].
  Future<void> _save(
    String row,
    String label,
    Future<Object?> Function() action,
  ) async {
    setState(() => _picked[row] = label);
    try {
      await action();
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
    // A later pick on the same row owns it now.
    if (mounted && _picked[row] == label) {
      setState(() => _picked.remove(row));
    }
  }

  // ------------------------------------------------------------ sheets

  /// RadioRows; pops with the option tapped, or null when dismissed.
  Future<String?> _choose({
    required String title,
    String? subtitle,
    required List<(String, String)> options,
    required String current,
    Widget Function(String value)? preview,
    Widget Function(String value)? trailing,
  }) {
    return showTikumSheet<String>(
      context,
      builder: (_) => _ChoiceSheet(
        title: title,
        subtitle: subtitle,
        options: options,
        current: current,
        preview: preview,
        trailing: trailing,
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
            "Email support@tikum.app to change your email. We'll confirm "
            'the change with both addresses.',
            style: TikumText.body14.copyWith(
              color: sheetContext.colors.inkMuted,
            ),
          ),
          TikumButton(
            label: 'OK',
            variant: TikumButtonVariant.secondary,
            onPressed: () => Navigator.of(sheetContext).pop(),
          ),
        ],
      ),
    );
  }

  /// A map pin ('/settings/home-area'); its nearest area's kecamatan is saved.
  Future<void> _pickHomeArea(Me me) async {
    final area = await context.push<Area>('/settings/home-area');
    final picked = area?.districtCode;
    if (picked == null || picked == me.homeDistrict?.code || !mounted) return;
    await _save(
      'home',
      area!.nameWithCity,
      () => _actions.updateProfile(homeDistrictCode: picked),
    );
  }

  /// Kept on the device ([textSizeProvider]), not on the account.
  Future<void> _pickTextSize() async {
    final current = ref.read(textSizeProvider);
    final picked = await _choose(
      title: 'Text size',
      subtitle: 'Makes all text in the app smaller or larger',
      options: const [
        ('small', 'Small'),
        ('default', 'Default'),
        ('large', 'Large'),
        ('extra_large', 'Extra large'),
      ],
      current: current,
      trailing: (size) => _TextSizeSample(size),
    );
    if (picked == null || picked == current || !mounted) return;
    await ref.read(textSizeProvider.notifier).set(picked);
  }

  /// Kept on the device ([themeProvider]), not on the account.
  Future<void> _pickTheme() async {
    final current = ref.read(themeProvider);
    final picked = await _choose(
      title: 'Theme',
      subtitle: 'Light is easier to read in bright places',
      options: const [
        ('dark', 'Dark'),
        ('light', 'Light'),
        ('system', 'Same as device'),
      ],
      current: current,
      preview: (theme) => _ThemeThumbnail(theme),
    );
    if (picked == null || picked == current || !mounted) return;
    await spreadTheme(context, ref, picked);
  }

  /// Kept on the device ([accentProvider]), not on the account.
  Future<void> _pickAccent() async {
    final current = ref.read(accentProvider);
    final picked = await _choose(
      title: 'Accent colour',
      subtitle: 'Colours buttons and highlights across the app',
      options: [for (final a in TikumAccent.values) (a.name, a.label)],
      current: current.name,
      preview: (name) =>
          TikumAccentSwatch(accent: TikumAccent.values.byName(name), size: 24),
    );
    if (picked == null || picked == current.name || !mounted) return;
    await ref
        .read(accentProvider.notifier)
        .set(TikumAccent.values.byName(picked));
  }

  Future<void> _pickMessagePermission(Me me) async {
    final picked = await _choose(
      title: 'Who can message me',
      subtitle: "People you block can't message you",
      options: const [
        ('everyone', 'Everyone'),
        ('friends', 'Friends'),
        ('nobody', 'Nobody'),
      ],
      current: me.messagePermission,
    );
    if (picked == null || picked == me.messagePermission || !mounted) return;
    await _save(
      'message',
      _messagePermissionLabel(picked),
      () => _actions.updateProfile(messagePermission: picked),
    );
  }

  Future<void> _pickFriendsVisibility(Me me) async {
    final picked = await _choose(
      title: 'Who can see my friends',
      subtitle: 'Everyone still sees your friend count and mutual friends',
      options: const [
        ('everyone', 'Everyone'),
        ('friends', 'Friends'),
        ('nobody', 'Only me'),
      ],
      current: me.friendsVisibility,
    );
    if (picked == null || picked == me.friendsVisibility || !mounted) return;
    await _save(
      'friends',
      _friendsVisibilityLabel(picked),
      () => _actions.updateProfile(friendsVisibility: picked),
    );
  }

  /// Who sees my online / last seen in a direct chat's header (me.md §
  /// Last seen).
  Future<void> _pickLastSeenVisibility(Me me) async {
    final picked = await _choose(
      title: 'Who can see my last seen',
      subtitle: _lastSeenNote,
      options: const [
        ('everyone', 'Everyone'),
        ('friends', 'Friends'),
        ('nobody', 'Nobody'),
      ],
      current: me.lastSeenVisibility,
    );
    if (picked == null || picked == me.lastSeenVisibility || !mounted) return;
    await _save(
      'last-seen',
      _lastSeenVisibilityLabel(picked),
      () => _actions.updateProfile(lastSeenVisibility: picked),
    );
  }

  // ------------------------------------------------------------ account

  Future<void> _signOut() async {
    await ref.read(authProvider.notifier).signOut();
    if (mounted) context.go('/login');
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
            "You'll lose your profile and friends, and we'll cancel the "
            "sessions you host. Your messages stay. You can't undo this.",
        cancelLabel: 'Keep account',
        confirmLabel: 'Delete account',
        // It can't be undone, so one tap isn't enough.
        holdLabel: 'Hold to delete',
        onConfirm: () async {
          Navigator.of(dialogContext).pop();
          // Read before the await: Settings may be gone when it answers.
          final auth = ref.read(authProvider.notifier);
          try {
            await _actions.deleteAccount();
          } on TikumApiException catch (e) {
            if (mounted) showTikumToast(context, e.message);
            return;
          }
          await auth.signOut();
          if (mounted) context.go('/login');
        },
      ),
    );
  }

  // ------------------------------------------------------------ build

  Widget _gap() => const SizedBox(height: TikumSpace.xl);

  @override
  Widget build(BuildContext context) {
    final meAsync = ref.watch(meProvider);
    final me = meAsync.value;
    final settings = ref.watch(notificationSettingsProvider).value;
    final blocked = ref.watch(blockedUsersProvider).value;
    final theme = ref.watch(themeProvider);
    final textSize = ref.watch(textSizeProvider);
    final accent = ref.watch(accentProvider);

    final logOut = TikumSettingsRow(
      icon: TikumIcons.logout,
      label: 'Log out',
      trailing: TikumSettingsTrailing.none,
      onTap: _confirmLogOut,
    );

    if (me == null) {
      return Scaffold(
        appBar: TikumPageHeader(title: 'Settings'),
        body: meAsync.hasError
            ? ListView(
                padding: TikumInsets.page,
                children: [
                  TikumLoadError(
                    title: "Couldn't load your profile",
                    onRetry: () => ref.invalidate(meProvider),
                    retrying: meAsync.isLoading,
                    centered: false,
                  ),
                  logOut,
                ],
              )
            : SingleChildScrollView(
                padding: TikumInsets.page.copyWith(top: TikumSpace.xl),
                physics: const NeverScrollableScrollPhysics(),
                child: const TikumSettingsSkeleton(),
              ),
      );
    }

    return Scaffold(
      appBar: const TikumPageHeader(title: 'Settings'),
      body: SingleChildScrollView(
        padding: TikumInsets.page.copyWith(top: 0),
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
                  description:
                      'We use your home area for distances when '
                      'location is off',
                  value: _picked['home'] ?? me.homeDistrict?.nameWithCity,
                  onTap: () => _pickHomeArea(me),
                ),
              ],
            ),
            _gap(),
            TikumSettingsRow(
              icon: TikumIcons.bell,
              label: 'Push notifications',
              value: settings == null ? null : pushSummary(settings),
              onTap: () => context.push('/settings/push'),
            ),
            TikumSettingsSection(
              label: 'Display',
              children: [
                TikumSettingsRow(
                  icon: TikumIcons.textSize,
                  label: 'Text size',
                  value: textSizeLabel(textSize),
                  onTap: _pickTextSize,
                ),
                TikumSettingsRow(
                  icon: TikumIcons.theme,
                  label: 'Theme',
                  value: _themeLabel(theme),
                  onTap: _pickTheme,
                ),
                TikumSettingsRow(
                  icon: TikumIcons.palette,
                  label: 'Accent colour',
                  value: accent.label,
                  onTap: _pickAccent,
                ),
              ],
            ),
            TikumSettingsSection(
              label: 'Privacy & safety',
              children: [
                TikumSettingsRow(
                  icon: TikumIcons.chat,
                  label: 'Who can message me',
                  value:
                      _picked['message'] ??
                      _messagePermissionLabel(me.messagePermission),
                  onTap: () => _pickMessagePermission(me),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.users,
                  label: 'Who can see my friends',
                  value:
                      _picked['friends'] ??
                      _friendsVisibilityLabel(me.friendsVisibility),
                  onTap: () => _pickFriendsVisibility(me),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.clock,
                  label: 'Who can see my last seen',
                  description: _lastSeenNote,
                  value:
                      _picked['last-seen'] ??
                      _lastSeenVisibilityLabel(me.lastSeenVisibility),
                  onTap: () => _pickLastSeenVisibility(me),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.ban,
                  label: 'Blocked people',
                  value: blocked == null ? null : '${blocked.length}',
                  onTap: () => context.push('/settings/blocked'),
                ),
              ],
            ),
            TikumSettingsSection(
              label: 'About',
              children: [
                TikumSettingsRow(
                  icon: TikumIcons.help,
                  label: 'Help & feedback',
                  onTap: () => context.push('/settings/help'),
                ),
                TikumSettingsRow(
                  icon: TikumIcons.shield,
                  label: 'Terms & privacy policy',
                  onTap: () => context.push('/settings/terms'),
                ),
              ],
            ),
            _gap(),
            logOut,
            const SizedBox(height: TikumSpace.xl),
            Semantics(
              header: true,
              child: Text(
                'Danger zone',
                style: TikumText.body15Medium.copyWith(
                  color: context.colors.alertText,
                ),
              ),
            ),
            const SizedBox(height: TikumSpace.sm),
            Semantics(
              button: true,
              excludeSemantics: true,
              label: 'Delete account',
              hint: _deleteHint,
              onTap: _confirmDelete,
              child: InkWell(
                onTap: _confirmDelete,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(TikumSpace.lg),
                  decoration: BoxDecoration(
                    border: Border.all(color: context.colors.alertText),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      TikumIcon(
                        TikumIcons.trash,
                        size: 22,
                        color: context.colors.alertText,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Delete account',
                              style: TikumText.body15Medium.copyWith(
                                color: context.colors.alertText,
                              ),
                            ),
                            Text(
                              _deleteHint,
                              style: TikumText.body13.copyWith(
                                color: context.colors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A theme's preview in the Theme sheet, outlined so a screen in the
/// sheet's own colour still shows.
class _ThemeThumbnail extends StatelessWidget {
  const _ThemeThumbnail(this.theme);

  final String theme;

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 30,
    clipBehavior: Clip.antiAlias,
    foregroundDecoration: BoxDecoration(
      border: Border.all(color: context.colors.borderStrong),
      borderRadius: BorderRadius.circular(6),
    ),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(6)),
    child: TikumThemePreview(theme: theme, small: true),
  );
}

/// "Aa" in a text size, in the Text size sheet: as large as it gets with
/// that size on, whichever one is on now.
class _TextSizeSample extends ConsumerWidget {
  const _TextSizeSample(this.textSize);

  final String textSize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The scaler has the current size in it (TikumTextScale): without it,
    // what's left is the phone's own font size.
    final phone =
        MediaQuery.textScalerOf(context).scale(14) /
        14 /
        ref.watch(textScaleProvider);
    return Text(
      'Aa',
      textScaler: TextScaler.linear(phone * textScaleFor(textSize)),
      // No line spacing, so the larger samples don't make their rows taller.
      style: TikumText.body14.copyWith(fontSize: 18, height: 1),
    );
  }
}

/// Sheet with a title and RadioRows. Tapping an option pops with it, so
/// it's saved at once; a swipe down or a tap outside keeps the current one.
class _ChoiceSheet extends StatelessWidget {
  const _ChoiceSheet({
    required this.title,
    this.subtitle,
    required this.options,
    required this.current,
    this.preview,
    this.trailing,
  });

  final String title;
  final String? subtitle;

  /// (value, label) pairs.
  final List<(String, String)> options;
  final String current;

  /// What an option looks like, by its value: before its label, or at the
  /// right edge.
  final Widget Function(String value)? preview;
  final Widget Function(String value)? trailing;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.85),
      child: Material(
        color: context.colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: TikumInsets.page.copyWith(
            bottom: TikumInsets.bottomGutter(context),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const TikumSheetHandle(),
              const SizedBox(height: TikumSpace.sm),
              Text(title, style: TikumText.title18Bold),
              if (subtitle != null) ...[
                const SizedBox(height: TikumSpace.xs),
                Text(
                  subtitle!,
                  style: TikumText.body13.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
              ],
              const SizedBox(height: TikumSpace.sm),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (value, label) in options)
                        TikumRadioRow(
                          label: label,
                          selected: current == value,
                          preview: preview?.call(value),
                          trailing: trailing?.call(value),
                          onTap: () => Navigator.of(context).pop(value),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _deleteHint = 'Removes your profile and friends for good';
