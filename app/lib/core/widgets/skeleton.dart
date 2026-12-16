import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'card_grid.dart';

/// One grey placeholder block of a loading skeleton, in the current mode's
/// surface colour. [width] null fills the available width.
class TikumSkeletonBox extends StatelessWidget {
  const TikumSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width ?? double.infinity,
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.surface,
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
  }
}

/// Sweeps one highlight across every [TikumSkeletonBox] below it, every
/// 1300 ms. Still when the phone asks for less motion or tickers are off.
class TikumShimmer extends StatefulWidget {
  const TikumShimmer({super.key, required this.child});

  final Widget child;

  @override
  State<TikumShimmer> createState() => _TikumShimmerState();
}

class _TikumShimmerState extends State<TikumShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );

  bool _running = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final run =
        !TikumMotion.reduced(context) && TickerMode.valuesOf(context).enabled;
    if (run == _running) return;
    _running = run;
    if (run) {
      _controller.repeat();
    } else {
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_running) return widget.child;
    final colors = context.colors;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) => LinearGradient(
          colors: [colors.surface, colors.surfaceMuted, colors.surface],
          stops: const [0.35, 0.5, 0.65],
          transform: _SlideGradient(_controller.value),
        ).createShader(bounds),
        child: child,
      ),
    );
  }
}

/// Moves the shimmer gradient from fully left of the bounds to fully right.
class _SlideGradient extends GradientTransform {
  const _SlideGradient(this.t);

  final double t;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (2 * t - 1), 0, 0);
}

/// Which placeholder shapes [BrowseLoading] draws.
enum BrowseLoadingLayout {
  /// Section titles, a hero card and a row of session cards (Home, Category,
  /// search results).
  cards,

  /// A day header and session rows (Sessions).
  rows,

  /// Category tiles (Discover).
  tiles,
}

/// Shimmering skeleton shown while a list loads, announced as "Loading".
class BrowseLoading extends StatelessWidget {
  const BrowseLoading({super.key, this.layout = BrowseLoadingLayout.cards});

  final BrowseLoadingLayout layout;

  @override
  Widget build(BuildContext context) {
    final padding = switch (layout) {
      BrowseLoadingLayout.tiles => EdgeInsets.zero,
      _ => const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    };
    return Semantics(
      container: true,
      label: 'Loading',
      child: ExcludeSemantics(
        child: Padding(
          padding: padding,
          child: UnconstrainedBox(
            constrainedAxis: Axis.horizontal,
            alignment: Alignment.topCenter,
            clipBehavior: Clip.hardEdge,
            child: TikumShimmer(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _boxes(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _boxes() => switch (layout) {
    BrowseLoadingLayout.cards => const [
      TikumSkeletonBox(width: 140, height: 20),
      SizedBox(height: 16),
      TikumSkeletonBox(height: 168, radius: 14),
      SizedBox(height: 24),
      TikumSkeletonBox(width: 130, height: 20),
      SizedBox(height: 12),
      UnconstrainedBox(
        constrainedAxis: Axis.vertical,
        alignment: Alignment.centerLeft,
        clipBehavior: Clip.hardEdge,
        child: Row(
          children: [
            TikumSkeletonBox(width: 240, height: 300, radius: 14),
            SizedBox(width: 12),
            TikumSkeletonBox(width: 240, height: 300, radius: 14),
          ],
        ),
      ),
    ],
    BrowseLoadingLayout.rows => const [
      TikumSkeletonBox(width: 160, height: 20),
      SizedBox(height: 16),
      TikumSkeletonBox(height: 84, radius: 14),
      SizedBox(height: 10),
      TikumSkeletonBox(height: 84, radius: 14),
      SizedBox(height: 10),
      TikumSkeletonBox(height: 84, radius: 14),
    ],
    BrowseLoadingLayout.tiles => [
      TikumCardGrid(
        minColumnWidth: TikumCardGrid.rowWidth,
        spacing: 10,
        children: [
          for (var i = 0; i < 5; i++)
            const TikumSkeletonBox(height: 72, radius: 12),
        ],
      ),
    ],
  };
}
