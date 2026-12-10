import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'icon.dart';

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
class TikumButton extends StatelessWidget {
  const TikumButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = TikumButtonVariant.primary,
    this.size = TikumButtonSize.large,
    this.icon,
    this.expand = true,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final TikumButtonVariant variant;
  final TikumButtonSize size;
  final TikumIcons? icon;
  final bool expand;
  final bool busy;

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

    final labelRow = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          TikumIcon(icon!, size: 18, color: labelColor),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            label,
            style: textStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );

    final button = Material(
      color: fill,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: outlined ? BorderSide(color: colors.border) : BorderSide.none,
      ),
      child: InkWell(
        onTap: busy ? null : onPressed,
        child: Padding(
          padding: padding,
          // The label stays laid out (just invisible) while busy, so the
          // button keeps its idle size; the spinner floats over it.
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              AnimatedOpacity(
                opacity: busy ? 0 : 1,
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
            ],
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: enabled && !busy,
      value: busy ? 'Loading' : null,
      child: AnimatedOpacity(
        opacity: enabled || busy ? 1 : _disabledOpacity,
        duration: fade,
        child: button,
      ),
    );
  }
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
