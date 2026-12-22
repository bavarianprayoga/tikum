import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'icon.dart';
import 'labels.dart';
import 'menu.dart';

/// The preferredSize of an app bar that is [height] tall at normal text and
/// grows with larger text (Settings > Text size times the phone's font
/// size). Scaffold only caps its app bar at preferredSize, so this is the
/// most it can need: [height] at 2.6x, Extra large on the phone's largest
/// font size. The bar itself takes its own height.
Size tikumBarSize(double height) => Size.fromHeight(height * 2.6);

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

/// Shakes [child] when [count] goes up (the first load after a start counts)
/// and when the app is opened again with something unread. Not on a tab
/// switch: an icon built again starts at the count it had. Reduced motion
/// keeps it still.
class _Shake extends StatefulWidget {
  const _Shake({
    required this.count,
    required this.pivot,
    this.quiet = false,
    required this.child,
  });

  final int count;

  /// The point that stays in place: a bell hangs from its top.
  final Alignment pivot;

  /// The count is already in view: this tab is open.
  final bool quiet;
  final Widget child;

  @override
  State<_Shake> createState() => _ShakeState();
}

class _ShakeState extends State<_Shake> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _turns;

  /// Shown again after another app, not after the notification shade or a
  /// permission dialog, which only make the app inactive.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: TikumMotion.shake);
    // Three swings of up to 15 degrees, dying out.
    _turns = _controller.drive(
      Animatable.fromCallback(
        (t) => math.sin(t * 6 * math.pi) * (1 - t) * 15 / 360,
      ),
    );
    _lifecycle = AppLifecycleListener(onShow: _shake);
  }

  @override
  void didUpdateWidget(_Shake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.count > oldWidget.count) _shake();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _shake() {
    if (widget.count == 0 || widget.quiet || _controller.isAnimating) return;
    if (TikumMotion.reduced(context)) return;
    // Under a full-screen page the shake would wait and play on the way
    // back, maybe with everything read.
    if (!TickerMode.valuesOf(context).enabled) return;
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _turns,
    alignment: widget.pivot,
    child: widget.child,
  );
}

/// Main-tab top bar. Includes top safe-area padding, and grows with large
/// text ([tikumBarSize]). onNotifications != null
/// shows the bell and onProfile != null the avatar, 48px tap targets with
/// semantic labels "Notifications" / "Profile". The avatar shows [photoUrl];
/// the [initials] show without one, or when it fails to load. onBack != null
/// shows the back chevron (the slot grows in and folds away); onPast != null
/// shows the Past pill, filled Accent and toggled while [pastSelected]. A new
/// [title] crossfades in; the bell's unread count scales in and out, the bell
/// shakes for a new one ([_Shake]), and a screen reader hears the count as
/// the value "3 unread".
class TikumTopBar extends StatelessWidget implements PreferredSizeWidget {
  const TikumTopBar({
    super.key,
    required this.title,
    this.unreadCount = 0,
    this.initials = 'AW',
    this.photoUrl,
    this.onNotifications,
    this.onProfile,
    this.onBack,
    this.onPast,
    this.pastSelected = false,
  });

  final String title, initials;
  final String? photoUrl;

  /// Unread notifications (Me's `unread_notification_count`).
  final int unreadCount;

  /// Whether the Past pill is on (past sessions shown).
  final bool pastSelected;
  final VoidCallback? onNotifications, onProfile, onBack, onPast;

  /// The bar's height at normal text; larger text makes it taller.
  static const double height = 56;

  @override
  Size get preferredSize => tikumBarSize(height);

