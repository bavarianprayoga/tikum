import 'dart:async' show FutureOr;

import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../motion.dart';
import '../theme.dart';
import 'buttons.dart';
import 'icon.dart';
import 'metadata.dart';
import 'inputs.dart';
import 'labels.dart';
import 'motion_widgets.dart';
import 'rows.dart';
import 'ticket.dart';

const _cardRadius = BorderRadius.all(Radius.circular(14));

// ---------------------------------------------------------------------------
// Answer buttons (friend request Decline / Accept)
// ---------------------------------------------------------------------------

/// A Decline or Accept action. Return false (or a Future of false) when it
/// failed: the buttons come back. Anything else counts as success.
typedef TikumAnswerCallback = FutureOr<void> Function();

/// Decline / Accept for a friend request. The tapped button shows a
/// spinner while its action runs; on success the buttons turn into
/// "Friends ✓" (accent, with [TikumHaptics.success]) or "Declined ×"
/// (outline). The list then folds the
/// row away after [confirmHold]; with [foldAfterAnswer] this widget folds
/// itself instead (a notification card, which stays in the list).
class TikumAnswerButtons extends StatefulWidget {
  const TikumAnswerButtons({
    super.key,
    required this.onDecline,
    required this.onAccept,
    this.fill = false,
    this.foldAfterAnswer = false,
    this.padding = EdgeInsets.zero,
  });

  final TikumAnswerCallback? onDecline;
  final TikumAnswerCallback? onAccept;

  /// The buttons share the row's width (a card); otherwise they keep their
  /// size (a person row's trailing slot).
  final bool fill;

  /// Folds away [confirmHold] after an answer, and when both callbacks go
  /// away unanswered.
  final bool foldAfterAnswer;

  /// Around the buttons, inside the fold.
  final EdgeInsetsGeometry padding;

  /// How long "Friends ✓" / "Declined ×" shows before the row folds.
  static const confirmHold = Duration(milliseconds: 400);

  @override
  State<TikumAnswerButtons> createState() => _TikumAnswerButtonsState();
}

enum _Answer { accepted, declined }

class _TikumAnswerButtonsState extends State<TikumAnswerButtons>
    with SingleTickerProviderStateMixin {
  /// The button whose action is running.
  _Answer? _busy;
  _Answer? _answer;
  bool _folded = false;

  // An AnimationController rather than a Timer, so the hold keeps frames
  // coming (tests settle) and stops with the widget. A clock, not a motion:
  // with the phone's animations off it still takes its 400 ms.
  late final AnimationController _hold =
      AnimationController(
        vsync: this,
        duration: TikumAnswerButtons.confirmHold,
        animationBehavior: AnimationBehavior.preserve,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _folded = true);
        }
      });

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  Future<void> _run(_Answer which, TikumAnswerCallback action) async {
    if (_busy != null || _answer != null) return;
    setState(() => _busy = which);
    var ok = true;
    try {
      final result = action();
      if (result is Future<bool>) {
        ok = await result;
      } else if (result is Future<void>) {
        await result;
      }
    } catch (_) {
      if (mounted) setState(() => _busy = null);
      rethrow;
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (ok) _answer = which;
    });
    if (ok && which == _Answer.accepted) TikumHaptics.success();
    if (ok && widget.foldAfterAnswer) _hold.forward();
  }

  Widget _button(_Answer which) {
    final accept = which == _Answer.accepted;
    final action = accept ? widget.onAccept : widget.onDecline;
    final button = TikumButton(
      label: accept ? 'Accept' : 'Decline',
      variant: accept
          ? TikumButtonVariant.primary
          : TikumButtonVariant.secondaryDestructive,
      size: TikumButtonSize.small,
      expand: widget.fill,
      busy: _busy == which,
      onPressed: action == null ? null : () => _run(which, action),
    );
    if (widget.fill) return Expanded(child: button);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: tikumSlotWidth(context, 90)),
      child: button,
    );
  }

  @override
  Widget build(BuildContext context) {
    final answer = _answer;
    final Widget content;
    if (answer != null) {
      content = _AnswerPill(
        key: ValueKey(answer),
        accepted: answer == _Answer.accepted,
      );
    } else {
      content = Row(
        key: const ValueKey('buttons'),
        mainAxisSize: widget.fill ? MainAxisSize.max : MainAxisSize.min,
        spacing: 8,
        children: [
          if (widget.onDecline != null) _button(_Answer.declined),
          if (widget.onAccept != null) _button(_Answer.accepted),
        ],
      );
    }
    final alignment = widget.fill
        ? AlignmentDirectional.centerStart
        : AlignmentDirectional.centerEnd;
    final switcher = Padding(
      padding: widget.padding,
      child: AnimatedSwitcher(
        duration: TikumMotion.fadeOf(context, TikumMotion.short),
        reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
        layoutBuilder: (current, previous) =>
            Stack(alignment: alignment, children: [...previous, ?current]),
        child: content,
      ),
    );
    if (!widget.foldAfterAnswer) return switcher;
    final hasActions = widget.onDecline != null || widget.onAccept != null;
    return TikumCollapsible(
      collapsed: _folded || (answer == null && !hasActions),
      child: switcher,
    );
  }
}

