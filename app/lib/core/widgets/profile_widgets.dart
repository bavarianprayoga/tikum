import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'buttons.dart';
import 'icon.dart';
import 'inputs.dart';
import 'labels.dart';
import 'rows.dart';
import 'ticket.dart';

const _cardRadius = BorderRadius.all(Radius.circular(14));

/// Rounded Surface card (radius 14, no shadow); InkWell when [onTap] is set.
class _CardShell extends StatelessWidget {
  const _CardShell({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surface,
      borderRadius: _cardRadius,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? child
          : InkWell(borderRadius: _cardRadius, onTap: onTap, child: child),
    );
  }
}

/// 8px Accent dot marking an unread item.
class _UnreadDot extends StatelessWidget {
  const _UnreadDot();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Unread',
      child: Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: TikumColors.accent,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// Title (fills, one line) + time (RM Regular 11 Ink muted) + unread dot.
class _TitleRow extends StatelessWidget {
  const _TitleRow({
    required this.title,
    required this.time,
    required this.unread,
    required this.titleStyle,
  });

  final String title;
  final String time;
  final bool unread;
  final TextStyle titleStyle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          time,
          maxLines: 1,
          style: TikumText.mono11.copyWith(color: context.colors.inkMuted),
        ),
        if (unread) ...[const SizedBox(width: 6), const _UnreadDot()],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Notification card
// ---------------------------------------------------------------------------

enum _NotificationKind { session, system, friend }

/// Notification list item. Three looks:
/// - [TikumNotificationCard.session]: category-colour date stub + perforation.
/// - [TikumNotificationCard.system]: 44px Surface muted circle with an icon.
/// - [TikumNotificationCard.friend]: 44px avatar; Decline / Accept buttons
///   appear only for the callbacks that are given.
class TikumNotificationCard extends StatelessWidget {
  const TikumNotificationCard.session({
    super.key,
    required String this.day,
    required String this.month,
    required Color this.categoryColor,
    required this.title,
    required this.time,
    required this.message,
    this.unread = false,
    this.onTap,
  }) : _kind = _NotificationKind.session,
       icon = null,
       initials = null,
       avatarColor = null,
       detail = null,
       onDecline = null,
       onAccept = null;

  const TikumNotificationCard.system({
    super.key,
    required TikumIcons this.icon,
    required this.title,
    required this.time,
    required this.message,
    this.unread = false,
    this.onTap,
  }) : _kind = _NotificationKind.system,
       day = null,
       month = null,
       categoryColor = null,
       initials = null,
       avatarColor = null,
       detail = null,
       onDecline = null,
       onAccept = null;

  /// [detail] is an optional second muted line, e.g.
  /// "Met at Board Game Night · 1 mutual friend".
  const TikumNotificationCard.friend({
    super.key,
    required String this.initials,
    required Color this.avatarColor,
    required this.title,
    required this.time,
    required this.message,
    this.detail,
    this.unread = false,
    this.onDecline,
    this.onAccept,
    this.onTap,
  }) : _kind = _NotificationKind.friend,
       day = null,
       month = null,
       categoryColor = null,
       icon = null;

  final _NotificationKind _kind;

  // Session
  final String? day;
  final String? month;
  final Color? categoryColor;

  // System
  final TikumIcons? icon;

  // Friend
  final String? initials;
  final Color? avatarColor;
  final String? detail;
  final VoidCallback? onDecline;
  final VoidCallback? onAccept;

  // Shared
  final String title;
  final String time;
  final String message;
  final bool unread;
  final VoidCallback? onTap;

  static const _titleStyle = TikumText.title16;

  Widget _message(BuildContext context) => Text(
    message,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: TikumText.body14.copyWith(color: context.colors.inkMuted),
  );

