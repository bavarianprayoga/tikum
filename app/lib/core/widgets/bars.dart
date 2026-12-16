import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'icon.dart';
import 'labels.dart';

/// 9x9 Alert dot used on the Home tab icon.
class _AlertDot extends StatelessWidget {
  const _AlertDot();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 9,
      height: 9,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: TikumColors.alert,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// The Accent count pill on the bell and the Social tab icon. It stays
/// mounted and scales in and out with [count], keeping the last count while
/// it scales out.
class _CountBadge extends StatefulWidget {
  const _CountBadge(this.count);

  final int count;

  @override
  State<_CountBadge> createState() => _CountBadgeState();
}

class _CountBadgeState extends State<_CountBadge> {
  late int _shown = widget.count;

  @override
  Widget build(BuildContext context) {
    final shown = widget.count > 0;
    if (shown) _shown = widget.count;
    return AnimatedScale(
      scale: shown ? 1 : 0,
      duration: TikumMotion.of(context, TikumMotion.short),
      curve: TikumMotion.enter,
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: TikumMotion.of(context, TikumMotion.press),
        child: TikumBadge(_shown),
      ),
    );
  }
}

/// Main-tab top bar. Includes top safe-area padding. onNotifications != null
/// shows the bell and onProfile != null the avatar, 48px tap targets with
/// semantic labels "Notifications" / "Profile". onBack != null shows the back
/// chevron (the slot grows in and folds away); onPast != null shows the Past
/// pill, filled Accent and toggled while [pastSelected]. A new [title]
/// crossfades in; the bell's unread count scales in and out, and a screen
/// reader hears it as the value "3 unread".
class TikumTopBar extends StatelessWidget implements PreferredSizeWidget {
  const TikumTopBar({
    super.key,
    required this.title,
    this.unreadCount = 0,
    this.initials = 'AW',
    this.onNotifications,
    this.onProfile,
    this.onBack,
    this.onPast,
    this.pastSelected = false,
  });

  final String title, initials;

  /// Unread notifications (Me's `unread_notification_count`).
  final int unreadCount;

  /// Whether the Past pill is on (past sessions shown).
  final bool pastSelected;
  final VoidCallback? onNotifications, onProfile, onBack, onPast;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final short = TikumMotion.of(context, TikumMotion.short);
    final hasBack = onBack != null;

