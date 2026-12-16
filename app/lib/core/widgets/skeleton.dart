import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'card_grid.dart';
import 'rows.dart';
import 'ticket.dart';

/// One grey placeholder block of a loading skeleton, in the current mode's
/// surface colour, or the muted one on a skeleton card ([onCard]). [width]
/// null fills the available width.
class TikumSkeletonBox extends StatelessWidget {
  const TikumSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
    this.onCard = false,
  });

  final double? width;
  final double height;
  final double radius;
  final bool onCard;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width ?? double.infinity,
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: onCard ? context.colors.surfaceMuted : context.colors.surface,
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
  }
}

/// Sweeps one see-through highlight across everything painted below it, every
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
    // See-through, so the shapes on a skeleton card keep their own colours.
    final light = Theme.of(context).brightness == Brightness.light;
    final glow = context.colors.ink.withValues(alpha: light ? 0.04 : 0.07);
    final clear = glow.withValues(alpha: 0);
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) => LinearGradient(
          colors: [clear, glow, clear],
          stops: const [0.3, 0.5, 0.7],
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

/// A bar in place of one line of text in [style], and as tall as that line,
/// so a skeleton follows the text size like the page does.
class _Line extends StatelessWidget {
  const _Line(this.style, this.width, {this.onCard = true});

  final TextStyle style;
  final double width;
  final bool onCard;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Stack(
        children: [
          Text(' ', style: style),
          Positioned.fill(
            top: 3,
            bottom: 3,
            child: TikumSkeletonBox(height: 0, radius: 4, onCard: onCard),
          ),
        ],
      ),
    );
  }
}

/// The surface of a ticket: its colour and corners.
class _Ticket extends StatelessWidget {
  const _Ticket({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ColoredBox(color: context.colors.surface, child: child),
    );
  }
}

/// The tear line of a skeleton ticket, its dashes as quiet as the rest.
class _TearLine extends StatelessWidget {
  const _TearLine({this.vertical = false});

  final bool vertical;

  @override
  Widget build(BuildContext context) {
    return TikumPerforation(
      vertical: vertical,
      lineColor: context.colors.border,
    );
  }
}

/// In place of a [TikumSessionCard], and as large as one.
class TikumCardSkeleton extends StatelessWidget {
  const TikumCardSkeleton({super.key, this.width});

  /// [TikumSessionCard.width].
  final double? width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: _Ticket(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _Line(TikumText.tag12.copyWith(fontSize: 13), 56),
                    _Line(TikumText.tag12.copyWith(fontSize: 13), 72),
                  ],
                ),
              ),
            ),
            TikumSkeletonBox(
              height: TikumSessionCard.coverHeight(width),
              radius: 0,
              onCard: true,
            ),
            const _TearLine(),
            const Padding(
              padding: EdgeInsets.fromLTRB(10, 6, 10, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Line(TikumText.body13, 150),
                      _Line(TikumText.body12, 116),
                    ],
                  ),
                  _Line(TikumText.body13Medium, 96),
                  Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: _Line(TikumText.mono11, 128),
                  ),
                  _Line(TikumText.body12, 88),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A ticket with a photo [photoWidth] wide left of its [lines].
class _SideTicket extends StatelessWidget {
  const _SideTicket({
    required this.photoWidth,
    required this.minHeight,
    required this.padding,
    required this.spacing,
    required this.lines,
  });

  final double photoWidth;
  final double minHeight;

  /// Above and below the lines.
  final double padding;
  final double spacing;
  final List<Widget> lines;

  @override
  Widget build(BuildContext context) {
    return _Ticket(
      child: Stack(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: double.infinity,
              minHeight: minHeight,
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                photoWidth + 18,
                padding,
                12,
                padding,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: spacing,
                children: lines,
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: photoWidth,
            child: const TikumSkeletonBox(height: 0, radius: 0, onCard: true),
          ),
          Positioned(
            left: photoWidth,
            top: 0,
            bottom: 0,
            width: 14,
            child: const _TearLine(vertical: true),
          ),
        ],
      ),
    );
  }
}

/// In place of a [TikumSessionListRow], and as tall as one.
class TikumRowSkeleton extends StatelessWidget {
  const TikumRowSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const _SideTicket(
      photoWidth: 84,
      minHeight: 84,
      padding: 12,
      spacing: 5,
      lines: [
        _Line(TikumText.title16, 148),
        _Line(TikumText.body12, 184),
        _Line(TikumText.body12Medium, 132),
      ],
    );
  }
}