  Widget _session(BuildContext context) {
    final dayStyle = TikumText.tag12.copyWith(
      fontSize: 24,
      letterSpacing: 0,
      height: 1.1,
      color: TikumColors.onColor,
    );
    final monthStyle = TikumText.tag12.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: TikumColors.onColor,
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 56,
            color: categoryColor,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(day!, maxLines: 1, style: dayStyle),
                Text(month!, maxLines: 1, style: monthStyle),
              ],
            ),
          ),
          const TikumPerforation(vertical: true),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 12, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  _TitleRow(
                    title: title,
                    time: time,
                    unread: unread,
                    titleStyle: _titleStyle,
                  ),
                  _message(context),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _leading(BuildContext context) {
    if (_kind == _NotificationKind.friend) {
      return TikumAvatar(initials!, size: 44, color: avatarColor);
    }
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.colors.surfaceMuted,
        shape: BoxShape.circle,
      ),
      child: TikumIcon(icon!, size: 16),
    );
  }

  Widget _iconOrAvatar(BuildContext context) {
    final decline = onDecline;
    final accept = onAccept;
    final hasActions =
        _kind == _NotificationKind.friend &&
        (decline != null || accept != null);

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _leading(context),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                _TitleRow(
                  title: title,
                  time: time,
                  unread: unread,
                  titleStyle: _titleStyle,
                ),
                _message(context),
                if (detail != null)
                  Text(
                    detail!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TikumText.body12.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
                if (hasActions)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      spacing: 8,
                      children: [
                        if (decline != null)
                          Expanded(
                            child: TikumButton(
                              label: 'Decline',
                              variant: TikumButtonVariant.secondary,
                              size: TikumButtonSize.small,
                              onPressed: decline,
                            ),
                          ),
                        if (accept != null)
                          Expanded(
                            child: TikumButton(
                              label: 'Accept',
                              size: TikumButtonSize.small,
                              onPressed: accept,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = _kind == _NotificationKind.session
        ? _session(context)
        : _iconOrAvatar(context);
    return Semantics(
      container: true,
      button: onTap != null,
      child: _CardShell(onTap: onTap, child: body),
    );
  }
}

// ---------------------------------------------------------------------------
// Action card ("Needs your action")
// ---------------------------------------------------------------------------

/// Session notification that needs a decision: 39px category stub, body
/// (title, message, location, fee + slots, optional note), perforation and
/// a Secondary + Primary button row.
class TikumActionCard extends StatelessWidget {
  const TikumActionCard({
    super.key,
    required this.categoryName,
    required this.categoryColor,
    required this.whenLabel,
    required this.title,
    required this.time,
    this.unread = false,
    required this.message,
    required this.locationLine,
    required this.feeLabel,
    required this.filled,
    required this.max,
    this.minLabel,
    this.note,
    required this.secondaryLabel,
    required this.onSecondary,
    required this.primaryLabel,
    required this.onPrimary,
    this.onTap,
  });

  final String categoryName;
  final Color categoryColor;
  final String whenLabel;
  final String title;
  final String time;
  final bool unread;
  final String message;
  final String locationLine;
  final String feeLabel;
  final int filled;
  final int max;

  /// Shown after the slot count, e.g. "min 4".
  final String? minLabel;

  /// Optional line with a clock icon, e.g. "Invitation valid until ...".
  final String? note;
  final String secondaryLabel;
  final VoidCallback? onSecondary;
  final String primaryLabel;
  final VoidCallback? onPrimary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final categoryStyle = TikumText.tag12.copyWith(
      fontSize: 14,
      letterSpacing: 14 * 0.06,
      color: TikumColors.onColor,
    );
    final whenStyle = TikumText.tag12.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: TikumColors.onColor,
    );

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 39,
          color: categoryColor,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  categoryName.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: categoryStyle,
                ),
              ),
              const SizedBox(width: 8),
              Text(whenLabel, maxLines: 1, style: whenStyle),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              _TitleRow(
                title: title,
                time: time,
                unread: unread,
                titleStyle: TikumText.title16.copyWith(fontSize: 17),
              ),
              Text(message, style: TikumText.body14),
              Row(
                children: [
                  const TikumIcon(TikumIcons.pin, size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      locationLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TikumText.body13,
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Opacity(
                        opacity: 0.7,
                        child: TikumIcon(TikumIcons.coins, size: 14),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        feeLabel,
                        maxLines: 1,
                        style: TikumText.body13Medium,
                      ),
                    ],
                  ),
                  const SizedBox(width: 16),
                  Flexible(
                    child: TikumSlotMeter(
                      filled: filled,
                      max: max,
                      minLabel: minLabel,
                    ),
                  ),
                ],
              ),
              if (note != null)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: TikumIcon(
                        TikumIcons.clock,
                        size: 14,
                        color: context.colors.inkMuted,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        note!,
                        style: TikumText.body12.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        const TikumPerforation(),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
          child: Row(
            spacing: 10,
            children: [
              Expanded(
                child: TikumButton(
                  label: secondaryLabel,
                  variant: TikumButtonVariant.secondary,
                  size: TikumButtonSize.medium,
                  onPressed: onSecondary,
                ),
              ),
              Expanded(
                child: TikumButton(
                  label: primaryLabel,
                  size: TikumButtonSize.medium,
                  onPressed: onPrimary,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Semantics(
      container: true,
      button: onTap != null,
      child: _CardShell(onTap: onTap, child: content),
    );
  }
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

/// What sits at the right end of a [TikumSettingsRow].
enum TikumSettingsTrailing { chevron, toggle, none }

/// Settings line: 20px icon + label (+ optional description) + trailing.
/// - chevron: optional [value] text + chevron-right; tap calls [onTap].
/// - toggle: TikumToggle showing [toggleValue]; tapping the row calls
///   [onChanged] with the flipped value.
/// - none: tap calls [onTap].
/// [tone] alert paints the icon and label in Alert (destructive rows).
class TikumSettingsRow extends StatelessWidget {
  const TikumSettingsRow({
    super.key,
    required this.icon,
    required this.label,
    this.description,
    this.trailing = TikumSettingsTrailing.chevron,
    this.value,
    this.toggleValue = false,
    this.onChanged,
    this.onTap,
    this.tone = TikumTone.neutral,
  });

  final TikumIcons icon;
  final String label;
  final String? description;
  final TikumSettingsTrailing trailing;

  /// Muted text before the chevron, e.g. "English".
  final String? value;
  final bool toggleValue;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onTap;
  final TikumTone tone;

  @override
  Widget build(BuildContext context) {
    final color = tone == TikumTone.alert
        ? TikumColors.alert
        : context.colors.ink;
    final isToggle = trailing == TikumSettingsTrailing.toggle;
    final handler = onChanged;
    final VoidCallback? tap = isToggle
        ? (handler == null ? null : () => handler(!toggleValue))
        : onTap;

    final Widget? trailingWidget = switch (trailing) {
      TikumSettingsTrailing.chevron => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                value!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TikumText.body13.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
          TikumIcon(
            TikumIcons.chevronRight,
            size: 18,
            color: context.colors.inkMuted,
          ),
        ],
      ),
      TikumSettingsTrailing.toggle => TikumToggle(
        value: toggleValue,
        onChanged: onChanged,
      ),
      TikumSettingsTrailing.none => null,
    };

    final row = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: tap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.colors.border)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(
                children: [
                  TikumIcon(icon, size: 20, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 1,
                      children: [
                        Text(
                          label,
                          style: TikumText.body15Medium.copyWith(color: color),
                        ),
                        if (description != null)
                          Text(
                            description!,
                            style: TikumText.body11.copyWith(
                              color: context.colors.inkMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (trailingWidget != null) ...[
                    const SizedBox(width: 12),
                    trailingWidget,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (isToggle) {
      return Semantics(
        toggled: toggleValue,
        enabled: tap != null,
        label: label,
        hint: description,
        onTap: tap,
        excludeSemantics: true,
        child: row,
      );
    }
    return Semantics(
      button: tap != null,
      enabled: tap != null,
      label: label,
      value: value,
      hint: description,
      onTap: tap,
      excludeSemantics: true,
      child: row,
    );
  }
}

/// Small muted section label (PJS Medium 12 Ink muted) followed by its rows.
/// The push notification toggles of Settings and onboarding's
/// Notifications step: (type, icon, label, description).
const List<(String, TikumIcons, String, String?)> pushNotificationRows = [
  (
    'session_updates',
    TikumIcons.ticket,
    'Session updates',
    'Approvals, changes, price changes, cancellations',
  ),
  (
    'reminders',
    TikumIcons.clock,
    'Reminders',
    'Before sessions start and after the ones you host',
  ),
  ('messages', TikumIcons.chat, 'Messages', null),
  ('invitations', TikumIcons.userPlus, 'Invitations & friend requests', null),
  (
    'recommendations',
    TikumIcons.star,
    'Recommendations',
    'New sessions matching your interests',
  ),
];

class TikumSettingsSection extends StatelessWidget {
  const TikumSettingsSection({
    super.key,
    required this.label,
    required this.children,
  });

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            label,
            style: TikumText.body12Medium.copyWith(
              color: context.colors.inkMuted,
            ),
          ),
        ),
        const SizedBox(height: 4),
        ...children,
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Profile pass (own profile)
// ---------------------------------------------------------------------------

/// Own-profile card: 72px avatar + name + username, "Edit profile" pill,
/// perforation and a row of plain stats split by vertical dividers.
/// [stats] are (value, label) pairs, e.g. ("24 of 24", "attended").
class TikumProfilePass extends StatelessWidget {
  const TikumProfilePass({
    super.key,
    required this.initials,
    required this.name,
    required this.username,
    required this.onEditProfile,
    required this.stats,
    this.onStatTap,
  });

  final String initials;
  final String name;
  final String username;
  final VoidCallback? onEditProfile;
  final List<(String, String)> stats;
  final ValueChanged<int>? onStatTap;

  Widget _stat(int index, String value, String label) {
    final handler = onStatTap;
    final VoidCallback? tap = handler == null ? null : () => handler(index);
    return Expanded(
      child: Semantics(
        button: tap != null,
        label: '$value $label',
        onTap: tap,
        excludeSemantics: true,
        child: InkWell(
          onTap: tap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Center(
              child: TikumStat(value: value, label: label),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surface,
      borderRadius: _cardRadius,
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Row(
                  children: [
                    TikumAvatar(initials, size: 72, isSelf: true),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TikumText.title20,
                          ),
                          Text(
                            username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TikumText.body14.copyWith(
                              color: context.colors.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Semantics(
                  button: true,
                  enabled: onEditProfile != null,
                  child: Material(
                    color: context.colors.surfaceMuted,
                    borderRadius: BorderRadius.circular(24),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onEditProfile,
                      child: const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                          'Edit profile',
                          textAlign: TextAlign.center,
                          style: TikumText.body15Medium,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const TikumPerforation(),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
            child: Row(
              children: [
                for (final (i, (value, label)) in stats.indexed) ...[
                  if (i > 0) const TikumDivider(vertical: true),
                  _stat(i, value, label),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
