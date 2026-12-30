import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../motion.dart';
import '../theme.dart';
import 'icon.dart';
import 'motion_widgets.dart' show TikumPulse;
import 'touch_target.dart';

enum TikumButtonVariant {
  primary,
  secondary,
  destructive,
  secondaryDestructive,
}

enum TikumButtonSize { large, medium, small }

enum TikumTone { neutral, alert }

const double _disabledOpacity = 0.4;

/// A button's colours: its fill, its label and icon, and its outline
/// (transparent when it has none).
typedef _Look = ({Color fill, Color ink, Color edge});

class _LookTween extends Tween<_Look> {
  _LookTween({required super.end});

  @override
  _Look lerp(double t) => (
    fill: Color.lerp(begin!.fill, end!.fill, t)!,
    ink: Color.lerp(begin!.ink, end!.ink, t)!,
    edge: Color.lerp(begin!.edge, end!.edge, t)!,
  );
}

/// Pill button. expand = fill parent width. onPressed null = disabled
/// (whole button at 40% opacity). busy = working: a spinner replaces the
/// label at the same size, taps are ignored, and the button is not dimmed.
/// done = it worked: a check, with [doneLabel] when there is one, and the
/// button isn't dimmed either; with a [doneLabel] it also pulses once. A
/// screen that closes next shows the check for [TikumMotion.doneHold].
///
/// A new [label], [icon] or [variant] morphs the same button in place: the
/// label crossfades, a compact button takes the new label's width, and the
/// colours blend. So "Add" becomes "Requested", or "Join" becomes "Chat",
/// without another button taking its place.
class TikumButton extends StatelessWidget {
  const TikumButton({
    super.key,
    required this.label,
    this.semanticLabel,
    required this.onPressed,
    this.variant = TikumButtonVariant.primary,
    this.size = TikumButtonSize.large,
    this.icon,
    this.expand = true,
    this.busy = false,
    this.done = false,
    this.doneLabel,
    this.progress,
    this.progressLabel,
  });

  /// How far a known piece of work is (an upload), 0 to 1: the button fills
  /// from the left and says [progressLabel]. Null: no such work.
  final double? progress;
  final String? progressLabel;

  final String label;
  final String? semanticLabel;
  final VoidCallback? onPressed;
  final TikumButtonVariant variant;
  final TikumButtonSize size;
  final TikumIcons? icon;
  final bool expand;
  final bool busy;
  final bool done;

  /// What the button says once [done], e.g. "Copied" for "Copy link". Null:
  /// only the check shows and a screen reader still hears [label].
  final String? doneLabel;