/// In place of a Discover category tile, and as tall as one.
class TikumTileSkeleton extends StatelessWidget {
  const TikumTileSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const _SideTicket(
      photoWidth: 112,
      minHeight: 80,
      padding: 10,
      spacing: 3,
      lines: [_Line(TikumText.title16, 96), _Line(TikumText.body12, 168)],
    );
  }
}

/// In place of one of Home's category stubs, and as large as one.
class TikumStubSkeleton extends StatelessWidget {
  const TikumStubSkeleton({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: _Ticket(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TikumSkeletonBox(
              height: TikumCarousel.stubPhotoHeight(width),
              radius: 0,
              onCard: true,
            ),
            const _TearLine(),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _Line(TikumText.tag12.copyWith(fontSize: 13), 60),
            ),
          ],
        ),
      ),
    );
  }
}

/// Which page [BrowseLoading] stands in for.
enum BrowseLoadingLayout {
  /// Home: Your tickets, Browse by category and two carousels.
  home,

  /// The results of a category or a search: the count, then session cards.
  results,

  /// Sessions: days with session rows.
  rows,

  /// Discover: the category tiles.
  tiles,
}

/// Shimmering skeleton shown while a list loads, announced as "Loading". It
/// has the margins, gaps and sizes of the page it stands in for, so the page
/// doesn't move when it arrives (test/loading_layout_test.dart).
class BrowseLoading extends StatelessWidget {
  const BrowseLoading({super.key, required this.layout});

  final BrowseLoadingLayout layout;

  @override
  Widget build(BuildContext context) {
    final padding = switch (layout) {
      BrowseLoadingLayout.home ||
      BrowseLoadingLayout.rows => const EdgeInsets.fromLTRB(16, 8, 16, 0),
      // The page around these has the margins.
      BrowseLoadingLayout.results ||
      BrowseLoadingLayout.tiles => EdgeInsets.zero,
    };
    return Semantics(
      container: true,
      label: 'Loading',
      child: ExcludeSemantics(
        child: UnconstrainedBox(
          constrainedAxis: Axis.horizontal,
          alignment: Alignment.topCenter,
          clipBehavior: Clip.hardEdge,
          child: TikumShimmer(
            child: Padding(
              padding: padding,
              child: switch (layout) {
                BrowseLoadingLayout.home => const _HomeSkeleton(),
                BrowseLoadingLayout.results => const _ResultsSkeleton(),
                BrowseLoadingLayout.rows => const _DaysSkeleton(),
                BrowseLoadingLayout.tiles => TikumCardGrid(
                  minColumnWidth: TikumCardGrid.rowWidth,
                  spacing: 10,
                  children: List.filled(7, const TikumTileSkeleton()),
                ),
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  /// A section title [titleWidth] wide over [child].
  Widget _section(double titleWidth, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [_Line(TikumText.title18, titleWidth, onCard: false), child],
  );

  Widget _carousel(List<Widget> children) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    physics: const NeverScrollableScrollPhysics(),
    clipBehavior: Clip.none,
    child: Row(spacing: TikumCarousel.spacing, children: children),
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        // Enough of each to fill a tablet.
        final stubs = List.filled(
          7,
          TikumStubSkeleton(width: TikumCarousel.stubWidth(width)),
        );
        final cards = List.filled(
          5,
          TikumCardSkeleton(width: TikumCarousel.cardWidth(width)),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: TikumCarousel.sectionSpacing,
          children: [
            _section(
              104,
              TikumCardGrid(
                minColumnWidth: TikumCardGrid.rowWidth,
                fillRow: true,
                children: List.filled(2, const TikumRowSkeleton()),
              ),
            ),
            _section(160, _carousel(stubs)),
            _section(188, _carousel(cards)),
            _section(140, _carousel(cards)),
          ],
        );
      },
    );
  }
}

class _ResultsSkeleton extends StatelessWidget {
  const _ResultsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        const _Line(TikumText.body13, 72, onCard: false),
        TikumCardGrid(children: List.filled(4, const TikumCardSkeleton())),
      ],
    );
  }
}

class _DaysSkeleton extends StatelessWidget {
  const _DaysSkeleton();

  @override
  Widget build(BuildContext context) {
    final day = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        // As tall as a day's header.
        const SizedBox(
          width: 136,
          child: Stack(
            children: [
              TikumDateHeader(title: ' ', date: ' '),
              Positioned.fill(
                top: 3,
                bottom: 3,
                child: TikumSkeletonBox(height: 0, radius: 4),
              ),
            ],
          ),
        ),
        const TikumRowSkeleton(),
        const TikumRowSkeleton(),
      ],
    );
    return Column(spacing: 22, children: List.filled(3, day));
  }
}
