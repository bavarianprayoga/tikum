import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'image.dart';
import 'motion_widgets.dart';

enum TikumTagStyle {
  strong,
  neutral,
  category,
  alert,
  accent,
  outline,
  open,
  ongoing,
}

/// Uppercase Barlow Condensed label. accent and outline always render Small;
/// others Regular unless small = true.
class TikumTag extends StatelessWidget {
  const TikumTag(
    this.label, {
    super.key,
    this.style = TikumTagStyle.strong,
    this.categorySlug,
    this.small = false,
  });

  final String label;
  final TikumTagStyle style;
  final String? categorySlug;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final isOutline = style == TikumTagStyle.outline;
    final isSmall =
        small ||
        style == TikumTagStyle.accent ||
        style == TikumTagStyle.outline;

    final Color? fill;
    final Color textColor;
    final colors = context.colors;
    switch (style) {
      case TikumTagStyle.strong:
        fill = colors.ink;
        textColor = colors.onInk;
      case TikumTagStyle.neutral:
        fill = colors.surfaceMuted;
        textColor = colors.ink;
      case TikumTagStyle.category:
        fill = TikumColors.category(categorySlug ?? 'others');
        textColor = TikumColors.onColor;
      case TikumTagStyle.alert:
        fill = TikumColors.alert;
        textColor = TikumColors.onColor;
      case TikumTagStyle.accent:
        fill = context.colors.accent;
        textColor = context.colors.onAccent;
      case TikumTagStyle.outline:
        fill = null;
        textColor = colors.inkMuted;
      case TikumTagStyle.open:
        fill = TikumColors.open;
        textColor = TikumColors.onColor;
      case TikumTagStyle.ongoing:
        fill = TikumColors.violet;
        textColor = TikumColors.onColor;
    }

    final textStyle = (isSmall ? TikumText.tag11 : TikumText.tag12).copyWith(
      color: textColor,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(isOutline ? 4 : 6),
        border: isOutline ? Border.all(color: colors.borderStrong) : null,
      ),
      child: Padding(
        padding: isSmall
            ? const EdgeInsets.symmetric(horizontal: 6, vertical: 2)
            : const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(label.toUpperCase(), style: textStyle),
      ),
    );
  }
}

enum TikumBadgeTone { accent, ink }

/// Count pill: a circle for one digit, a pill for more, "99+" past 99. It
/// scales in when it first appears (short, enter) and its number rolls when
/// it changes ([TikumCountTicker]).
class TikumBadge extends StatelessWidget {
  const TikumBadge(this.count, {super.key, this.tone = TikumBadgeTone.accent});

  final int count;
  final TikumBadgeTone tone;

  @override
  Widget build(BuildContext context) {
    final isAccent = tone == TikumBadgeTone.accent;
    final duration = TikumMotion.of(context, TikumMotion.short);
    final badge = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isAccent ? context.colors.accent : context.colors.ink,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: TikumCountTicker(
            count > 99 ? '99+' : '$count',
            style: TikumText.body11Bold.copyWith(
              color: isAccent ? context.colors.onAccent : context.colors.onInk,
            ),
          ),
        ),
      ),
    );
    return TweenAnimationBuilder<double>(
      // Only a change of `end` replays the animation, so rebuilds (a new
      // count) don't pop the badge again.
      tween: Tween(begin: duration == Duration.zero ? 1.0 : 0.0, end: 1.0),
      duration: duration,
      curve: TikumMotion.enter,
      child: badge,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
    );
  }
}

/// [TikumAvatar.heroTag] of my own avatar, on Home and on my profile.
const Object myAvatarHero = 'avatar/me';

/// size must be one of 28, 36, 44, 72, 88. isSelf = Surface muted fill + Ink text.
/// With [photoUrl] the photo fills the circle; the initials show without
/// one, or when it fails to load.
class TikumAvatar extends StatelessWidget {
  const TikumAvatar(
    this.initials, {
    super.key,
    this.size = 44,
    this.color,
    this.isSelf = false,
    this.photoUrl,
    this.heroTag,
  });