  /// Whether [label] fits a large button [width] wide on one line at the
  /// current text size.
  static bool labelFits(BuildContext context, String label, double width) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: _largeLabel),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final fits = painter.width + _largePadding.horizontal <= width;
    painter.dispose();
    return fits;
  }

  static final _largeLabel = TikumText.body15Medium.copyWith(height: 20 / 15);
  static const _largePadding = EdgeInsets.symmetric(
    vertical: 14,
    horizontal: 20,
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final _Look target = switch (variant) {
      TikumButtonVariant.primary => (
        fill: colors.ink,
        ink: colors.onInk,
        edge: colors.border.withValues(alpha: 0),
      ),
      TikumButtonVariant.secondary => (
        fill: colors.surface,
        ink: colors.ink,
        edge: colors.border,
      ),
      TikumButtonVariant.destructive => (
        fill: TikumColors.alert,
        ink: TikumColors.onColor,
        edge: colors.border.withValues(alpha: 0),
      ),
      TikumButtonVariant.secondaryDestructive => (
        fill: colors.surface,
        ink: colors.alertText,
        edge: colors.border,
      ),
    };

    if (progress case final progress? when !done) {
      return _ProgressFace(
        progress: progress,
        label: progressLabel ?? label,
        empty: colors.surfaceMuted,
        fill: target.fill,
        onEmpty: colors.ink,
        onFill: target.ink,
      );
    }

    final bool small = size == TikumButtonSize.small;
    final double radius = small ? 16 : 24;
    final EdgeInsets padding = switch (size) {
      TikumButtonSize.large => _largePadding,
      TikumButtonSize.medium => const EdgeInsets.symmetric(
        vertical: 12,
        horizontal: 20,
      ),
      TikumButtonSize.small => const EdgeInsets.symmetric(
        vertical: 7,
        horizontal: 14,
      ),
    };
    final TextStyle textStyle = small
        ? TikumText.body13Medium.copyWith(height: 16 / 13)
        : _largeLabel;
    final enabled = onPressed != null;
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);

    final doneText = doneLabel;
    final relabelled = done && doneText != null;
    // The check alone, over a label that stays laid out.
    final checked = done && doneText == null;
    // The label stays laid out (just invisible) while busy or checked, so
    // the button keeps its size; the spinner or check floats over it.
    final hidden = busy || checked;
    final shownIcon = relabelled ? TikumIcons.check : icon;
    final shownText = relabelled ? doneText : label;

    Widget row(Color ink) => Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (shownIcon != null) ...[
          TikumIcon(shownIcon, size: small ? 15 : 18, color: ink),
          const SizedBox(width: 6),
        ],
        Flexible(
          // Large text that doesn't fit wraps to a second line instead of
          // cutting the label short; a small pill stays one line and a
          // single word whole, both by shrinking.
          child: small || !shownText.contains(' ')
              ? TikumFitLabel(
                  shownText,
                  semanticsLabel: shownText == label ? semanticLabel : null,
                  style: textStyle.copyWith(color: ink),
                )
              : Text(
                  shownText,
                  semanticsLabel: shownText == label ? semanticLabel : null,
                  style: textStyle.copyWith(color: ink),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
        ),
      ],
    );

    // A new label melts in over the old one, and a compact button takes its
    // width. Each label carries its own hidden state, so one that leaves
    // while hidden (Join under its check) stays hidden as it goes.
    Widget labelLayer(Color ink) => TikumAnimatedSize(
      duration: TikumMotion.of(context, TikumMotion.short),
      curve: TikumMotion.standard,
      child: AnimatedSwitcher(
        duration: fade,
        reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.center,
          children: [
            for (final old in previous)
              Positioned.fill(
                key: old.key,
                child: ExcludeSemantics(
                  child: OverflowBox(
                    // Only compact buttons shrink as their label changes.
                    maxWidth: expand ? null : double.infinity,
                    child: old,
                  ),
                ),
              ),
            ?current,
          ],
        ),
        child: AnimatedOpacity(
          key: ValueKey((shownText, shownIcon)),
          opacity: hidden ? 0 : 1,
          duration: fade,
          // The screen reader still hears the button's name.
          alwaysIncludeSemantics: true,
          child: row(ink),
        ),
      ),
    );

    // The spinner or the check, over the label; each fades out as it goes.
    Widget mark(Color ink) => AnimatedSwitcher(
      duration: fade,
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
      child: busy
          ? OverflowBox(
              key: const ValueKey('busy'),
              minWidth: 18,
              maxWidth: 18,
              minHeight: 18,
              maxHeight: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: ink),
            )
          : checked
          ? TweenAnimationBuilder<double>(
              key: const ValueKey('done'),
              tween: Tween(begin: 0, end: 1),
              duration: TikumMotion.of(context, TikumMotion.short),
              curve: TikumMotion.enter,
              builder: (context, t, child) => Opacity(
                opacity: t.clamp(0, 1),
                child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
              ),
              child: TikumIcon(
                TikumIcons.check,
                size: small ? 16 : 20,
                color: ink,
              ),
            )
          : const SizedBox.shrink(key: ValueKey('none')),
    );

    final Widget button = TweenAnimationBuilder<_Look>(
      tween: _LookTween(end: target),
      duration: fade,
      curve: TikumMotion.standard,
      builder: (context, look, _) => Material(
        color: look.fill,
        // The look above blends the outline; Material's own shape tween
        // would trail it.
        animationDuration: Duration.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: look.edge),
        ),
        child: InkWell(
          onTap: busy || done ? null : onPressed,
          child: Padding(
            padding: padding,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                labelLayer(look.ink),
                Positioned.fill(child: ExcludeSemantics(child: mark(look.ink))),
              ],
            ),
          ),
        ),
      ),
    );

    final body = Semantics(
      button: true,
      // "Copied" and "Invited" are the only answer, so they're read out.
      liveRegion: relabelled,
      enabled: enabled && !busy && !done,
      value: busy
          ? 'Loading'
          : checked
          ? 'Done'
          : null,
      child: AnimatedOpacity(
        opacity: enabled || busy || done ? 1 : _disabledOpacity,
        duration: fade,
        child: doneText == null
            ? button
            : TikumPulse(on: done, radius: radius, child: button),
      ),
    );
    // 30px tall, so it takes taps around it too.
    return small ? TikumTouchTarget(child: body) : body;
  }
}

