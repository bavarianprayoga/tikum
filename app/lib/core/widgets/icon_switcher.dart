import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';

/// Melts one icon into the next when [value] changes (short): the old one
/// blurs and shrinks out while the new one sharpens in. Under reduced motion
/// it only fades.
class TikumIconSwitcher extends StatelessWidget {
  const TikumIconSwitcher({
    super.key,
    required this.value,
    required this.child,
    this.alignment = Alignment.center,
  });

  /// What [child] shows; a change of it starts the change.
  final Object? value;
  final Widget child;
  final AlignmentGeometry alignment;

  static const double _smallest = 0.6;
  static const double _blur = 3;

  @override
  Widget build(BuildContext context) {
    final key = ValueKey<Object?>(value);
    final reduced = TikumMotion.reduced(context);
    return AnimatedSwitcher(
      duration: TikumMotion.fadeOf(context, TikumMotion.short),
      reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
      switchInCurve: TikumMotion.standard,
      switchOutCurve: TikumMotion.standard,
      layoutBuilder: (current, previous) =>
          Stack(alignment: alignment, children: [...previous, ?current]),
      transitionBuilder: (child, animation) {
        // The leaving icon takes no taps and isn't read out.
        final leaving = child.key != key;
        return IgnorePointer(
          ignoring: leaving,
          child: ExcludeSemantics(
            excluding: leaving,
            child: AnimatedBuilder(
              animation: animation,
              child: child,
              builder: (context, child) {
                final t = animation.value;
                final blur = reduced ? 0.0 : _blur * (1 - t);
                return Opacity(
                  opacity: t,
                  child: Transform.scale(
                    scale: reduced ? 1 : _smallest + (1 - _smallest) * t,
                    child: ImageFiltered(
                      enabled: blur > 0,
                      imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                      child: child,
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
      child: KeyedSubtree(key: key, child: child),
    );
  }
}
