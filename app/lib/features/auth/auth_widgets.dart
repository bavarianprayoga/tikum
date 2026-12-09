import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/tikum_api.dart' show connectionErrorMessage;
import '../../core/theme.dart';

/// [path] with the current page's query, so switching between Login and
/// Sign up keeps `?from=`: the link opened signed out (`authRedirect`).
String withCurrentQuery(BuildContext context, String path) {
  final query = GoRouterState.of(context).uri.query;
  return query.isEmpty ? path : '$path?$query';
}

/// One auth request at a time: [submitting] is true while it runs (pass
/// `submitting ? null : handler` to the buttons), and a failure that is not
/// an answer from the server reaches [onError] as [connectionErrorMessage].
mixin SubmitOnce<T extends StatefulWidget> on State<T> {
  bool submitting = false;

  Future<void> submit(
    Future<void> Function() action, {
    required void Function(String message) onError,
  }) async {
    if (submitting) return;
    setState(() => submitting = true);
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
/// The arrows and letters take the theme's ink; the dots stay accent purple.
class TikumLogo extends StatelessWidget {
  const TikumLogo({super.key});

  @override
  Widget build(BuildContext context) {
    final ink = SvgTheme(currentColor: context.colors.ink);
    return Semantics(
      label: 'Tikum',
      header: true,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.asset('assets/brand/mark.svg', height: 48, theme: ink),
          const SizedBox(width: 9),
          SvgPicture.asset('assets/brand/wordmark.svg', height: 28, theme: ink),
        ],
      ),
    );
  }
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

/// Secondary large pill with a "G" mark: "Continue with Google".
class TikumGoogleButton extends StatelessWidget {
  const TikumGoogleButton({
    super.key,
    required this.onPressed,
    this.label = 'Continue with Google',
  });

  final VoidCallback? onPressed;
  final String label;

  static const _radius = BorderRadius.all(Radius.circular(24));

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Material(
          color: context.colors.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: _radius,
            side: BorderSide(color: context.colors.border),
          ),
          child: InkWell(
            borderRadius: _radius,
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 18,
                    height: 20,
                    child: Center(
                      child: Text(
                        'G',
                        style: TikumText.body15Medium.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TikumText.body15Medium.copyWith(height: 20 / 15),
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