  final String initials;
  final double size;
  final Color? color;
  final bool isSelf;
  final String? photoUrl;

  /// Set when the avatar flies between a list and the profile it opens:
  /// the same tag on both, once per screen. Null, or reduced motion: no
  /// flight.
  final Object? heroTag;

  /// Draws the profile's avatar on the way, at whatever size the flight has.
  static Widget _shuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final profile = direction == HeroFlightDirection.push
        ? toHeroContext
        : fromHeroContext;
    // In the overlay there is no page around the initials: without a
    // Material they get the yellow "no style" underline.
    return Material(
      type: MaterialType.transparency,
      child: FittedBox(child: (profile.widget as Hero).child),
    );
  }

  double get _fontSize {
    switch (size.round()) {
      case 28:
        return 10;
      case 36:
        return 13;
      case 44:
        return 16;
      case 72:
        return 26;
      case 88:
        return 32;
    }
    return size * 0.36;
  }

  @override
  Widget build(BuildContext context) {
    final tag = heroTag;
    if (tag == null || TikumMotion.reduced(context)) return _face(context);
    return Hero(
      tag: tag,
      flightShuttleBuilder: _shuttle,
      child: _face(context),
    );
  }

  Widget _face(BuildContext context) {
    final url = photoUrl;
    if (url == null) return _initials(context);
    return ClipOval(
      child: tikumImage(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        // The largest avatar's: a row's flies into the profile's.
        decodeSize: const Size.square(88),
        errorBuilder: (context, _, _) => _initials(context),
      ),
    );
  }

  Widget _initials(BuildContext context) {
    final fill = isSelf
        ? context.colors.surfaceMuted
        : (color ?? TikumColors.violet);
    final textColor = isSelf ? context.colors.ink : TikumColors.onColor;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: Text(
        initials,
        maxLines: 1,
        // The circle keeps its size, so the initials grow only as far as
        // Extra large (1.3x), which still fits it.
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
        style: TikumText.body13SemiBold.copyWith(
          fontSize: _fontSize,
          color: textColor,
        ),
      ),
    );
  }
}

class TikumDivider extends StatelessWidget {
  const TikumDivider({super.key, this.vertical = false});

  final bool vertical;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: vertical ? 1 : double.infinity,
      height: vertical ? 32 : 1,
      child: ColoredBox(color: context.colors.border),
    );
  }
}

/// Section heading with its surrounding page spacing.
class TikumSectionHeader extends StatelessWidget {
  const TikumSectionHeader(this.title, {super.key, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: TikumInsets.sectionHeader,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(title, style: TikumText.title18)),
          if (subtitle != null) ...[
            const SizedBox(height: TikumSpace.xs),
            Text(
              subtitle!,
              style: TikumText.body12.copyWith(color: context.colors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact section heading with an optional count and the same page spacing.
/// The numbers in the count and the subtitle ("3 spots left") roll when
/// they change ([TikumCountTicker]).
class TikumSectionTitle extends StatelessWidget {
  const TikumSectionTitle(
    this.title, {
    super.key,
    this.count,
    this.subtitle,
    this.badge,
  });

  /// Count shown as a [TikumBadge] right after the title when above 0.
  final int? badge;

  final String title;
  final String? count, subtitle;

  @override
  Widget build(BuildContext context) {
    final heading = Semantics(
      header: true,
      child: Text(title, style: TikumText.title16Bold),
    );
    return Padding(
      padding: TikumInsets.sectionHeader,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if ((badge ?? 0) > 0) ...[
                Flexible(child: heading),
                const SizedBox(width: 8),
                TikumBadge(badge!),
                if (count != null) const Spacer(),
              ] else
                Expanded(child: heading),
              if (count != null) ...[
                const SizedBox(width: 8),
                TikumCountTicker(
                  count!,
                  style: TikumText.mono12.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
              ],
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: TikumSpace.xs),
            TikumCountTicker(
              subtitle!,
              style: TikumText.body12.copyWith(color: context.colors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }
}
