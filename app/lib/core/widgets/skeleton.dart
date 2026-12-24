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
  late final _controller = AnimationController(vsync: this);

  bool _running = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final period = TikumMotion.of(context, TikumMotion.shimmer);
    final run = period != Duration.zero && TickerMode.valuesOf(context).enabled;
    if (run == _running) return;
    _running = run;
    if (run) {
      _controller.repeat(period: period);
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
        _Line(TikumText.body12, 96),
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
      spacing: TikumSpace.xs,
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
      BrowseLoadingLayout.rows => TikumInsets.pageAboveBar.copyWith(top: 0),
      BrowseLoadingLayout.home => TikumInsets.pageAboveBar.copyWith(
        top: TikumSpace.xl,
      ),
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
    spacing: TikumSpace.sm,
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
          spacing: TikumSpace.xl,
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
      spacing: TikumSpace.sm,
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
      children: [
        // As tall as a day's header.
        const SizedBox(
          width: 136,
          child: Stack(
            children: [
              TikumDateHeader(title: ' ', date: ' '),
              Positioned.fill(
                top: TikumSpace.xl + 3,
                bottom: TikumSpace.sm + 3,
                child: TikumSkeletonBox(height: 0, radius: 4),
              ),
            ],
          ),
        ),
        const TikumRowSkeleton(),
        const SizedBox(height: TikumSpace.sm),
        const TikumRowSkeleton(),
      ],
    );
    return Column(children: List.filled(3, day));
  }
}

/// [child]'s grey shapes, shimmering and announced as "Loading".
class _Loading extends StatelessWidget {
  const _Loading({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Loading',
    child: ExcludeSemantics(child: TikumShimmer(child: child)),
  );
}

/// A grey circle in place of an avatar.
class _Circle extends StatelessWidget {
  const _Circle(this.size, {this.onCard = true});

  final double size;
  final bool onCard;

  @override
  Widget build(BuildContext context) => TikumSkeletonBox(
    width: size,
    height: size,
    radius: size / 2,
    onCard: onCard,
  );
}

/// The rows a [TikumRowsSkeleton] can stand in for.
enum TikumRowKind {
  /// [TikumUserRow].
  person,

  /// A chat in Messages or Forward to.
  chat,

  /// A message request.
  request,

  /// A notification.
  notification,

  /// [TikumSessionListRow].
  ticket,
}

/// Rows of grey shapes while a list loads, each as tall as the real row, so
/// nothing moves when the list arrives. With [title] there's a line above
/// them in place of a section title.
class TikumRowsSkeleton extends StatelessWidget {
  const TikumRowsSkeleton(
    this.kind, {
    super.key,
    this.count = 7,
    this.title = false,
  });

  final TikumRowKind kind;
  final int count;
  final bool title;

  /// The gap under each row.
  static double gapOf(TikumRowKind kind) => switch (kind) {
    TikumRowKind.person => 0,
    TikumRowKind.notification => TikumSpace.lg,
    TikumRowKind.chat ||
    TikumRowKind.request ||
    TikumRowKind.ticket => TikumSpace.sm,
  };

  Widget _row() => switch (kind) {
    TikumRowKind.person => const _PersonSkeleton(),
    TikumRowKind.chat => const _ChatSkeleton(),
    TikumRowKind.request => const _RequestSkeleton(),
    TikumRowKind.notification => const _NotificationSkeleton(),
    TikumRowKind.ticket => const TikumRowSkeleton(),
  };

  @override
  Widget build(BuildContext context) {
    return _Loading(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title) ...[
            const SizedBox(height: TikumSpace.xl),
            const Align(
              alignment: Alignment.centerLeft,
              child: _Line(TikumText.title18, 104, onCard: false),
            ),
            const SizedBox(height: TikumSpace.sm),
          ],
          for (var i = 0; i < count; i++)
            Padding(
              padding: EdgeInsets.only(bottom: gapOf(kind)),
              child: _row(),
            ),
        ],
      ),
    );
  }
}

/// An avatar and two lines, on the page itself.
class _PersonSkeleton extends StatelessWidget {
  const _PersonSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 65),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.colors.border)),
      ),
      child: const Row(
        spacing: 12,
        children: [
          _Circle(44, onCard: false),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: TikumSpace.xs,
            children: [
              _Line(TikumText.body15Medium, 124, onCard: false),
              _Line(TikumText.body12, 168, onCard: false),
            ],
          ),
        ],
      ),
    );
  }
}

/// An avatar and two lines on a card.
class _CardRow extends StatelessWidget {
  const _CardRow({required this.second, this.spacing = TikumSpace.xs});

  final TextStyle second;
  final double spacing;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 12,
    children: [
      const _Circle(44),
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: spacing,
        children: [const _Line(TikumText.title16, 132), _Line(second, 176)],
      ),
    ],
  );
}

class _ChatSkeleton extends StatelessWidget {
  const _ChatSkeleton();

  @override
  Widget build(BuildContext context) => const _Ticket(
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: _CardRow(second: TikumText.body14),
    ),
  );
}

class _RequestSkeleton extends StatelessWidget {
  const _RequestSkeleton();

  @override
  Widget build(BuildContext context) => const _Ticket(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(14, 14, 14, 12),
          child: Column(
            spacing: TikumSpace.sm,
            children: [
              _CardRow(second: TikumText.body13, spacing: 0),
              TikumSkeletonBox(height: 41, radius: 14, onCard: true),
            ],
          ),
        ),
        _TearLine(),
        SizedBox(height: 52),
      ],
    ),
  );
}