/// The two buttons of a card that asks for an answer. The tapped one works at
/// once; when its action succeeds, what was answered (its entry in [answers])
/// takes the buttons' place until the list drops the card. A null answer
/// leaves the buttons as they are (they opened a dialog or another screen).
class TikumAnswerSwitch extends StatefulWidget {
  const TikumAnswerSwitch({
    super.key,
    required this.answers,
    required this.buttons,
  });

  final List<String?> answers;

  /// Builds the buttons. `busy` is the index of the one that is working, and
  /// `press` wraps an action for button `index`.
  final Widget Function(
    BuildContext context,
    int? busy,
    VoidCallback? Function(int index, TikumAnswerCallback? action) press,
  )
  buttons;

  @override
  State<TikumAnswerSwitch> createState() => _TikumAnswerSwitchState();
}

class _TikumAnswerSwitchState extends State<TikumAnswerSwitch> {
  int? _busy;
  int? _answer;

  VoidCallback? _press(int index, TikumAnswerCallback? action) {
    if (action == null || (_busy != null && _busy != index)) return null;
    return () => _run(index, action);
  }

  Future<void> _run(int index, TikumAnswerCallback action) async {
    if (_busy != null || _answer != null) return;
    final result = action();
    if (result is! Future) return;
    setState(() => _busy = index);
    Object? ok = false;
    try {
      ok = await result;
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          if (ok == true && widget.answers[index] != null) _answer = index;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final answer = _answer;
    return AnimatedSwitcher(
      duration: TikumMotion.fadeOf(context, TikumMotion.short),
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        children: [
          // The buttons keep the card's height while the answer shows.
          ...previous,
          ?current,
        ],
      ),
      child: answer == null
          ? KeyedSubtree(
              key: const ValueKey('buttons'),
              child: widget.buttons(context, _busy, _press),
            )
          : Semantics(
              key: ValueKey(answer),
              liveRegion: true,
              child: SizedBox(
                height: 44,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 8,
                  children: [
                    TikumIcon(
                      answer == 1 ? TikumIcons.check : TikumIcons.x,
                      size: 18,
                    ),
                    Flexible(
                      child: Text(
                        widget.answers[answer]!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body15Medium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// "Friends ✓" (accent fill) or "Declined ×" (outline), announced when it
/// appears.
class _AnswerPill extends StatelessWidget {
  const _AnswerPill({super.key, required this.accepted});

  final bool accepted;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = accepted ? colors.onAccent : colors.inkMuted;
    final label = accepted ? 'Friends' : 'Declined';
    return Semantics(
      liveRegion: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: accepted ? context.colors.accent : null,
          borderRadius: BorderRadius.circular(16),
          border: accepted ? null : Border.all(color: colors.borderStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Text(
              label,
              maxLines: 1,
              style: TikumText.body13Medium.copyWith(
                color: color,
                height: 16 / 13,
              ),
            ),
            TikumIcon(
              accepted ? TikumIcons.check : TikumIcons.x,
              size: 14,
              color: color,
            ),
          ],
        ),
      ),
    );
  }
}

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
        decoration: BoxDecoration(
          color: context.colors.accent,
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
    this.faded = false,
    this.onTap,
  }) : _kind = _NotificationKind.session,
       icon = null,
       initials = null,
       avatarColor = null,
       photoUrl = null,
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
    this.faded = false,
    this.onTap,
  }) : _kind = _NotificationKind.system,
       day = null,
       month = null,
       categoryColor = null,
       initials = null,
       avatarColor = null,
       photoUrl = null,
       detail = null,
       onDecline = null,
       onAccept = null;

  /// [detail] is an optional second muted line, e.g.
  /// "Met at Board Game Night · 1 mutual friend".
  const TikumNotificationCard.friend({
    super.key,
    required String this.initials,
    required Color this.avatarColor,
    this.photoUrl,
    required this.title,
    required this.time,
    required this.message,
    this.detail,
    this.unread = false,
    this.faded = false,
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
  final String? photoUrl;
  final String? detail;
  final TikumAnswerCallback? onDecline;
  final TikumAnswerCallback? onAccept;

  // Shared
  final String title;
  final String time;
  final String message;
  final bool unread;

  /// Steps back behind the new ones: a muted title and message, and a paler
  /// date stub.
  final bool faded;
  final VoidCallback? onTap;

  TextStyle _titleStyle(BuildContext context) => faded
      ? TikumText.title16.copyWith(
          fontWeight: FontWeight.w500,
          color: context.colors.inkMuted,
        )
      : TikumText.title16;

  Widget _message(BuildContext context) => Text(
    message,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: TikumText.body14.copyWith(
      color: faded ? context.colors.inkMuted : context.colors.ink,
    ),
  );

  Widget _session(BuildContext context) {
    final colors = context.colors;
    // The pale stub of light mode needs dark text.
    final onStub = faded ? colors.ink : TikumColors.onColor;
    final dayStyle = TikumText.tag12.copyWith(
      fontSize: 24,
      letterSpacing: 0,
      height: 1.1,
      color: onStub,
    );
    final monthStyle = TikumText.tag12.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: onStub,
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 56,
            color: faded
                ? Color.lerp(colors.surface, categoryColor, .55)
                : categoryColor,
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
                spacing: TikumSpace.xs,
                children: [
                  _TitleRow(
                    title: title,
                    time: time,
                    unread: unread,
                    titleStyle: _titleStyle(context),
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
      return TikumAvatar(
        initials!,
        size: 44,
        color: avatarColor,
        photoUrl: photoUrl,
      );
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
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: TikumSpace.xs,
                  children: [
                    _TitleRow(
                      title: title,
                      time: time,
                      unread: unread,
                      titleStyle: _titleStyle(context),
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
                  ],
                ),
                // Always built for a friend card, so an answer survives the
                // refetch that drops the buttons: it shows, then folds.
                if (_kind == _NotificationKind.friend)
                  TikumAnswerButtons(
                    onDecline: onDecline,
                    onAccept: onAccept,
                    fill: true,
                    foldAfterAnswer: true,
                    padding: const EdgeInsets.only(top: TikumSpace.sm),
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
// Action card ("Waiting for you")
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
    this.distance,
    required this.feeLabel,
    required this.filled,
    required this.max,
    this.minLabel,
    this.note,
    required this.secondaryLabel,
    required this.onSecondary,
    this.secondaryAnswer,
    required this.primaryLabel,
    required this.onPrimary,
    this.primaryAnswer,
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
  final String? distance;
  final String feeLabel;
  final int filled;
  final int max;

  /// Shown after the slot count, e.g. "min 4".
  final String? minLabel;

  /// Optional line with a clock icon, e.g. "Invitation valid until ...".
  final String? note;
  final String secondaryLabel;
  final TikumAnswerCallback? onSecondary;
  final String primaryLabel;
  final TikumAnswerCallback? onPrimary;

  /// What the card says once the button's action succeeded, e.g.
  /// "Approved" ([TikumAnswerSwitch]).
  final String? secondaryAnswer, primaryAnswer;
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
          // Taller with large text.
          constraints: const BoxConstraints(minHeight: 39),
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
            spacing: TikumSpace.sm,
            children: [
              _TitleRow(
                title: title,
                time: time,
                unread: unread,
                titleStyle: TikumText.title16.copyWith(fontSize: 17),
              ),
              Text(message, style: TikumText.body14),
              TikumMetaRow(
                TikumIcons.pin,
                Text(locationLine, style: TikumText.body13),
              ),
              if (distance case final km?)
                TikumMetaRow(
                  TikumIcons.locate,
                  Text(km, style: TikumText.body13),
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
          child: TikumAnswerSwitch(
            answers: [secondaryAnswer, primaryAnswer],
            buttons: (context, busy, press) => Row(
              spacing: 10,
              children: [
                Expanded(
                  child: TikumButton(
                    label: secondaryLabel,
                    variant: TikumButtonVariant.secondaryDestructive,
                    size: TikumButtonSize.medium,
                    busy: busy == 0,
                    onPressed: press(0, onSecondary),
                  ),
                ),
                Expanded(
                  child: TikumButton(
                    label: primaryLabel,
                    size: TikumButtonSize.medium,
                    busy: busy == 1,
                    onPressed: press(1, onPrimary),
                  ),
                ),
              ],
            ),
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
/// [tone] alert paints the icon and label in alertText (destructive rows).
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
        ? context.colors.alertText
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
              child: TikumValueSwitcher(
                value: value,
                alignment: AlignmentDirectional.centerEnd,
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
              padding: const EdgeInsets.symmetric(vertical: TikumSpace.md),
              child: Row(
                children: [
                  TikumIcon(icon, size: 20, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: TikumSpace.xs,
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
      // A value that was just changed rolls in and lights the row up.
      child: TikumRowFlash(value: value, child: row),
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
    'Join requests and replies, session and fee changes, cancellations, '
        'and low sign-ups',
  ),
  (
    'reminders',
    TikumIcons.clock,
    'Reminders',
    'Before sessions start and after sessions you host',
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
        Padding(
          padding: TikumInsets.sectionHeader,
          child: Semantics(
            header: true,
            child: Text(
              label,
              style: TikumText.body12Medium.copyWith(
                color: context.colors.inkMuted,
              ),
            ),
          ),
        ),
        ...children,
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Profile pass (own profile)
// ---------------------------------------------------------------------------

/// Own-profile card: 72px avatar + name + username, "Edit profile" and
/// a share icon pill, perforation and a row of plain stats split by vertical dividers.
/// [stats] are (value, label) pairs, e.g. ("24 of 24", "attended").
class TikumProfilePass extends StatelessWidget {
  const TikumProfilePass({
    super.key,
    required this.initials,
    this.photoUrl,
    required this.name,
    required this.username,
    required this.onEditProfile,
    required this.onShareProfile,
    required this.stats,
    this.onStatTap,
  });

  final String initials;
  final String? photoUrl;
  final String name;
  final String username;
  final VoidCallback? onEditProfile, onShareProfile;
  final List<(String, String)> stats;
  final ValueChanged<int>? onStatTap;

  Widget _pill(
    BuildContext context, {
    required VoidCallback? onTap,
    String? semanticLabel,
    required Widget child,
  }) => Semantics(
    button: true,
    enabled: onTap != null,
    label: semanticLabel,
    child: Material(
      color: context.colors.surfaceMuted,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
          child: child,
        ),
      ),
    ),
  );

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
            padding: const EdgeInsets.all(TikumSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Row(
                  children: [
                    TikumAvatar(
                      initials,
                      size: 72,
                      isSelf: true,
                      photoUrl: photoUrl,
                      heroTag: myAvatarHero,
                    ),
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
                // The icon's pill is as tall as the label's at any text size.
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: TikumSpace.md,
                    children: [
                      Expanded(
                        child: _pill(
                          context,
                          onTap: onEditProfile,
                          child: const Text(
                            'Edit profile',
                            textAlign: TextAlign.center,
                            style: TikumText.body15Medium,
                          ),
                        ),
                      ),
                      _pill(
                        context,
                        onTap: onShareProfile,
                        semanticLabel: 'Share profile',
                        child: const Center(
                          widthFactor: 1,
                          child: TikumIcon(TikumIcons.share, size: 20),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const TikumPerforation(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              TikumSpace.sm,
              TikumSpace.md,
              TikumSpace.sm,
              TikumSpace.lg,
            ),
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
