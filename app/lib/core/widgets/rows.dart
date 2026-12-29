import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'icon.dart';
import 'metadata.dart';
import 'image.dart';
import 'labels.dart';
import 'motion_widgets.dart';
import 'ticket.dart';

const _tileRadius = BorderRadius.all(Radius.circular(14));
const _cardRadius12 = BorderRadius.all(Radius.circular(12));

// ---------------------------------------------------------------------------
// Category tile and interest row
// ---------------------------------------------------------------------------

/// Shared 80px tile: category photo (112 wide, 4px colour strip on its left),
/// vertical perforation, label + activities.
class _CategoryTileBody extends StatelessWidget {
  const _CategoryTileBody({
    required this.label,
    required this.activities,
    required this.imagePath,
    required this.categoryColor,
    this.imageOverlay,
  });

  final String label;
  final String activities;
  final String imagePath;
  final Color categoryColor;
  final Widget? imageOverlay;

  static const double _imageWidth = 112;
  static const double _perforation = 14;

  @override
  Widget build(BuildContext context) {
    final text = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 80),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          _imageWidth + _perforation + 4,
          10,
          12,
          10,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: TikumSpace.xs,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TikumText.title16,
            ),
            Text(
              activities,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TikumText.body12.copyWith(color: context.colors.inkMuted),
            ),
          ],
        ),
      ),
    );

    return Stack(
      children: [
        SizedBox(width: double.infinity, child: text),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: _imageWidth,
          child: Stack(
            fit: StackFit.expand,
            children: [
              tikumImage(imagePath, fit: BoxFit.cover),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 4,
                child: ColoredBox(color: categoryColor),
              ),
              ?imageOverlay,
            ],
          ),
        ),
        const Positioned(
          left: _imageWidth,
          top: 0,
          bottom: 0,
          width: _perforation,
          child: TikumPerforation(vertical: true),
        ),
      ],
    );
  }
}

/// Discover category tile. Tap opens the category.
class TikumCategoryTile extends StatelessWidget {
  const TikumCategoryTile({
    super.key,
    required this.label,
    required this.activities,
    required this.imagePath,
    required this.categoryColor,
    this.onTap,
  });

  final String label;
  final String activities;
  final String imagePath;
  final Color categoryColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surface,
      borderRadius: _tileRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: _tileRadius,
        onTap: onTap,
        child: _CategoryTileBody(
          label: label,
          activities: activities,
          imagePath: imagePath,
          categoryColor: categoryColor,
        ),
      ),
    );
  }
}

/// Onboarding interest: category tile with a check circle; selected adds a
/// 2px Ink stroke. Tapping calls [onTap] (the caller toggles [selected]).
class TikumInterestRow extends StatelessWidget {
  const TikumInterestRow({
    super.key,
    required this.label,
    required this.activities,
    required this.imagePath,
    required this.categoryColor,
    required this.selected,
    this.onTap,
  });