/// A label on one line that shrinks when it's too wide (large text), as tall
/// as it would be unshrunk, so the labels beside it stay in line. [style]
/// needs a size and a height.
class TikumFitLabel extends StatelessWidget {
  const TikumFitLabel(
    this.label, {
    super.key,
    required this.style,
    this.semanticsLabel,
  });

  final String label;
  final TextStyle style;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      // Whole pixels, as text is laid out.
      minHeight:
          (MediaQuery.textScalerOf(context).scale(style.fontSize!) *
                  style.height!)
              .floorToDouble(),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        label,
        semanticsLabel: semanticsLabel,
        style: style,
        maxLines: 1,
        softWrap: false,
      ),
    ),
  );
}

/// A large button as a progress bar: [fill] covers the left [progress] of
/// [empty], and the label is readable on both.
class _ProgressFace extends StatelessWidget {
  const _ProgressFace({
    required this.progress,
    required this.label,
    required this.empty,
    required this.fill,
    required this.onEmpty,
    required this.onFill,
  });

  final double progress;
  final String label;
  final Color empty, fill, onEmpty, onFill;

  @override
  Widget build(BuildContext context) {
    Widget face(Color background, Color ink) => ColoredBox(
      color: background,
      child: Center(
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TikumText.body15Medium.copyWith(color: ink, height: 20 / 15),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: false,
      label: label,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: progress.clamp(0, 1)),
          duration: TikumMotion.of(context, TikumMotion.press),
          builder: (context, shown, _) => Stack(
            children: [
              face(empty, onEmpty),
              Positioned.fill(
                child: ClipRect(
                  clipper: _FillClipper(AlwaysStoppedAnimation(shown)),
                  child: face(fill, onFill),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A destructive button that has to be held for [TikumMotion.hold] while it
/// fills. Let go early and it drains, with [hint] under it. For a screen
/// reader or a switch it is a normal button named [semanticLabel]: activating
/// it there is already deliberate.
///
/// The fill is the progress, so reduced motion keeps it at its full length
/// and only drops the drain.
class TikumHoldButton extends StatefulWidget {
  const TikumHoldButton({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.hint,
    required this.onConfirmed,
  });

  final String label;
  final String semanticLabel;
  final String hint;
  final VoidCallback onConfirmed;

  @override
  State<TikumHoldButton> createState() => _TikumHoldButtonState();
}

class _TikumHoldButtonState extends State<TikumHoldButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fill = AnimationController(
    vsync: this,
    duration: TikumMotion.hold,
    // With the phone's animations off a normal controller runs at 5% of its
    // length, and a tap would confirm.
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener(_onStatus);

  bool _hinting = false;
  bool _confirmed = false;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _confirm();
  }

  void _confirm() {
    if (_confirmed) return;
    _confirmed = true;
    TikumHaptics.success();
    widget.onConfirmed();
  }

  void _press() {
    if (_confirmed) return;
    setState(() => _hinting = false);
    _fill.forward();
  }

  void _release() {
    // A quick tap ends before the fill's first frame.
    if (_confirmed || !_fill.isForwardOrCompleted) return;
    _fill.animateBack(
      0,
      duration: TikumMotion.exitOf(context, TikumMotion.medium),
      curve: TikumMotion.standard,
    );
    setState(() => _hinting = true);
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = TikumText.body15Medium.copyWith(height: 20 / 15);
    Widget face(Color fill, Color ink) => ColoredBox(
      color: fill,
      child: Center(
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          // Large text wraps to a second line, as on [TikumButton].
          child: Text(
            widget.label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: style.copyWith(color: ink),
          ),
        ),
      ),
    );

    final button = Semantics(
      button: true,
      label: widget.semanticLabel,
      onTap: _confirm,
      excludeSemantics: true,
      child: Listener(
        // A finger that slides off has let go.
        onPointerMove: (event) {
          final box = context.findRenderObject();
          if (box is RenderBox &&
              !box.paintBounds
                  .inflate(24)
                  .contains(box.globalToLocal(event.position))) {
            _release();
          }
        },
        onPointerDown: (_) => _press(),
        onPointerUp: (_) => _release(),
        onPointerCancel: (_) => _release(),
        // Holds the gesture, so a scroll view behind it doesn't take it.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Stack(
              children: [
                face(
                  Color.alphaBlend(
                    TikumColors.alert.withValues(alpha: 0.18),
                    context.colors.surface,
                  ),
                  context.colors.alertText,
                ),
                Positioned.fill(
                  child: ClipRect(
                    clipper: _FillClipper(_fill),
                    child: face(TikumColors.alert, TikumColors.onColor),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        button,
        const SizedBox(height: 6),
        // Its line is always there, so the dialog doesn't jump.
        AnimatedOpacity(
          opacity: _hinting ? 1 : 0,
          duration: TikumMotion.fadeOf(context, TikumMotion.short),
          child: Semantics(
            liveRegion: _hinting,
            child: Text(
              widget.hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TikumText.body12.copyWith(color: context.colors.inkMuted),
            ),
          ),
        ),
      ],
    );
  }
}

/// The left [fill] part of a box.
class _FillClipper extends CustomClipper<Rect> {
  _FillClipper(this.fill) : super(reclip: fill);

  final Animation<double> fill;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fill.value, size.height);

  @override
  bool shouldReclip(_FillClipper oldClipper) => oldClipper.fill != fill;
}

/// The most a row's small button may take, [width] at normal text: it grows
/// with the text up to Extra large (1.3x), so the label still fits there,
/// and past that the row keeps its room for the name.
double tikumSlotWidth(BuildContext context, double width) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3).scale(width);

/// Text-only action with optional 16px icon. neutral = Ink muted, alert = alertText.
class TikumTextButton extends StatelessWidget {
  const TikumTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.tone = TikumTone.neutral,
    this.icon,
    this.flush = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final TikumTone tone;
  final TikumIcons? icon;

  /// No space before the label, so it lines up with the text above it.
  final bool flush;

  @override
  Widget build(BuildContext context) {
    final color = tone == TikumTone.alert
        ? context.colors.alertText
        : context.colors.inkMuted;
    final enabled = onPressed != null;

    final content = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: EdgeInsets.only(
              left: flush ? 0 : TikumSpace.sm,
              right: TikumSpace.sm,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  TikumIcon(icon!, size: 16, color: color),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    label,
                    style: TikumText.body14Medium.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: enabled,
      child: Opacity(opacity: enabled ? 1 : _disabledOpacity, child: content),
    );
  }
}

/// 42px round Surface button with a 20px icon. Tap target at least 48x48.
class TikumIconButton extends StatelessWidget {
  const TikumIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.semanticLabel,
  });

  final TikumIcons icon;
  final VoidCallback? onPressed;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;

    final visual = Material(
      color: context.colors.surface,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Center(child: TikumIcon(icon, size: 20)),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel,
      onTap: onPressed,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1 : _disabledOpacity,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: SizedBox(width: 48, height: 48, child: Center(child: visual)),
        ),
      ),
    );
  }
}
