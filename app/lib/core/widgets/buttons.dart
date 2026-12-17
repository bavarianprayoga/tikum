import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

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

/// Pill button. expand = fill parent width. onPressed null = disabled
/// (whole button at 40% opacity). busy = working: a spinner replaces the
/// label at the same size, taps are ignored, and the button is not dimmed.
/// done = it worked: a check, with [doneLabel] when there is one, and the
/// button isn't dimmed either; with a [doneLabel] it also pulses once. A
/// screen that closes next shows the check for [TikumMotion.doneHold].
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

  @override
  Widget build(BuildContext context) {
    final Color fill;
    final Color labelColor;
    final bool outlined;
    final colors = context.colors;
    switch (variant) {
      case TikumButtonVariant.primary:
        fill = colors.ink;
        labelColor = colors.onInk;
        outlined = false;
      case TikumButtonVariant.secondary:
        fill = colors.surface;
        labelColor = colors.ink;
        outlined = true;
      case TikumButtonVariant.destructive:
        fill = TikumColors.alert;
        labelColor = TikumColors.onColor;
        outlined = false;
      case TikumButtonVariant.secondaryDestructive:
        fill = colors.surface;
        labelColor = TikumColors.alert;
        outlined = true;
    }

    if (progress case final progress? when !done) {
      return _ProgressFace(
        progress: progress,
        label: progressLabel ?? label,
        empty: colors.surfaceMuted,
        fill: fill,
        onEmpty: colors.ink,
        onFill: labelColor,
      );
    }

    final bool small = size == TikumButtonSize.small;
    final double radius = small ? 16 : 24;
    final EdgeInsets padding = switch (size) {
      TikumButtonSize.large => const EdgeInsets.symmetric(
        vertical: 14,
        horizontal: 20,
      ),
      TikumButtonSize.medium => const EdgeInsets.symmetric(
        vertical: 12,
        horizontal: 20,
      ),
      TikumButtonSize.small => const EdgeInsets.symmetric(
        vertical: 7,
        horizontal: 14,
      ),
    };
    final TextStyle textStyle =
        (small ? TikumText.body13Medium : TikumText.body15Medium).copyWith(
          color: labelColor,
          height: small ? 16 / 13 : 20 / 15,
        );
    final enabled = onPressed != null;
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);

    Widget row(TikumIcons? icon, String text) => Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          TikumIcon(icon, size: small ? 15 : 18, color: labelColor),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            text,
            semanticsLabel: text == label ? semanticLabel : null,
            style: textStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );

    final doneText = doneLabel;
    final relabelled = done && doneText != null;
    // The done label melts in over the old one, and the button takes its
    // width.
    final labelRow = doneText == null
        ? row(icon, label)
        : TikumAnimatedSize(
            duration: TikumMotion.of(context, TikumMotion.short),
            curve: TikumMotion.standard,
            child: AnimatedSwitcher(
              duration: fade,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.center,
                children: [
                  for (final old in previous)
                    Positioned.fill(
                      key: old.key,
                      child: ExcludeSemantics(
                        child: OverflowBox(
                          maxWidth: double.infinity,
                          child: old,
                        ),
                      ),
                    ),
                  ?current,
                ],
              ),
              child: KeyedSubtree(
                key: ValueKey(relabelled),
                child: relabelled
                    ? row(TikumIcons.check, doneText)
                    : row(icon, label),
              ),
            ),
          );
    // The check alone, over a label that stays laid out.
    final checked = done && doneText == null;

    final Widget button = Material(
      color: fill,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: outlined ? BorderSide(color: colors.border) : BorderSide.none,
      ),
      child: InkWell(
        onTap: busy || done ? null : onPressed,
        child: Padding(
          padding: padding,
          // The label stays laid out (just invisible) while busy, so the
          // button keeps its idle size; the spinner floats over it.
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              AnimatedOpacity(
                opacity: busy || checked ? 0 : 1,
                duration: fade,
                // The screen reader still hears the button's name.
                alwaysIncludeSemantics: true,
                child: labelRow,
              ),
              if (busy)
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: OverflowBox(
                      minWidth: 18,
                      maxWidth: 18,
                      minHeight: 18,
                      maxHeight: 18,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: fade,
                        builder: (context, value, child) =>
                            Opacity(opacity: value, child: child),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: labelColor,
                        ),
                      ),
                    ),
                  ),
                ),
              if (checked && !busy)
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: Center(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: fade,
                        curve: TikumMotion.enter,
                        builder: (context, t, child) => Opacity(
                          opacity: t.clamp(0, 1),
                          child: Transform.scale(
                            scale: TikumMotion.reduced(context)
                                ? 1
                                : 0.6 + 0.4 * t,
                            child: child,
                          ),
                        ),
                        child: TikumIcon(
                          TikumIcons.check,
                          size: small ? 16 : 20,
                          color: labelColor,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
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
/// The fill is the progress, so reduced motion keeps it and only drops the
/// drain.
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
  )..addStatusListener(_onStatus);

  bool _hinting = false;
  bool _confirmed = false;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _confirm();
  }

  void _confirm() {
    if (_confirmed) return;
    _confirmed = true;
    HapticFeedback.mediumImpact();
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
      duration: TikumMotion.of(context, const Duration(milliseconds: 200)),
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
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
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

/// Text-only action with optional 16px icon. neutral = Ink muted, alert = Alert.
class TikumTextButton extends StatelessWidget {
  const TikumTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.tone = TikumTone.neutral,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final TikumTone tone;
  final TikumIcons? icon;

  @override
  Widget build(BuildContext context) {
    final color = tone == TikumTone.alert
        ? TikumColors.alert
        : context.colors.inkMuted;
    final enabled = onPressed != null;

    final content = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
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