  final String label;
  final String activities;
  final String imagePath;
  final Color categoryColor;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);
    // The tick: the circle's fill fades (short), the check scales 0.6 → 1
    // and fades in (short) with a quicker exit.
    final out = TikumMotion.exitOf(context, TikumMotion.short);
    final check = Positioned(
      top: 8,
      left: 12,
      child: AnimatedContainer(
        duration: fade,
        curve: TikumMotion.standard,
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? colors.ink : colors.surface,
          border: Border.all(
            color: selected ? colors.ink : colors.border,
            width: 1.5,
          ),
        ),
        child: AnimatedScale(
          key: const ValueKey('interest-check'),
          scale: selected ? 1 : 0.6,
          duration: selected ? TikumMotion.of(context, TikumMotion.short) : out,
          curve: selected ? TikumMotion.enter : TikumMotion.exit,
          child: AnimatedOpacity(
            opacity: selected ? 1 : 0,
            duration: selected ? fade : out,
            curve: selected ? TikumMotion.enter : TikumMotion.exit,
            child: TikumIcon(TikumIcons.check, size: 16, color: colors.onInk),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: colors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: _tileRadius,
          side: selected
              ? BorderSide(color: colors.ink, width: 2)
              : BorderSide.none,
        ),
        child: InkWell(
          borderRadius: _tileRadius,
          onTap: onTap,
          child: _CategoryTileBody(
            label: label,
            activities: activities,
            imagePath: imagePath,
            categoryColor: categoryColor,
            imageOverlay: check,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Date header, user row, approve buttons
// ---------------------------------------------------------------------------

/// Group header in the Sessions list: "Today" + optional "Fri 14 Nov".
class TikumDateHeader extends StatelessWidget {
  const TikumDateHeader({super.key, required this.title, this.date});

  final String title;
  final String? date;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: TikumInsets.sectionHeader,
      child: Semantics(
        header: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(title, style: TikumText.title18.copyWith(height: 1.25)),
            if (date != null) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  date!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TikumText.body13.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Person row: 44px avatar, name + subtitle, optional trailing widget
/// (icon, buttons, tag, TikumApproveButtons, toggle). 1px Border bottom line.
class TikumUserRow extends StatelessWidget {
  const TikumUserRow({
    super.key,
    required this.initials,
    this.avatarColor,
    this.avatarIsSelf = false,
    this.photoUrl,
    this.avatarHero,
    required this.name,
    this.subtitle,
    this.subtitleLines = 1,
    this.trailing,
  });

  /// [TikumAvatar.heroTag] of a row that opens the person's profile.
  final Object? avatarHero;

  final String initials;
  final Color? avatarColor;

  /// Surface muted avatar with Ink text (TikumAvatar.isSelf), e.g. the "+"
  /// of "New group chat".
  final bool avatarIsSelf;
  final String? photoUrl;
  final String name;
  final String? subtitle;

  /// [subtitle] wraps up to this many lines, then ends in "…".
  final int subtitleLines;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 65),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.colors.border)),
      ),
      child: Row(
        children: [
          ExcludeSemantics(
            child: TikumAvatar(
              initials,
              size: 44,
              color: avatarColor,
              isSelf: avatarIsSelf,
              photoUrl: photoUrl,
              heroTag: avatarHero,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: TikumSpace.xs,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TikumText.body15Medium,
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: subtitleLines,
                    overflow: TextOverflow.ellipsis,
                    style: TikumText.body12.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

/// Reject (38px Surface circle, x) and approve (38px Ink circle, check).
/// Each sits in a 48x48 tap area.
class TikumApproveButtons extends StatelessWidget {
  const TikumApproveButtons({
    super.key,
    required this.onReject,
    required this.onApprove,
  });

  final VoidCallback? onReject;
  final VoidCallback? onApprove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CircleAction(
          label: 'Decline',
          icon: TikumIcons.x,
          fill: colors.surface,
          iconColor: colors.alertText,
          outlined: true,
          onTap: onReject,
        ),
        _CircleAction(
          label: 'Approve',
          icon: TikumIcons.check,
          fill: colors.ink,
          iconColor: colors.onInk,
          outlined: false,
          onTap: onApprove,
        ),
      ],
    );
  }
}

class _CircleAction extends StatelessWidget {
  const _CircleAction({
    required this.label,
    required this.icon,
    required this.fill,
    required this.iconColor,
    required this.outlined,
    required this.onTap,
  });

  final String label;
  final TikumIcons icon;
  final Color fill;
  final Color iconColor;
  final bool outlined;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Opacity(
          // Disabled (e.g. approve on a full session) is dimmed like
          // TikumButton.
          opacity: onTap == null ? 0.4 : 1,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Material(
                color: fill,
                clipBehavior: Clip.antiAlias,
                shape: CircleBorder(
                  side: outlined
                      ? BorderSide(color: context.colors.border)
                      : BorderSide.none,
                ),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onTap,
                  child: SizedBox(
                    width: 38,
                    height: 38,
                    child: Center(
                      child: TikumIcon(icon, size: 18, color: iconColor),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Stat
// ---------------------------------------------------------------------------

/// Profile number. Plain: Barlow Condensed 28 value over its label, both
/// centred. Card: Surface muted box,
/// PJS Bold 20 value, centred; with [onTap] a chevron after the label says
/// it opens the list behind the number; [locked] puts a lock before the
/// label instead, for a list that won't open. The value's digits roll when
/// it changes (a friend added, [TikumCountTicker]).
class TikumStat extends StatelessWidget {
  const TikumStat({
    super.key,
    required this.value,
    required this.label,
    this.card = false,
    this.onTap,
    this.locked = false,
  });

  final String value;
  final String label;
  final bool card;

  /// Card only: opens the list behind the number, or says why it's hidden
  /// when [locked].
  final VoidCallback? onTap;

  /// Card only: the list is hidden from me (a friends list its owner hid).
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final labelStyle = TikumText.body12.copyWith(
      color: context.colors.inkMuted,
    );
    if (!card) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TikumCountTicker(
            value,
            style: TikumText.tag12.copyWith(fontSize: 28, letterSpacing: 0),
          ),
          Text(label, style: labelStyle),
        ],
      );
    }
    final subtle = context.colors.inkSubtle;
    return Semantics(
      button: onTap != null,
      label: locked ? '$value $label, hidden' : '$value $label',
      // excludeSemantics drops the InkWell's own tap action.
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: context.colors.surfaceMuted,
        borderRadius: _cardRadius12,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TikumCountTicker(
                  value,
                  textAlign: TextAlign.center,
                  style: TikumText.title20.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                // Shrinks rather than clips at large text sizes.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [
                      if (locked)
                        TikumIcon(TikumIcons.lock, size: 12, color: subtle),
                      Text(label, style: labelStyle),
                      if (onTap != null && !locked)
                        TikumIcon(
                          TikumIcons.chevronRight,
                          size: 13,
                          color: subtle,
                        ),
                    ],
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

// ---------------------------------------------------------------------------
// Distance slider
// ---------------------------------------------------------------------------

/// 1 to 20 km slider. A "10 km" bubble grows out of the thumb while
/// dragging. Pulled past an end, the thumb stretches with growing
/// resistance and springs back on release, at the finger's speed
/// ([TikumMotion.release]).
class TikumDistanceSlider extends StatefulWidget {
  const TikumDistanceSlider({
    super.key,
    required this.valueKm,
    required this.onChanged,
  });

  final int valueKm;
  final ValueChanged<int>? onChanged;

  static const int minKm = 1;
  static const int maxKm = 20;

  @override
  State<TikumDistanceSlider> createState() => _TikumDistanceSliderState();
}

class _TikumDistanceSliderState extends State<TikumDistanceSlider>
    with SingleTickerProviderStateMixin {
  static const double _height = 48;
  static const double _thumb = 20;
  static const double _track = 4;

  /// The furthest the thumb moves past an end.
  static const double _maxGive = 22;

  bool _dragging = false;

  /// How far the thumb is past an end: below 0 on the left, above on the
  /// right. Runs back to 0 on release.
  late final AnimationController _give = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );

  @override
  void dispose() {
    _give.dispose();
    super.dispose();
  }

  int get _value => widget.valueKm
      .clamp(TikumDistanceSlider.minKm, TikumDistanceSlider.maxKm)
      .toInt();

  /// How far the finger is past an end, as [_give] is.
  double _past = 0;

  void _update(double dx, double width) {
    final usable = width - _thumb;
    if (usable <= 0) return;
    final at = dx - _thumb / 2;
    final t = (at / usable).clamp(0.0, 1.0);
    const span = TikumDistanceSlider.maxKm - TikumDistanceSlider.minKm;
    final next = TikumDistanceSlider.minKm + (t * span).round();
    if (next != _value) widget.onChanged?.call(next);
    if (!_dragging || TikumMotion.reduced(context)) return;
    _past = at < 0 ? at : math.max(0.0, at - usable);
    _give.value = _past.sign * _maxGive * (1 - 1 / (_past.abs() / 45 + 1));
  }

  /// The finger let go, moving sideways at [details]' speed: a stretched
  /// thumb leaves it at the speed it was stretching.
  void _release([DragEndDetails? details]) {
    setState(() => _dragging = false);
    final past = _past;
    _past = 0;
    if (_give.value == 0) return;
    final k = past.abs() / 45 + 1;
    final speed = details?.velocity.pixelsPerSecond.dx ?? 0;
    TikumMotion.springTo(
      context,
      _give,
      0,
      velocity: speed * _maxGive / 45 / (k * k),
    );
  }

  void _step(int delta) {
    final next = (_value + delta)
        .clamp(TikumDistanceSlider.minKm, TikumDistanceSlider.maxKm)
        .toInt();
    if (next != _value) widget.onChanged?.call(next);
  }

  /// The track, the thumb and the bubble, with the thumb [give] px past its
  /// place.
  Widget _parts(BuildContext context, double width, double give) {
    final colors = context.colors;
    final value = _value;
    const span = TikumDistanceSlider.maxKm - TikumDistanceSlider.minKm;
    final t = (value - TikumDistanceSlider.minKm) / span;
    final x = _thumb / 2 + t * (width - _thumb);
    const trackTop = (_height - _track) / 2;
    const thumbTop = (_height - _thumb) / 2;
    // The far side travels, the near side lags behind: a stretched thumb.
    final stretch = give.abs() * 0.6;
    final left = x - _thumb / 2 + give - (give > 0 ? stretch : 0);

    Widget bar(Color color) => DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.all(Radius.circular(2)),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: _thumb / 2,
          right: _thumb / 2,
          top: trackTop,
          height: _track,
          child: bar(colors.borderStrong),
        ),
        Positioned(
          left: _thumb / 2,
          width: math.max(0, x - _thumb / 2 + math.min(0, give)),
          top: trackTop,
          height: _track,
          child: bar(colors.ink),
        ),
        Positioned(
          left: left,
          top: thumbTop,
          width: _thumb + stretch,
          height: _thumb,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.ink,
              borderRadius: const BorderRadius.all(Radius.circular(_thumb / 2)),
            ),
          ),
        ),
        Positioned(
          left: x - 50 + give * 0.7,
          width: 100,
          bottom: _height - thumbTop + 6,
          child: _bubble(context, value),
        ),
      ],
    );
  }

  /// Out of the thumb while dragging, back into it on release.
  Widget _bubble(BuildContext context, int value) {
    final out = _dragging || TikumMotion.reduced(context);
    final short = TikumMotion.of(context, TikumMotion.short);
    return IgnorePointer(
      child: AnimatedSlide(
        offset: out ? Offset.zero : const Offset(0, 0.6),
        duration: short,
        curve: TikumMotion.enter,
        child: AnimatedScale(
          scale: out ? 1 : 0.3,
          alignment: Alignment.bottomCenter,
          duration: short,
          curve: TikumMotion.enter,
          child: AnimatedOpacity(
            opacity: _dragging ? 1 : 0,
            duration: TikumMotion.fadeOf(context, TikumMotion.press),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: context.colors.ink,
                  borderRadius: const BorderRadius.all(Radius.circular(12)),
                ),
                child: Text(
                  '$value km',
                  style: TikumText.body13Medium.copyWith(
                    color: context.colors.onInk,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final value = _value;

    return Semantics(
      slider: true,
      enabled: enabled,
      label: 'Distance from you',
      value: '$value km',
      increasedValue: value < TikumDistanceSlider.maxKm
          ? '${value + 1} km'
          : null,
      decreasedValue: value > TikumDistanceSlider.minKm
          ? '${value - 1} km'
          : null,
      onIncrease: enabled && value < TikumDistanceSlider.maxKm
          ? () => _step(1)
          : null,
      onDecrease: enabled && value > TikumDistanceSlider.minKm
          ? () => _step(-1)
          : null,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled
                ? (details) => _update(details.localPosition.dx, width)
                : null,
            onHorizontalDragStart: enabled
                ? (details) {
                    setState(() => _dragging = true);
                    _update(details.localPosition.dx, width);
                  }
                : null,
            onHorizontalDragUpdate: enabled
                ? (details) => _update(details.localPosition.dx, width)
                : null,
            onHorizontalDragEnd: enabled ? _release : null,
            onHorizontalDragCancel: enabled ? _release : null,
            child: SizedBox(
              width: width,
              height: _height,
              child: AnimatedBuilder(
                animation: _give,
                builder: (context, _) => _parts(context, width, _give.value),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Radio row, nav card
// ---------------------------------------------------------------------------

/// 45px option row with a 20px radio and a label; 1px Border bottom line.
class TikumRadioRow extends StatelessWidget {
  const TikumRadioRow({
    super.key,
    required this.label,
    required this.selected,
    this.preview,
    this.trailing,
    this.onTap,
  });

  final String label;
  final bool selected;

  /// What the option looks like (a colour, a theme), between the radio and
  /// the label. Screen readers skip it: the label names it.
  final Widget? preview;

  /// Like [preview], but at the right edge (a text size).
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: context.colors.border)),
            ),
            child: Row(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.colors.surface,
                    border: selected
                        ? Border.all(color: context.colors.ink, width: 6)
                        : Border.all(color: context.colors.border, width: 1.5),
                  ),
                ),
                const SizedBox(width: 12),
                if (preview case final preview?) ...[
                  ExcludeSemantics(child: preview),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    label,
                    style: selected ? TikumText.body14Medium : TikumText.body14,
                  ),
                ),
                if (trailing case final trailing?) ...[
                  const SizedBox(width: 12),
                  ExcludeSemantics(child: trailing),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 66px bordered link card: icon, title + detail, optional Alert count, chevron.
class TikumNavCard extends StatelessWidget {
  const TikumNavCard({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.extraDetail,
    this.badgeCount,
    this.onTap,
  });

  final TikumIcons icon;
  final String title;
  final String? detail;
  final String? extraDetail;
  final int? badgeCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final count = badgeCount;
    return Material(
      type: MaterialType.transparency,
      shape: RoundedRectangleBorder(
        borderRadius: _cardRadius12,
        side: BorderSide(color: context.colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: _cardRadius12,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              TikumIcon(icon, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TikumText.body15Medium,
                    ),
                    if (detail != null)
                      Text(
                        detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body12.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                    if (extraDetail case final extra?)
                      TikumMetaRow(
                        TikumIcons.userPlus,
                        Text(
                          extra,
                          style: TikumText.body12.copyWith(
                            color: context.colors.inkMuted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (count != null && count > 0) ...[
                const SizedBox(width: 12),
                Semantics(
                  label: '$count new',
                  excludeSemantics: true,
                  child: TikumTag('$count', style: TikumTagStyle.alert),
                ),
              ],
              const SizedBox(width: 12),
              TikumIcon(
                TikumIcons.chevronRight,
                size: 18,
                color: context.colors.inkMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
