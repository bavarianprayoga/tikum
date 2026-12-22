import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/tikum_api.dart' show connectionErrorMessage;
import '../../core/motion.dart';
import '../../core/theme.dart';

/// One auth request at a time: [submitting] is true while it runs (pass
/// `submitting ? null : handler` to the buttons, and [running] as the
/// spinner of the one that was tapped), and a failure that is not an answer
/// from the server reaches [onError] as [connectionErrorMessage].
mixin SubmitOnce<T extends StatefulWidget> on State<T> {
  bool submitting = false;

  /// The request worked and the screen is about to change: the button shows
  /// a check.
  bool submitted = false;
  Object? _button;

  /// Whether [button]'s request is running.
  bool running([Object? button]) =>
      submitting && !submitted && _button == button;

  /// Shows the check for a moment; call it before leaving the screen.
  Future<void> showSubmitted() async {
    setState(() => submitted = true);
    await Future<void>.delayed(TikumMotion.doneHold);
  }

  /// [button] tells the screen's buttons apart; the main one leaves it out.
  Future<void> submit(
    Future<void> Function() action, {
    required void Function(String message) onError,
    Object? button,
  }) async {
    if (submitting) return;
    setState(() {
      submitting = true;
      submitted = false;
      _button = button;
    });
    try {
      await action();
    } on Exception {
      if (mounted) onError(connectionErrorMessage);
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }
}

/// Logo/I Mark + Logo/D Wordmark (Figma "Logo" page): mark 48, gap 9,
/// wordmark 28, centred. At this ratio the mark's ink is about 1.4x the
/// wordmark's ascender height and the strokes are close in weight (3.9 vs
/// 4.5px). The purple dot also lines up with the middle of the x-height.
/// Figma's Logo/I Lockup (56 / 7 / 25) made the mark too big for the text.
/// The arrows and letters take the theme's ink. The dots are brand violet, in
/// the shade of the mode, and don't follow the accent preset.
class TikumLogo extends StatelessWidget {
  const TikumLogo({super.key});

  @override
  Widget build(BuildContext context) {
    final ink = SvgTheme(currentColor: context.colors.ink);
    final dots = LogoDots(Theme.of(context).brightness);
    return Semantics(
      label: 'Tikum',
      header: true,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.asset(
            'assets/brand/mark.svg',
            height: 48,
            theme: ink,
            colorMapper: dots,
          ),
          const SizedBox(width: 9),
          SvgPicture.asset(
            'assets/brand/wordmark.svg',
            height: 28,
            theme: ink,
            colorMapper: dots,
          ),
        ],
      ),
    );
  }
}

/// The logo files are drawn with the light mode's violet dots; on the dark
/// canvas they turn lavender, like the default accent.
class LogoDots extends ColorMapper {
  const LogoDots(this.brightness);

  final Brightness brightness;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => brightness == Brightness.dark && color == TikumAccent.violet.deep
      ? TikumAccent.violet.light
      : color;

  // By value: flutter_svg caches a parsed picture by its mapper.
  @override
  bool operator ==(Object other) =>
      other is LogoDots && other.brightness == brightness;

  @override
  int get hashCode => brightness.hashCode;
}

/// Line, "or", line (gap 12).
class TikumOrDivider extends StatelessWidget {
  const TikumOrDivider({super.key, this.label = 'or'});

  final String label;

  @override
  Widget build(BuildContext context) {
    final line = Expanded(
      child: SizedBox(
        height: 1,
        child: ColoredBox(color: context.colors.borderStrong),
      ),
    );
    return Row(
      children: [
        line,
        const SizedBox(width: 12),
        Text(
          label,
          style: TikumText.body13.copyWith(color: context.colors.inkMuted),
        ),
        const SizedBox(width: 12),
        line,
      ],
    );
  }
}

/// Centred "Don't have an account? Sign up" row; the link is tappable.
class TikumAuthFooter extends StatelessWidget {
  const TikumAuthFooter({
    super.key,
    required this.prompt,
    required this.link,
    this.onLink,
  });

  final String prompt;
  final String link;
  final VoidCallback? onLink;

  static const _radius = BorderRadius.all(Radius.circular(8));

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: Text(
            prompt,
            style: TikumText.body14.copyWith(color: context.colors.inkMuted),
          ),
        ),
        const SizedBox(width: 4),
        Semantics(
          button: true,
          enabled: onLink != null,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: _radius,
              onTap: onLink,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(link, style: TikumText.body14SemiBold),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Google's "G" logo (Google Identity branding guidelines), 48 × 48.
const String _googleLogo =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">'
    '<path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>'
    '<path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>'
    '<path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>'
    '<path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>'
    '</svg>';

/// "Sign in with Google" as Google's light button in both themes: white
/// fill, #747775 outline, #1F1F1F label and the full-colour "G" (Google
/// Identity: branding guidelines), at the height of [TikumButton].
class TikumGoogleButton extends StatelessWidget {
  const TikumGoogleButton({
    super.key,
    required this.onPressed,
    this.label = 'Sign in with Google',
    this.busy = false,
  });

  final VoidCallback? onPressed;
  final String label;

  /// Google's window is open or its answer is on the way: a spinner stands
  /// in for the logo.
  final bool busy;

  static const _radius = BorderRadius.all(Radius.circular(24));

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      value: busy ? 'Loading' : null,
      onTap: onPressed,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled || busy ? 1 : 0.4,
        child: Material(
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: const RoundedRectangleBorder(
            borderRadius: _radius,
            side: BorderSide(color: Color(0xFF747775)),
          ),
          child: InkWell(
            borderRadius: _radius,
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy)
                    const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF1F1F1F),
                      ),
                    )
                  else
                    SvgPicture.string(_googleLogo, width: 20, height: 20),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TikumText.body15Medium.copyWith(
                        height: 20 / 15,
                        color: const Color(0xFF1F1F1F),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One step of a multi-step screen to the next (sign-in, onboarding) as a
/// shared-axis move: the new step slides 30 dp in from the right and fades
/// in while the old one leaves to the left (medium); [forward] false runs
/// it the other way. Each step needs its own key.
class TikumStepSwitcher extends StatelessWidget {
  const TikumStepSwitcher({
    super.key,
    required this.forward,
    required this.child,
  });

  final bool forward;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final sign = forward ? 1.0 : -1.0;
    return AnimatedSwitcher(
      duration: TikumMotion.of(context, TikumMotion.medium),
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.medium),
      switchInCurve: TikumMotion.standard,
      switchOutCurve: TikumMotion.standard,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (step, animation) {
        final incoming = step.key == child.key;
        final dx = incoming ? sign * 30 : -sign * 30;
        return IgnorePointer(
          ignoring: !incoming,
          child: ExcludeSemantics(
            excluding: !incoming,
            child: FadeTransition(
              opacity: animation,
              child: AnimatedBuilder(
                animation: animation,
                builder: (context, step) => Transform.translate(
                  offset: Offset(dx * (1 - animation.value), 0),
                  child: step,
                ),
                child: step,
              ),
            ),
          ),
        );
      },
      child: child,
    );
  }
}
