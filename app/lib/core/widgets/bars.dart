import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'icon.dart';

/// 9x9 Alert dot used on the bell and the Home tab icon.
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

/// Main-tab top bar. Includes top safe-area padding. onNotifications != null
/// shows the bell and onProfile != null the avatar, 48px tap targets with
/// semantic labels "Notifications" / "Profile". onBack != null shows the back
/// chevron; onPast != null shows the Past pill.
class TikumTopBar extends StatelessWidget implements PreferredSizeWidget {
  const TikumTopBar({
    super.key,
    required this.title,
    this.unread = false,
    this.initials = 'AW',
    this.onNotifications,
    this.onProfile,
    this.onBack,
    this.onPast,
  });

  final String title, initials;
  final bool unread;
  final VoidCallback? onNotifications, onProfile, onBack, onPast;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.canvas,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          // 48px tap boxes carry 12px (icon) / 8px (avatar) of built-in
          // spacing, so the outer padding is reduced to keep the Figma layout.
          child: Padding(
            padding: EdgeInsets.only(
              left: onBack != null ? 4 : 16,
              right: onProfile != null ? 8 : 16,
            ),
            child: Row(
              children: [
                if (onBack != null) ...[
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
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TikumText.title24,
                    ),
                  ),
                ),
                if (onPast != null) ...[
                  const SizedBox(width: 16),
                  Semantics(
                    button: true,
                    label: 'Past',
                    excludeSemantics: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onPast,
                      child: SizedBox(
                        height: 48,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
                            decoration: BoxDecoration(
                              color: context.colors.surface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: context.colors.borderStrong,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const TikumIcon(TikumIcons.history, size: 18),
                                const SizedBox(width: 6),
                                Text('Past', style: TikumText.body14Medium),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (onNotifications != null) const SizedBox(width: 4),
                ],
                if (onNotifications != null)
                  Semantics(
                    button: true,
                    label: 'Notifications',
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
                                if (unread)
                                  const Positioned(
                                    top: 0,
                                    right: 0,
                                    child: _AlertDot(),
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
/// Semantics(button, selected, label).
class TikumTabBar extends StatelessWidget {
  const TikumTabBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.showHomeDot = false,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final bool showHomeDot;

  static const _tabs = [
    (TikumIcons.home, 'Home'),
    (TikumIcons.discover, 'Discover'),
    (TikumIcons.create, 'Create'),
    (TikumIcons.inbox, 'Social'),
    (TikumIcons.sessions, 'Sessions'),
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
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      color: TikumColors.accent,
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
    final (icon, label) = _tabs[index];
    final active = index == currentIndex;
    final colorDuration = TikumMotion.of(context, TikumMotion.short);

    final Widget iconBox;
    if (icon == TikumIcons.create) {
      iconBox = Container(
        width: 60,
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: TikumColors.accent,
          borderRadius: BorderRadius.circular(24),
        ),
        child: const TikumIcon(
          TikumIcons.create,
          size: 22,
          color: TikumColors.onColor,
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
                    end: active ? TikumColors.accent : context.colors.inkSubtle,
                  ),
                  duration: colorDuration,
                  builder: (context, color, _) => TikumIcon(icon, color: color),
                ),
                if (index == 0 && showHomeDot)
                  const Positioned(top: 0, right: 0, child: _AlertDot()),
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
                  end: active ? TikumColors.accent : context.colors.inkMuted,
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