    return Material(
      color: context.colors.canvas,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          // 48px tap boxes carry 12px (icon) / 8px (avatar) of built-in
          // spacing, so the outer padding is reduced to keep the Figma layout.
          child: AnimatedPadding(
            duration: short,
            curve: TikumMotion.standard,
            padding: EdgeInsets.only(
              left: hasBack ? 4 : 16,
              right: onProfile != null ? 8 : 16,
            ),
            child: Row(
              children: [
                _backSlot(context, short),
                Expanded(child: _title(context)),
                if (onPast != null) ...[
                  const SizedBox(width: 16),
                  _pastPill(context),
                  if (onNotifications != null) const SizedBox(width: 4),
                ],
                if (onNotifications != null)
                  Semantics(
                    button: true,
                    label: 'Notifications',
                    // The count, for a screen reader: "Notifications, 3
                    // unread".
                    value: unreadCount > 0 ? '$unreadCount unread' : null,
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: onNotifications,
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                const TikumIcon(TikumIcons.bell),
                                // Grows to the right with more digits.
                                Positioned(
                                  top: -7,
                                  left: 13,
                                  child: _CountBadge(unreadCount),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (onProfile != null)
                  Semantics(
                    button: true,
                    label: 'Profile',
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: onProfile,
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Container(
                            width: 32,
                            height: 32,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: context.colors.surfaceMuted,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              initials,
                              maxLines: 1,
                              style: TikumText.body13SemiBold,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The back chevron. Stays mounted so it can grow in and fold away; while
  /// hidden it takes no width, no taps and is not read.
  Widget _backSlot(BuildContext context, Duration duration) {
    final hasBack = onBack != null;
    return TikumAnimatedSize(
      duration: duration,
      curve: TikumMotion.standard,
      alignment: Alignment.centerLeft,
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: hasBack ? 1 : 0,
        heightFactor: 1,
        child: AnimatedOpacity(
          opacity: hasBack ? 1 : 0,
          duration: duration,
          child: IgnorePointer(
            ignoring: !hasBack,
            child: ExcludeSemantics(
              excluding: !hasBack,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    button: true,
                    label: 'Back',
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: onBack,
                      customBorder: const CircleBorder(),
                      child: const SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(child: TikumIcon(TikumIcons.chevronLeft)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The title; a new one fades in while sliding 8 px into place.
  Widget _title(BuildContext context) {
    final key = ValueKey(title);
    return AnimatedSwitcher(
      duration: TikumMotion.of(context, TikumMotion.short),
      switchInCurve: TikumMotion.enter,
      switchOutCurve: TikumMotion.exit,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) {
        // The new title comes in from the right, the old one leaves left.
        final direction = child.key == key ? 1.0 : -1.0;
        return FadeTransition(
          opacity: animation,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) => Transform.translate(
              offset: Offset(direction * 8 * (1 - animation.value), 0),
              child: child,
            ),
            child: child,
          ),
        );
      },
      child: Semantics(
        key: key,
        header: true,
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TikumText.title24,
        ),
      ),
    );
  }

  /// The Past pill: Accent and toggled while [pastSelected], its clock
  /// turning back once. The ripple covers the whole 48 px tap box.
  Widget _pastPill(BuildContext context) {
    final colors = context.colors;
    final short = TikumMotion.of(context, TikumMotion.short);
    final content = pastSelected ? colors.onAccent : colors.ink;

    return Semantics(
      button: true,
      toggled: pastSelected,
      label: 'Past',
      // excludeSemantics drops the InkWell's action, so expose it here.
      onTap: onPast,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPast,
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            height: 48,
            child: Center(
              widthFactor: 1,
              child: AnimatedContainer(
                duration: short,
                padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
                decoration: BoxDecoration(
                  color: pastSelected ? context.colors.accent : colors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: pastSelected
                        ? context.colors.accent
                        : colors.borderStrong,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedRotation(
                      turns: pastSelected ? -1 : 0,
                      duration: TikumMotion.of(context, TikumMotion.long),
                      curve: TikumMotion.standard,
                      child: TikumIcon(
                        TikumIcons.history,
                        size: 18,
                        color: content,
                      ),
                    ),
                    const SizedBox(width: 6),
                    AnimatedDefaultTextStyle(
                      duration: short,
                      style: DefaultTextStyle.of(context).style.merge(
                        (pastSelected
                                ? TikumText.body14SemiBold
                                : TikumText.body14Medium)
                            .copyWith(color: content),
                      ),
                      child: const Text('Past'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum TikumHeaderLeading { back, close }

/// Header for pushed screens. Includes top safe-area padding.
/// onLeading default = Navigator.maybePop.
class TikumPageHeader extends StatelessWidget implements PreferredSizeWidget {
  const TikumPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading = TikumHeaderLeading.back,
    this.onLeading,
    this.actionIcon,
    this.onAction,
    this.actionLabel,
  });

  final String title;
  final String? subtitle, actionLabel;
  final TikumHeaderLeading leading;
  final VoidCallback? onLeading, onAction;
  final TikumIcons? actionIcon;

  @override
  Size get preferredSize => const Size.fromHeight(53);

  @override
  Widget build(BuildContext context) {
    final isBack = leading == TikumHeaderLeading.back;

    Widget? action;
    if (actionLabel != null) {
      action = Semantics(
        button: true,
        child: InkWell(
          onTap: onAction,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                widthFactor: 1,
                child: Text(actionLabel!, style: TikumText.body14Medium),
              ),
            ),
          ),
        ),
      );
    } else if (actionIcon != null) {
      action = Semantics(
        button: true,
        label: actionIcon!.asset,
        excludeSemantics: true,
        child: InkWell(
          onTap: onAction,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(child: TikumIcon(actionIcon!)),
          ),
        ),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        bottom: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 53),
          // 48px tap boxes carry 12px of built-in spacing around the 24px
          // icon, so the outer padding is reduced to keep the Figma layout.
          child: Padding(
            padding: const EdgeInsets.only(left: 4, right: 4),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: isBack ? 'Back' : 'Close',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: onLeading ?? () => Navigator.of(context).maybePop(),
                    customBorder: const CircleBorder(),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: TikumIcon(
                          isBack ? TikumIcons.chevronLeft : TikumIcons.x,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    // Centred in the 53px row instead of 14px padding, so larger
                    // text cannot overflow the fixed app-bar height.
                    padding: EdgeInsets.zero,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TikumText.title20,
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TikumText.body12.copyWith(
                              color: context.colors.inkMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                ?action,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom tab bar: Home, Discover, Create, Social, Sessions (indices 0-4).
/// Includes bottom safe-area padding. Each tab is one tappable area with
/// Semantics(button, selected, label), and a value while its dot or count
/// shows.
class TikumTabBar extends StatelessWidget {
  const TikumTabBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.showHomeDot = false,
    this.socialCount = 0,
    this.createBusy = false,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;

  /// An unread notification (Me's `unread_notification_count`).
  final bool showHomeDot;

  /// Unread chats plus message requests (Me's `unread_chat_count` and
  /// `message_request_count`), as a count on the Social icon.
  final int socialCount;

  /// The Create tab is opening (its drafts load): the "+" becomes a
  /// spinner.
  final bool createBusy;

  /// (icon, icon while the tab is open, label). Create opens a screen of
  /// its own, so it has no open look.
  static const _tabs = [
    (TikumIcons.home, TikumIcons.homeSolid, 'Home'),
    (TikumIcons.discover, TikumIcons.discoverSolid, 'Discover'),
    (TikumIcons.create, TikumIcons.create, 'Create'),
    (TikumIcons.inbox, TikumIcons.inboxSolid, 'Social'),
    (TikumIcons.sessions, TikumIcons.sessionsSolid, 'Sessions'),
  ];

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surface,
      child: SafeArea(
        top: false,
        // Height comes from the tabs (12 + 32 + 4 + label + 16 = 80 in Figma),
        // so a larger text size grows the bar instead of overflowing it.
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tabWidth = constraints.maxWidth / _tabs.length;
            return Stack(
              children: [
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < _tabs.length; i++)
                        Expanded(child: _buildTab(context, i)),
                    ],
                  ),
                ),
                AnimatedPositioned(
                  duration: TikumMotion.of(context, TikumMotion.medium),
                  curve: TikumMotion.standard,
                  bottom: 0,
                  left: tabWidth * currentIndex + (tabWidth - 56) / 2,
                  width: 56,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.colors.accent,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(4),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTab(BuildContext context, int index) {
    final (icon, openIcon, label) = _tabs[index];
    final active = index == currentIndex;
    final colorDuration = TikumMotion.of(context, TikumMotion.short);
    final activeColor = context.colors.accent;
    final dot = index == 0 && showHomeDot;

    final Widget iconBox;
    if (icon == TikumIcons.create) {
      iconBox = Container(
        width: 60,
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.colors.accent,
          borderRadius: BorderRadius.circular(24),
        ),
        child: AnimatedSwitcher(
          duration: TikumMotion.fadeOf(context, TikumMotion.short),
          child: createBusy
              ? SizedBox(
                  key: ValueKey('create-busy'),
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.colors.onAccent,
                  ),
                )
              : TikumIcon(
                  TikumIcons.create,
                  key: ValueKey('create-icon'),
                  size: 22,
                  color: context.colors.onAccent,
                ),
        ),
      );
    } else {
      iconBox = SizedBox(
        width: 60,
        height: 32,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                TweenAnimationBuilder<Color?>(
                  tween: ColorTween(
                    end: active ? activeColor : context.colors.inkSubtle,
                  ),
                  duration: colorDuration,
                  builder: (context, color, _) =>
                      TikumIcon(active ? openIcon : icon, color: color),
                ),
                // Stays mounted so it can scale in and out, like the bell's
                // count. Social shows a count, Home a dot.
                if (index == 3)
                  Positioned(top: -7, left: 13, child: _CountBadge(socialCount))
                else
                  Positioned(
                    top: 0,
                    right: 0,
                    child: AnimatedScale(
                      scale: dot ? 1 : 0,
                      duration: colorDuration,
                      curve: TikumMotion.enter,
                      child: AnimatedOpacity(
                        opacity: dot ? 1 : 0,
                        duration: TikumMotion.of(context, TikumMotion.press),
                        child: const _AlertDot(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      selected: active,
      label: label,
      // The dot or count, for a screen reader: "Home, unread
      // notifications", "Social, 3 unread".
      value: dot
          ? 'unread notifications'
          : (index == 3 && socialCount > 0 ? '$socialCount unread' : null),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => onTap(index),
        child: Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              iconBox,
              const SizedBox(height: 4),
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(
                  end: active ? activeColor : context.colors.inkMuted,
                ),
                duration: colorDuration,
                builder: (context, color, _) => Text(
                  label,
                  maxLines: 1,
                  style:
                      (active
                              ? TikumText.body12SemiBold
                              : TikumText.body12Medium)
                          .copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