class _NotificationSkeleton extends StatelessWidget {
  const _NotificationSkeleton();

  @override
  Widget build(BuildContext context) => const _SideTicket(
    photoWidth: 56,
    minHeight: 0,
    padding: 12,
    spacing: 4,
    lines: [
      _Line(TikumText.title16, 148),
      // The message: two lines.
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_Line(TikumText.body14, 208), _Line(TikumText.body14, 132)],
      ),
    ],
  );
}

/// In place of my profile: the pass, then two sections.
class TikumProfileSkeleton extends StatelessWidget {
  const TikumProfileSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    const stat = Column(
      mainAxisSize: MainAxisSize.min,
      children: [_Line(TikumText.title18Bold, 52), _Line(TikumText.body12, 60)],
    );
    return const _Loading(
      child: Padding(
        padding: TikumInsets.page,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Ticket(
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.all(TikumSpace.lg),
                    child: Column(
                      spacing: TikumSpace.lg,
                      children: [
                        Row(
                          spacing: 14,
                          children: [
                            _Circle(72),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _Line(TikumText.title20, 148),
                                _Line(TikumText.body14, 84),
                              ],
                            ),
                          ],
                        ),
                        Row(
                          spacing: TikumSpace.md,
                          children: [
                            Expanded(
                              child: TikumSkeletonBox(
                                height: 44,
                                radius: 22,
                                onCard: true,
                              ),
                            ),
                            Expanded(
                              child: TikumSkeletonBox(
                                height: 44,
                                radius: 22,
                                onCard: true,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  _TearLine(),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      TikumSpace.sm,
                      TikumSpace.md,
                      TikumSpace.sm,
                      TikumSpace.lg,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [stat, stat, stat],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: TikumInsets.sectionHeader,
              child: _Line(TikumText.title18, 96, onCard: false),
            ),
            TikumRowSkeleton(),
          ],
        ),
      ),
    );
  }
}

/// In place of someone's profile: the photo, the name, three counts and two
/// buttons. [avatar], [name] and [handle] are shown when the list that
/// opened the page had them.
class TikumOtherProfileSkeleton extends StatelessWidget {
  const TikumOtherProfileSkeleton({
    super.key,
    this.avatar,
    this.name,
    this.handle,
  });

  /// 88 px, like the page's.
  final Widget? avatar;
  final String? name, handle;

  @override
  Widget build(BuildContext context) {
    Widget part(double height, {double radius = 12}) => Expanded(
      child: TikumSkeletonBox(height: height, radius: radius),
    );
    return Padding(
      padding: TikumInsets.page,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: TikumSpace.lg,
        children: [
          Column(
            children: [
              avatar ?? const TikumShimmer(child: _Circle(88, onCard: false)),
              const SizedBox(height: TikumSpace.lg),
              if (name case final name?)
                Text(
                  name,
                  textAlign: TextAlign.center,
                  style: TikumText.title20.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                )
              else
                const _Line(TikumText.title20, 156, onCard: false),
              const SizedBox(height: TikumSpace.xs),
              if (handle case final handle?)
                Text(
                  handle,
                  textAlign: TextAlign.center,
                  style: TikumText.body14.copyWith(
                    color: context.colors.inkMuted,
                  ),
                )
              else
                const _Line(TikumText.body14, 92, onCard: false),
            ],
          ),
          _Loading(
            child: Column(
              spacing: TikumSpace.lg,
              children: [
                Row(
                  spacing: TikumSpace.md,
                  children: [part(64), part(64), part(64)],
                ),
                Row(
                  spacing: TikumSpace.md,
                  children: [part(44, radius: 22), part(44, radius: 22)],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// In place of the session page: the ticket, the price and the first lines
/// under it.
class TikumSessionSkeleton extends StatelessWidget {
  const TikumSessionSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    const row = Row(
      spacing: 10,
      children: [
        _Circle(18),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Line(TikumText.body15Medium, 188),
            _Line(TikumText.body13, 140),
          ],
        ),
      ],
    );
    return const _Loading(
      child: Padding(
        padding: TikumInsets.pageAboveBar,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Ticket(
              child: Column(
                children: [
                  SizedBox(height: 40),
                  TikumSkeletonBox(height: 140, radius: 0, onCard: true),
                  _TearLine(),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 10,
                      children: [
                        TikumSkeletonBox(
                          width: 128,
                          height: 22,
                          radius: 6,
                          onCard: true,
                        ),
                        row,
                        row,
                        row,
                        _Line(TikumText.mono11, 120),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: TikumSpace.lg),
            TikumSkeletonBox(height: 84, radius: 12),
            Padding(
              padding: TikumInsets.sectionHeader,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _Line(TikumText.title18, 120, onCard: false),
              ),
            ),
            TikumSkeletonBox(height: 44, radius: 12),
          ],
        ),
      ),
    );
  }
}

/// In place of rows of Settings.
class TikumSettingsSkeleton extends StatelessWidget {
  const TikumSettingsSkeleton({super.key, this.count = 10});

  final int count;

  @override
  Widget build(BuildContext context) => _Loading(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: TikumSpace.md),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: context.colors.border)),
            ),
            child: Row(
              spacing: 12,
              children: [
                const _Circle(20, onCard: false),
                _Line(
                  TikumText.body15Medium,
                  i.isEven ? 132 : 172,
                  onCard: false,
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