  @override
  Widget build(BuildContext context) {
    final short = TikumMotion.of(context, TikumMotion.short);
    final hasBack = onBack != null;

    return Material(
      color: context.colors.canvas,
      child: SafeArea(
        bottom: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: height),
          // 48px tap boxes carry 12px (icon) / 8px (avatar) of built-in
          // spacing, so the outer padding is reduced to keep the Figma layout.
          child: AnimatedPadding(
            duration: short,
            curve: TikumMotion.standard,
            padding: EdgeInsets.only(
              left: hasBack ? TikumSpace.xs : TikumSpace.page,
              right: onProfile != null ? TikumSpace.sm : TikumSpace.page,
            ),
            child: Row(
              children: [
                _backSlot(context, short),
                Expanded(child: _title(context)),
                if (onPast != null) ...[
                  const SizedBox(width: 16),
                  _pastPill(context),
                  if (onNotifications != null) const SizedBox(width: 4),
                ] else
                  // Keeps the pill's icon loaded: the pill would show without
                  // it for its first frames.
                  const Offstage(child: TikumIcon(TikumIcons.history)),
                if (onNotifications != null)
                  Semantics(
                    button: true,
                    label: 'Notifications',
                    // The count, for a screen reader: "Notifications, 3
                    // unread".
                    value: unreadCount > 0 ? '$unreadCount unread' : null,
                    // excludeSemantics drops the InkWell's own action, here
                    // and in every control of these bars.
                    onTap: onNotifications,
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
                            child: _Shake(
                              count: unreadCount,
                              pivot: Alignment.topCenter,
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
                  ),
                if (onProfile != null)
                  Semantics(
                    button: true,
                    label: 'Profile',
                    onTap: onProfile,
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: onProfile,
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(child: _avatar(context)),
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

  /// Grows into the photo of my profile ([myAvatarHero]).
  Widget _avatar(BuildContext context) => TikumAvatar(
    initials,
    size: 32,
    isSelf: true,
    photoUrl: photoUrl,
    heroTag: onProfile == null ? null : myAvatarHero,
  );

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
                    onTap: onBack,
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
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
      switchInCurve: TikumMotion.fade,
      switchOutCurve: TikumMotion.fadeAway,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) {
        // The new title comes in from the right, the old one leaves left.
        final entering = child.key == key;
        final direction = entering ? 1.0 : -1.0;
        final move = entering ? TikumMotion.enter : TikumMotion.exit.flipped;
        return FadeTransition(
          opacity: animation,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) => Transform.translate(
              offset: Offset(
                direction * 8 * (1 - move.transform(animation.value)),
                0,
              ),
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

/// Header for pushed screens. Includes top safe-area padding, and grows
/// with large text ([tikumBarSize]). onLeading default = Navigator.maybePop.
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
    this.actionMenu,
  }) : assert(actionIcon == null || actionLabel != null);

  /// The rows of a ⋯ button whose menu grows out of it
  /// ([TikumMenuButton]), in place of [actionIcon].
  final List<TikumMenuAction> Function()? actionMenu;

  final String title;
  final String? subtitle;

  /// The action's text, or what a screen reader calls [actionIcon].
  final String? actionLabel;
  final TikumHeaderLeading leading;
  final VoidCallback? onLeading, onAction;
  final TikumIcons? actionIcon;

  /// The header's height at normal text; larger text makes it taller.
  static const double height = 53;

  @override
  Size get preferredSize => tikumBarSize(height);

  @override
  Widget build(BuildContext context) {
    final isBack = leading == TikumHeaderLeading.back;
    final leave = onLeading ?? () => Navigator.of(context).maybePop();

    Widget? action;
    if (actionMenu != null) {
      action = TikumMenuButton(
        icon: TikumIcons.more,
        label: 'More options',
        actions: actionMenu,
      );
    } else if (actionLabel != null && actionIcon == null) {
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
        label: actionLabel,
        onTap: onAction,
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
          constraints: const BoxConstraints(minHeight: height),
          // 48px tap boxes carry 12px of built-in spacing around the 24px
          // icon, so the outer padding is reduced to keep the Figma layout.
          child: Padding(
            padding: const EdgeInsets.only(left: 4, right: 4),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: isBack ? 'Back' : 'Close',
                  onTap: leave,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: leave,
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
                    // Centred in the 53px row instead of 14px padding; larger
                    // text makes the row taller ([tikumBarSize]).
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
    this.homeCount = 0,
    this.socialCount = 0,
    this.createBusy = false,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;

  /// Unread notifications (Me's `unread_notification_count`), as a dot on
  /// the Home icon.
  final int homeCount;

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
        // Each tab already has lg below its label. Keep the indicator
        // above system navigation and supply only the remaining gutter.
        minimum: EdgeInsets.only(
          bottom: TikumInsets.bottomGutter(context) - TikumSpace.lg,
        ),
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
    final count = switch (index) {
      0 => homeCount,
      3 => socialCount,
      _ => 0,
    };
    final dot = index == 0 && count > 0;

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
          reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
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
            // On Home the bell shakes instead of the Home icon.
            child: _Shake(
              count: count,
              pivot: Alignment.bottomCenter,
              quiet: active,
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
                    Positioned(top: -7, left: 13, child: _CountBadge(count))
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
          : (index == 3 && count > 0 ? '$count unread' : null),
      onTap: () => onTap(index),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => onTap(index),
        child: Padding(
          padding: const EdgeInsets.only(
            top: TikumSpace.md,
            bottom: TikumSpace.lg,
          ),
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
                // A label too wide for its tab at large text shrinks to fit.
                builder: (context, color, _) => FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style:
                        (active
                                ? TikumText.body12SemiBold
                                : TikumText.body12Medium)
                            .copyWith(color: color),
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
