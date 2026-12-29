import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'icon.dart';
import 'image.dart';
import 'labels.dart';
import 'metadata.dart';
import 'motion_widgets.dart';
import 'pressable.dart';

/// Photo title colour (pure white on a darkened photo).
const _white = Color(0xFFFFFFFF);

/// Photo overlays.
const _transparentBlack = Color(0x00000000);
const _black70 = Color(0xB3000000);
const _black45 = Color(0x73000000);

/// Saturation 0 (luminance weights) for desaturated stubs.
const _grayscale = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0, //
]);

const _cardRadius = BorderRadius.all(Radius.circular(14));

/// Barlow Condensed stub texts.
final _stubCategory13 = TikumText.tag12.copyWith(
  fontSize: 13,
  letterSpacing: 13 * 0.03,
  color: TikumColors.onColor,
);
final _stubWhen13 = TikumText.tag12.copyWith(
  fontSize: 13,
  fontWeight: FontWeight.w600,
  letterSpacing: 0,
  color: TikumColors.onColor,
);

// ---------------------------------------------------------------------------
// Perforation
// ---------------------------------------------------------------------------

/// Ticket tear line: a dashed Ink line with a 14px notch at each end.
/// Horizontal = full width x 14; vertical = 14 x full height.
/// [notchColor] is the colour behind the card (Canvas by default).
class TikumPerforation extends StatelessWidget {
  const TikumPerforation({
    super.key,
    this.vertical = false,
    this.notchColor,
    this.color,
    this.lineColor,
  });

  final bool vertical;

  /// Defaults to the palette's canvas.
  final Color? notchColor;

  /// Defaults to the palette's surface.
  final Color? color;

  /// Defaults to the palette's ink.
  final Color? lineColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: SizedBox(
        width: vertical ? 14 : double.infinity,
        height: vertical ? double.infinity : 14,
        child: CustomPaint(
          painter: _PerforationPainter(
            vertical: vertical,
            fill: color ?? colors.surface,
            notch: notchColor ?? colors.canvas,
            lineColor: lineColor ?? colors.ink,
          ),
        ),
      ),
    );
  }
}

class _PerforationPainter extends CustomPainter {
  const _PerforationPainter({
    required this.vertical,
    required this.fill,
    required this.notch,
    required this.lineColor,
  });

  final bool vertical;
  final Color fill;
  final Color notch;
  final Color lineColor;

  static const double _inset = 14;
  static const double _dash = 4;
  static const double _gap = 4;
  static const double _notchRadius = 7;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = fill);
    final line = Paint()
      ..color = lineColor
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final notchPaint = Paint()..color = notch;
    if (vertical) {
      final x = size.width / 2;
      final end = size.height - _inset;
      for (var y = _inset; y < end; y += _dash + _gap) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x, math.min(y + _dash, end)),
          line,
        );
      }
      canvas.drawCircle(Offset(x, 0), _notchRadius, notchPaint);
      canvas.drawCircle(Offset(x, size.height), _notchRadius, notchPaint);
    } else {
      final y = size.height / 2;
      final end = size.width - _inset;
      for (var x = _inset; x < end; x += _dash + _gap) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + _dash, end), y),
          line,
        );
      }
      canvas.drawCircle(Offset(0, y), _notchRadius, notchPaint);
      canvas.drawCircle(Offset(size.width, y), _notchRadius, notchPaint);
    }
  }

  @override
  bool shouldRepaint(_PerforationPainter oldDelegate) =>
      oldDelegate.vertical != vertical ||
      oldDelegate.fill != fill ||
      oldDelegate.notch != notch ||
      oldDelegate.lineColor != lineColor;
}

// ---------------------------------------------------------------------------
// Slot meter
// ---------------------------------------------------------------------------

/// One hole per slot (max 10 holes; above 10 slots the holes fill
/// proportionally). [minLabel] / [reservedLabel] are shown after a " · ",
/// e.g. minLabel "min 4", reservedLabel "1 reserved".
///
/// When [filled] grows by one (same [max]), the newly filled hole is
/// "punched": it shrinks to half and springs back over
/// [TikumMotion.signature] while its fill comes in, and the count rolls.
/// Each hole is a [ScaleTransition] keyed `slot-hole-<index>`.
class TikumSlotMeter extends StatefulWidget {
  final String? heroTag;
  const TikumSlotMeter({
    this.heroTag,
    super.key,
    required this.filled,
    required this.max,
    this.small = false,
    this.minLabel,
    this.reservedLabel,
    this.showIcon = true,
  });

  final int filled;
  final int max;
  final bool small;
  final String? minLabel;
  final String? reservedLabel;
  final bool showIcon;

  @override
  State<TikumSlotMeter> createState() => _TikumSlotMeterState();
}

int _holeCount(int max) => max <= 0 ? 0 : math.min(max, 10);

int _filledHoles(int filled, int max) => max <= 10
    ? math.max(0, math.min(filled, _holeCount(max)))
    : math.max(0, math.min((filled * 10 / max).round(), 10));

class _TikumSlotMeterState extends State<TikumSlotMeter>
    with SingleTickerProviderStateMixin {
  static const _whole = AlwaysStoppedAnimation<double>(1);

  late final AnimationController _punch = AnimationController(
    vsync: this,
    duration: TikumMotion.signature,
    value: 1,
  );

  /// 1 → 0.5 → 1: a quick press, then the hole springs back.
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 1,
        end: 0.5,
      ).chain(CurveTween(curve: TikumMotion.standard)),
      weight: 30,
    ),
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 0.5,
        end: 1,
      ).chain(CurveTween(curve: TikumMotion.enter)),
      weight: 70,
    ),
  ]).animate(_punch);

  /// The hole being punched.
  int? _punched;

  @override
  void didUpdateWidget(TikumSlotMeter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.max != oldWidget.max || widget.filled != oldWidget.filled + 1) {
      return;
    }
    final before = _filledHoles(oldWidget.filled, oldWidget.max);
    final after = _filledHoles(widget.filled, widget.max);
    if (after <= before || TikumMotion.reduced(context)) return;
    _punched = after - 1;
    _punch.forward(from: 0);
  }

  @override
  void dispose() {
    _punch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filled = widget.filled;
    final max = widget.max;
    final minLabel = widget.minLabel;
    final reservedLabel = widget.reservedLabel;
    final holes = _holeCount(max);
    final filledHoles = _filledHoles(filled, max);
    final holeSize = widget.small ? 8.0 : 10.0;
    final stroke = widget.small ? 1.0 : 1.2;
    final fill = TikumMotion.of(context, TikumMotion.short);
    final muted = TikumText.mono11.copyWith(color: context.colors.inkMuted);

    final semantic = StringBuffer('$filled of $max spots taken');
    if (minLabel != null) semantic.write(', $minLabel');
    if (reservedLabel != null) semantic.write(', $reservedLabel');

    final hasRest = minLabel != null || reservedLabel != null;
    Widget count({required bool bounded}) {
      final rest = Text.rich(
        TextSpan(
          children: [
            if (minLabel != null) TextSpan(text: ' · $minLabel', style: muted),
            if (reservedLabel != null && minLabel == null)
              TextSpan(text: ' · $reservedLabel', style: muted),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
      final ticker = TikumCountTicker(
        '$filled/$max',
        style: TikumText.mono11.copyWith(fontWeight: FontWeight.w500),
      );
      if (!bounded) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [ticker, if (hasRest) rest],
        );
      }
      // The count takes the room first, and only text too large for even
      // the count shrinks it to fit.
      return LayoutBuilder(
        builder: (context, box) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: ticker,
              ),
            ),
            if (hasRest) Flexible(child: rest),
          ],
        ),
      );
    }

    return Semantics(
      label: semantic.toString(),
      excludeSemantics: true,
      // The count may only flex when the width is bounded (inside a Row as a
      // non-flex child the width is unbounded).
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.showIcon) ...[
                  const TikumIcon(TikumIcons.user, size: 14),
                  const SizedBox(width: 6),
                ],
                _piece(
                  context,
                  widget.heroTag,
                  'slots',
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < holes; i++) ...[
                        if (i > 0) const SizedBox(width: 2),
                        ScaleTransition(
                          key: ValueKey('slot-hole-$i'),
                          scale: i == _punched ? _scale : _whole,
                          child: _Hole(
                            size: holeSize,
                            stroke: stroke,
                            filled: i < filledHoles,
                            duration: fill,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (constraints.hasBoundedWidth)
                  Flexible(child: count(bounded: true))
                else
                  count(bounded: false),
              ],
            ),
          ),
          if (minLabel != null && reservedLabel != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: TikumSpace.xs,
              children: [
                TikumIcon(
                  TikumIcons.users,
                  size: 14,
                  color: context.colors.inkMuted,
                ),
                Text(reservedLabel, style: muted),
              ],
            ),
        ],
      ),
    );
  }
}

class _Hole extends StatelessWidget {
  const _Hole({
    required this.size,
    required this.stroke,
    required this.filled,
    required this.duration,
  });

  final double size;
  final double stroke;
  final bool filled;

  /// How long a fill change takes.
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: duration,
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? context.colors.ink : context.colors.surface,
        border: Border.all(color: context.colors.ink, width: stroke),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared private parts
// ---------------------------------------------------------------------------

/// Cover photo, BoxFit.cover. Falls back to Surface muted if the asset is missing.
class _Photo extends StatelessWidget {
  const _Photo(this.path, {this.grayscale = false});

  final String path;
  final bool grayscale;

  @override
  Widget build(BuildContext context) {
    final Widget image = tikumImage(
      path,
      fit: BoxFit.cover,
      // The session page's cover: a row's flies into it.
      decodeSize: Size(MediaQuery.sizeOf(context).width, 240),
    );
    if (!grayscale) return image;
    return ColorFiltered(colorFilter: _grayscale, child: image);
  }
}

/// Each flight is independent. The background is painted before its siblings
/// so the moving surface never covers their shuttles.
Widget _piece(BuildContext context, String? tag, String part, Widget child) {
  if (tag == null || TikumMotion.reduced(context)) return child;
  return Hero(
    tag: '$tag/$part',
    flightShuttleBuilder: part == 'surface'
        ? _surfaceFlight
        : child is Text || part == 'slots'
        ? _fitFlight
        : null,
    child: child,
  );
}

/// The route animation runs backwards on pop. Keep the detail wording at
/// its high end in either direction, even when a push is interrupted.
Widget _fitFlight(
  BuildContext context,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext from,
  BuildContext to,
) {
  final push = direction == HeroFlightDirection.push;
  final (pageHero, listHero) = push ? (to, from) : (from, to);
  final page = (pageHero.widget as Hero).child;
  final list = (listHero.widget as Hero).child;
  // A text keeps the line breaks it has at that end: a FittedBox alone gives
  // it no width, and two lines would fly as one tiny one.
  Widget fit(Widget child, BuildContext hero) {
    final width = child is Text ? _heroSize(hero)?.width : null;
    return FittedBox(
      alignment: AlignmentDirectional.centerStart,
      child: width == null
          ? child
          : ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width),
              child: child,
            ),
    );
  }

  return Material(
    type: MaterialType.transparency,
    child:
        page is Text &&
            list is Text &&
            (page.data != list.data || _wraps(page, pageHero))
        ? Stack(
            fit: StackFit.expand,
            children: [
              FadeTransition(
                opacity: ReverseAnimation(animation),
                child: fit(list, listHero),
              ),
              FadeTransition(opacity: animation, child: fit(page, pageHero)),
            ],
          )
        : fit(page, pageHero),
  );
}

Size? _heroSize(BuildContext hero) {
  final box = hero.findRenderObject();
  return box is RenderBox && box.hasSize ? box.size : null;
}

/// Whether [text] takes more than one line in [hero]. On a list ticket it is
/// always one.
bool _wraps(Text text, BuildContext hero) {
  final size = text.style?.fontSize ?? 14;
  final line =
      MediaQuery.textScalerOf(hero).scale(size) * (text.style?.height ?? 1.2);
  return (_heroSize(hero)?.height ?? 0) > line * 1.5;
}

/// The flying surface lies over the page's ticket, which has its own. It fades
/// as it lands, or the rows only the page has would pop in at the end.
Widget _surfaceFlight(
  BuildContext context,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext from,
  BuildContext to,
) => FadeTransition(
  opacity: animation.drive(
    Tween(
      begin: 1.0,
      end: 0.0,
    ).chain(CurveTween(curve: const Interval(0.85, 1))),
  ),
  child: (to.widget as Hero).child,
);

Widget _surface(BuildContext context, String? tag) => Positioned.fill(
  child: _piece(
    context,
    tag,
    'surface',
    DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: _cardRadius,
      ),
    ),
  ),
);

class _Cover extends StatelessWidget {
  const _Cover({
    required this.imagePath,
    required this.height,
    required this.title,
    required this.titleStyle,
    required this.padding,
    this.maxLines = 1,
    this.heroTag,
  });

  final String imagePath;
  final double height;
  final String title;
  final TextStyle titleStyle;
  final EdgeInsets padding;
  final int maxLines;

  /// Shared prefix for the photo and title.
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    // [height] tall, or taller when large text needs the room: the title
    // sizes the stack and the photo fills it.
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: double.infinity, minHeight: height),
      child: Stack(
        alignment: Alignment.bottomLeft,
        children: [
          Positioned.fill(
            child: _piece(context, heroTag, 'photo', _Photo(imagePath)),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [_transparentBlack, _black70],
                ),
              ),
            ),
          ),
          Padding(
            padding: padding,
            child: _piece(
              context,
              heroTag,
              'title',
              Text(
                title,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: titleStyle.copyWith(color: _white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 40px category-colour band at the top of a ticket.
class _Stub extends StatelessWidget {
  final String? heroTag;
  const _Stub({
    this.heroTag,
    required this.color,
    required this.category,
    required this.when,
    required this.padding,
    required this.categoryStyle,
    required this.whenStyle,
  });

  final Color color;
  final String category;
  final String when;
  final EdgeInsets padding;
  final TextStyle categoryStyle;
  final TextStyle whenStyle;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      child: Stack(
        children: [
          Positioned.fill(
            child: _piece(context, heroTag, 'band', ColoredBox(color: color)),
          ),
          Padding(
            padding: padding,
            child: LayoutBuilder(
              builder: (context, limits) => Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _piece(
                        context,
                        heroTag,
                        'category',
                        Text(
                          category.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: categoryStyle,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: limits.maxWidth * .66,
                    ),
                    child: _piece(
                      context,
                      heroTag,
                      'time',
                      Text(
                        when,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        textAlign: TextAlign.right,
                        style: whenStyle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rounded Surface card with a small drop shadow; InkWell when [onTap] is set,
/// and the card sinks under the finger.
class _TicketShell extends StatelessWidget {
  final String? heroTag;
  const _TicketShell({this.heroTag, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return TikumPressable(enabled: onTap != null, child: _shell(context));
  }

  Widget _shell(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: _cardRadius,
        boxShadow: [
          BoxShadow(
            color: TikumColors.scrim.withValues(alpha: 0.25),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: context.colors.surface,
        borderRadius: _cardRadius,
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            _surface(context, heroTag),
            onTap == null
                ? child
                : InkWell(
                    borderRadius: _cardRadius,
                    onTap: onTap,
                    child: child,
                  ),
          ],
        ),
      ),
    );
  }
}

/// 14px icon + one-line text (location, fee rows).
class _IconText extends StatelessWidget {
  final String? heroTag;
  const _IconText({
    this.heroTag,
    required this.icon,
    required this.text,
    required this.style,
    this.iconColor,
    this.iconOpacity = 1,
  });

  final TikumIcons icon;
  final String text;
  final TextStyle style;

  /// Defaults to the palette's inkMuted.
  final Color? iconColor;
  final double iconOpacity;

  @override
  Widget build(BuildContext context) {
    final venue = icon == TikumIcons.pin;
    final line = _piece(
      context,
      heroTag,
      venue ? 'venue' : 'price',
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
    );
    return Row(
      children: [
        Opacity(
          opacity: iconOpacity,
          child: TikumIcon(
            icon,
            size: 14,
            color: iconColor ?? context.colors.inkMuted,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            // A long venue is cut short; a price too wide for large text
            // shrinks to fit instead.
            child: venue
                ? line
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: line,
                  ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Session card (Home, category and search lists)
// ---------------------------------------------------------------------------

/// Session ticket card. [width] inside horizontal lists; null = fill width.
class TikumSessionCard extends StatelessWidget {
  const TikumSessionCard({
    super.key,
    required this.categoryName,
    required this.categoryColor,
    required this.whenLabel,
    required this.title,
    required this.imagePath,
    required this.venue,
    required this.area,
    this.distance,
    required this.feeLabel,
    required this.filled,
    required this.max,
    required this.hostLabel,
    this.onTap,
    this.width,
    this.heroTag,
  });

  final String categoryName;
  final Color categoryColor;
  final String whenLabel;
  final String title;
  final String imagePath;
  final String venue;
  final String area;
  final String? distance;
  final String feeLabel;
  final int filled;
  final int max;
  final String hostLabel;
  final VoidCallback? onTap;
  final double? width;

  /// Ticket [Hero] tag prefix, unique on the screen; null = no Hero.
  final String? heroTag;

  /// The cover keeps its 5:2 shape in a horizontal list.
  static double coverHeight(double? width) => width == null ? 96 : width * 0.4;

  @override
  Widget build(BuildContext context) {
    final muted13 = TikumText.body13.copyWith(color: context.colors.inkMuted);
    final muted12 = TikumText.body12.copyWith(color: context.colors.inkMuted);

    final card = _TicketShell(
      heroTag: heroTag,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Stub(
            heroTag: heroTag,
            color: categoryColor,
            category: categoryName,
            when: whenLabel,
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
            categoryStyle: _stubCategory13,
            whenStyle: _stubWhen13,
          ),
          _Cover(
            imagePath: imagePath,
            height: coverHeight(width),
            title: title,
            titleStyle: TikumText.title16.copyWith(fontSize: 17),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            heroTag: heroTag,
          ),
          const TikumPerforation(),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _IconText(
                      heroTag: heroTag,
                      icon: TikumIcons.pin,
                      text: distance == null ? venue : '$venue, $area',
                      style: muted13,
                    ),
                    if (distance case final km?)
                      TikumMetaRow(TikumIcons.locate, Text(km, style: muted12))
                    else
                      Padding(
                        padding: const EdgeInsets.only(
                          left: TikumSpace.lg + TikumSpace.xs,
                        ),
                        child: Text(
                          area,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted12,
                        ),
                      ),
                  ],
                ),
                _IconText(
                  heroTag: heroTag,
                  icon: TikumIcons.coins,
                  text: feeLabel,
                  style: TikumText.body13Medium,
                  iconColor: context.colors.ink,
                  iconOpacity: 0.7,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  // Scales down instead of overflowing a narrow card (small
                  // screens, large text).
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: TikumSlotMeter(
                      heroTag: heroTag,
                      filled: filled,
                      max: max,
                    ),
                  ),
                ),
                Text(
                  hostLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted12,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (width == null) return card;
    return SizedBox(width: width, child: card);
  }
}

// ---------------------------------------------------------------------------
// Session ticket (session details)
// ---------------------------------------------------------------------------

/// 18px icon + title (Medium 15) + optional detail (Regular 13 Ink muted).
/// With [onTap] the row is a button.
class TikumInfoRow extends StatelessWidget {
  final String? heroTag;
  const TikumInfoRow({
    this.heroTag,
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.onTap,
  });

  final TikumIcons icon;
  final String title;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = _row(context);
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }

  Widget _row(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: TikumIcon(icon, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 1,
            children: [
              _piece(
                context,
                heroTag,
                'venue',
                Text(title, style: TikumText.body15Medium),
              ),
              if (detail != null)
                Text(
                  detail!,
                  style: TikumText.body13.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Full-width ticket at the top of the session details screen.
/// [tags]: (label, style) pairs, e.g. ('JOINED', strong), ('OPEN', open).
class TikumSessionTicket extends StatelessWidget {
  const TikumSessionTicket({
    super.key,
    required this.categoryName,
    required this.categoryColor,
    required this.whenLabel,
    required this.title,
    required this.imagePath,
    required this.tags,
    required this.infoRows,
    required this.filled,
    required this.max,
    required this.slotCaption,
    this.heroTag,
  });

  final String categoryName;
  final Color categoryColor;
  final String whenLabel;
  final String title;
  final String imagePath;
  final List<(String, TikumTagStyle)> tags;
  final List<TikumInfoRow> infoRows;
  final int filled;
  final int max;
  final List<String> slotCaption;

  /// Ticket [Hero] tag prefix (the one the opening list used); null = no Hero.
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    final holes = max <= 0 ? 0 : math.min(max, 10);
    final filledHoles = max <= 10
        ? math.max(0, math.min(filled, holes))
        : math.max(0, math.min((filled * 10 / max).round(), 10));

    return _TicketShell(
      heroTag: heroTag,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Stub(
            heroTag: heroTag,
            color: categoryColor,
            category: categoryName,
            when: whenLabel,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            categoryStyle: TikumText.tag12.copyWith(
              fontSize: 14,
              letterSpacing: 14 * 0.06,
              color: TikumColors.onColor,
            ),
            whenStyle: TikumText.tag12.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
              color: TikumColors.onColor,
            ),
          ),
          _Cover(
            imagePath: imagePath,
            height: 140,
            title: title,
            titleStyle: TikumText.title24,
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            maxLines: 2,
            heroTag: heroTag,
          ),
          const TikumPerforation(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                if (tags.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final (label, style) in tags)
                        TikumTag(label, style: style),
                    ],
                  ),
                ...infoRows,
                Semantics(
                  label: slotCaption.join(' · '),
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      _piece(
                        context,
                        heroTag,
                        'slots',
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < holes; i++) ...[
                              if (i > 0) const SizedBox(width: 4),
                              _Hole(
                                size: 10,
                                stroke: 1.2,
                                filled: i < filledHoles,
                                duration: Duration.zero,
                              ),
                            ],
                          ],
                        ),
                      ),
                      // "8/10 spots taken": the count rolls when it changes.
                      TikumCountTicker(
                        slotCaption.take(2).join(' · '),
                        style: TikumText.mono11.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                      if (slotCaption.length > 2)
                        TikumMetaRow(
                          TikumIcons.users,
                          TikumCountTicker(
                            slotCaption.last,
                            style: TikumText.mono11.copyWith(
                              color: context.colors.inkMuted,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Fee box under the ticket: label and big amount.
class TikumFeeSummary extends StatelessWidget {
  final String? heroTag;
  const TikumFeeSummary({
    this.heroTag,
    super.key,
    required this.label,
    required this.amount,
  });

  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.colors.surfaceMuted,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 3,
        children: [
          Text(
            label,
            style: TikumText.body12Medium.copyWith(
              color: context.colors.inkMuted,
            ),
          ),
          _piece(
            context,
            heroTag,
            'price',
            Text(
              amount,
              style: TikumText.title20.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// Overlapping 36px avatars (max 6, then "+N") and a caption.
class TikumParticipantsStrip extends StatelessWidget {
  const TikumParticipantsStrip({
    super.key,
    required this.avatars,
    this.extraCount = 0,
    required this.caption,
  });

  /// (initials, fill colour, photo URL) per person, in display order.
  final List<(String, Color, String?)> avatars;
  final int extraCount;
  final String caption;

  static const double _ringed = 40; // 36 avatar + 2px Canvas ring each side
  static const double _step = _ringed - 8; // 8px overlap

  @override
  Widget build(BuildContext context) {
    final shown = avatars.take(6).toList();
    final items = <Widget>[
      for (final (initials, color, photoUrl) in shown)
        TikumAvatar(initials, size: 36, color: color, photoUrl: photoUrl),
      if (extraCount > 0) TikumAvatar('+$extraCount', size: 36, isSelf: true),
    ];

    return Row(
      children: [
        if (items.isNotEmpty) ...[
          ExcludeSemantics(
            child: SizedBox(
              width: _ringed + (items.length - 1) * _step,
              height: _ringed,
              child: Stack(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Positioned(
                      left: i * _step,
                      top: 0,
                      child: Container(
                        width: _ringed,
                        height: _ringed,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: context.colors.canvas,
                          shape: BoxShape.circle,
                        ),
                        child: items[i],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text(
            caption,
            style: TikumText.body13.copyWith(color: context.colors.inkMuted),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Session list row (Sessions tab)
// ---------------------------------------------------------------------------

enum TikumListStatus { upcoming, ongoing, ended, cancelled, rescheduled }

/// The photo end of a ticket row: the session's cover under [scrims], a band
/// in the category's colour, and [lines] (its time or date) on top.
class TikumPhotoStub extends StatelessWidget {
  const TikumPhotoStub({
    super.key,
    required this.imagePath,
    this.grayscale = false,
    required this.scrims,
    required this.bandColor,
    required this.lines,
    this.heroTag,
  });

  static const double width = 84;

  /// Darkens the photo under white text.
  static const Color scrim = _black45;

  final String imagePath;
  final bool grayscale;
  final List<Color> scrims;
  final Color bandColor;

  /// Each shrinks to fit the stub.
  final List<Widget> lines;

  /// Ticket [Hero] tag prefix; null = no Hero.
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Positioned, so only the lines count towards a card's height.
        Positioned.fill(
          child: _piece(
            context,
            heroTag,
            'photo',
            _Photo(imagePath, grayscale: grayscale),
          ),
        ),
        for (final color in scrims)
          Positioned.fill(child: ColoredBox(color: color)),
        Positioned(
          top: 0,
          right: 0,
          bottom: 0,
          width: 4,
          child: _piece(context, heroTag, 'band', ColoredBox(color: bandColor)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 10, 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final line in lines)
                FittedBox(fit: BoxFit.scaleDown, child: line),
            ],
          ),
        ),
      ],
    );
  }
}

/// A session as a ticket in a list: its cover with the [day] and [month] on
/// it, a tear line, and [child]. [faded] steps back behind the others: a
/// washed out photo.
class TikumDateTicket extends StatelessWidget {
  const TikumDateTicket({
    super.key,
    required this.day,
    required this.month,
    required this.imagePath,
    required this.categoryColor,
    this.faded = false,
    required this.child,
  });

  final String day;
  final String month;
  final String imagePath;
  final Color categoryColor;
  final bool faded;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // The photo washed out with light mode's surface needs dark text.
    final onStub = faded ? colors.ink : TikumColors.onColor;
    final dayStyle = TikumText.tag12.copyWith(
      fontSize: 24,
      letterSpacing: 0,
      height: 1.1,
      color: onStub,
    );
    final monthStyle = TikumText.tag12.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: onStub,
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: TikumPhotoStub.width,
            child: TikumPhotoStub(
              imagePath: imagePath,
              scrims: [
                if (faded)
                  colors.surface.withValues(alpha: .65)
                else
                  TikumPhotoStub.scrim,
              ],
              bandColor: faded
                  ? Color.lerp(colors.surface, categoryColor, .55)!
                  : categoryColor,
              lines: [
                Text(day, maxLines: 1, style: dayStyle),
                Text(month, maxLines: 1, style: monthStyle),
              ],
            ),
          ),
          const TikumPerforation(vertical: true),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// 84px row: photo stub with the time or status, vertical perforation, info.
/// [untilLabel] is the small stub line ("to 21:00", or "19:00–21:00" when ended).
/// [note] e.g. "Cancelled, too few people joined" or "Moved to a new session".
class TikumSessionListRow extends StatelessWidget {
  const TikumSessionListRow({
    super.key,
    required this.status,
    required this.timeLabel,
    this.untilLabel,
    required this.title,
    this.isHost = false,
    required this.locationLine,
    this.distance,
    this.category,
    required this.filled,
    required this.max,
    this.reservedLabel,
    this.feeLabel,
    this.note,
    required this.imagePath,
    required this.categoryColor,
    this.onTap,
    this.heroTag,
  });

  final TikumListStatus status;
  final String timeLabel;
  final String? untilLabel;
  final String title;
  final bool isHost;
  final String locationLine;
  final String? distance;
  final String? category;
  final int filled;
  final int max;
  final String? reservedLabel;
  final String? feeLabel;
  final String? note;
  final String imagePath;
  final Color categoryColor;
  final VoidCallback? onTap;

  /// Ticket [Hero] tag prefix, unique on the screen; null = no Hero.
  final String? heroTag;

  static const double _stubWidth = TikumPhotoStub.width;
  static const double _perforation = 14;

  bool get _inactive =>
      status == TikumListStatus.ended ||
      status == TikumListStatus.cancelled ||
      status == TikumListStatus.rescheduled;

  bool get _desaturated =>
      status == TikumListStatus.cancelled ||
      status == TikumListStatus.rescheduled;

  Widget _stub(BuildContext context) {
    final isWord =
        status == TikumListStatus.ongoing || status == TikumListStatus.ended;
    final big = switch (status) {
      TikumListStatus.ongoing => 'Ongoing',
      TikumListStatus.ended => 'Ended',
      _ => timeLabel,
    };
    final bigStyle = TikumText.tag12.copyWith(
      fontSize: isWord ? 20 : 22,
      letterSpacing: 0,
      height: 1.1,
      color: TikumColors.onColor,
    );
    final smallStyle = TikumText.tag12.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: TikumColors.onColor,
    );

    return TikumPhotoStub(
      heroTag: heroTag,
      imagePath: imagePath,
      grayscale: _desaturated,
      scrims: [
        TikumPhotoStub.scrim,
        if (status == TikumListStatus.ongoing)
          TikumColors.violet.withValues(alpha: 0.4),
      ],
      bandColor: categoryColor,
      lines: [
        _piece(
          context,
          heroTag,
          'time',
          Text(big, maxLines: 1, style: bigStyle),
        ),
        if (untilLabel != null)
          Text(untilLabel!, maxLines: 1, style: smallStyle),
      ],
    );
  }

  Widget _meta(BuildContext context) {
    final showMeter = status != TikumListStatus.rescheduled;
    final showFee = feeLabel != null && !_desaturated;
    final noteStyle = switch (status) {
      TikumListStatus.cancelled => TikumText.body12Medium.copyWith(
        color: context.colors.alertText,
      ),
      TikumListStatus.rescheduled => TikumText.body12.copyWith(
        color: context.colors.inkMuted,
      ),
      _ => TikumText.body12Medium.copyWith(color: context.colors.inkMuted),
    };

    final children = <Widget>[];
    if (showMeter) {
      // Scales down instead of overflowing when the reserved label and fee
      // do not fit next to the holes (narrow screens, large text).
      children.add(
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: TikumSlotMeter(
              heroTag: heroTag,
              filled: filled,
              max: max,
              small: true,
              reservedLabel: reservedLabel,
            ),
          ),
        ),
      );
    }
    if (showFee) {
      if (children.isNotEmpty) children.add(const SizedBox(width: 10));
      children.add(
        Flexible(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Opacity(
                opacity: 0.7,
                child: TikumIcon(TikumIcons.coins, size: 14),
              ),
              const SizedBox(width: 4),
              // A price too wide for large text shrinks to fit.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: _piece(
                    context,
                    heroTag,
                    'price',
                    Text(
                      feeLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TikumText.body12Medium,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (note != null) {
      if (children.isNotEmpty) children.add(const SizedBox(width: 10));
      children.add(
        Flexible(
          child: Text(
            note!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: noteStyle,
          ),
        ),
      );
    }
    return Row(children: children);
  }

  @override
  Widget build(BuildContext context) {
    final info = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 84),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          _stubWidth + _perforation + 4,
          12,
          12,
          12,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 5,
          children: [
            Row(
              children: [
                Flexible(
                  child: _piece(
                    context,
                    heroTag,
                    'title',
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TikumText.title16.copyWith(
                        color: _inactive
                            ? context.colors.inkMuted
                            : context.colors.ink,
                      ),
                    ),
                  ),
                ),
                if (isHost) ...[
                  const SizedBox(width: 6),
                  const TikumTag('HOST', style: TikumTagStyle.outline),
                ],
              ],
            ),
            if (category case final name?)
              TikumMetaRow(
                TikumIcons.tag,
                _piece(
                  context,
                  heroTag,
                  'category',
                  Text(
                    name,
                    style: TikumText.body12.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
                ),
              ),
            _IconText(
              heroTag: heroTag,
              icon: TikumIcons.pin,
              text: locationLine,
              style: TikumText.body12.copyWith(color: context.colors.inkMuted),
            ),
            if (distance case final km?)
              TikumMetaRow(
                TikumIcons.locate,
                Text(
                  km,
                  style: TikumText.body12.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
              ),
            _meta(context),
          ],
        ),
      ),
    );

    final content = Stack(
      children: [
        _surface(context, heroTag),
        // Before the text: pieces fly in this order, and the name and the
        // category cross the photo and the band on their way.
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: _stubWidth,
          child: _stub(context),
        ),
        SizedBox(width: double.infinity, child: info),
        const Positioned(
          left: _stubWidth,
          top: 0,
          bottom: 0,
          width: _perforation,
          child: TikumPerforation(vertical: true),
        ),
      ],
    );

    return TikumPressable(
      enabled: onTap != null,
      child: Material(
        color: context.colors.surface,
        borderRadius: _cardRadius,
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? content
            : InkWell(borderRadius: _cardRadius, onTap: onTap, child: content),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Hero ticket (Home "Happening now")
// ---------------------------------------------------------------------------

/// Full-width ticket for the ongoing session on Home, with an Accent action pill.
class TikumHeroTicket extends StatelessWidget {
  const TikumHeroTicket({
    super.key,
    required this.categoryName,
    required this.categoryColor,
    required this.whenLabel,
    required this.title,
    required this.imagePath,
    required this.locationLine,
    this.distance,
    required this.feeLabel,
    required this.filled,
    required this.max,
    required this.hostLabel,
    required this.actionLabel,
    this.onAction,
    this.onTap,
    this.heroTag,
  });

  final String categoryName;
  final Color categoryColor;
  final String whenLabel;
  final String title;
  final String imagePath;
  final String locationLine;
  final String? distance;
  final String feeLabel;
  final int filled;
  final int max;
  final String hostLabel;
  final String actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onTap;

  /// Ticket [Hero] tag prefix, unique on the screen; null = no Hero.
  final String? heroTag;

  static const _pillRadius = BorderRadius.all(Radius.circular(16));

  @override
  Widget build(BuildContext context) {
    // The pill is painted with Ink so the ripple shows on top of the Accent
    // fill; the InkWell covers the whole 48px box round the 30px pill.
    final pill = Ink(
      decoration: BoxDecoration(
        color: context.colors.accent,
        borderRadius: _pillRadius,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Text(
          actionLabel,
          maxLines: 1,
          style: TikumText.body13SemiBold.copyWith(
            fontWeight: FontWeight.w700,
            color: context.colors.onAccent,
          ),
        ),
      ),
    );

    final action = TikumPressable(
      scale: 0.96,
      enabled: onAction != null,
      child: Semantics(
        button: true,
        enabled: onAction != null,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onAction,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: Center(child: pill),
            ),
          ),
        ),
      ),
    );

    return _TicketShell(
      heroTag: heroTag,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Stub(
            heroTag: heroTag,
            color: categoryColor,
            category: categoryName,
            when: whenLabel,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            categoryStyle: _stubCategory13,
            whenStyle: _stubWhen13,
          ),
          _Cover(
            imagePath: imagePath,
            height: 140,
            title: title,
            titleStyle: TikumText.title16.copyWith(fontSize: 17),
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            heroTag: heroTag,
          ),
          const TikumPerforation(),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      _IconText(
                        heroTag: heroTag,
                        icon: TikumIcons.pin,
                        text: locationLine,
                        style: TikumText.body13,
                      ),
                      if (distance case final km?)
                        TikumMetaRow(
                          TikumIcons.locate,
                          Text(km, style: TikumText.body13),
                        ),
                      _IconText(
                        heroTag: heroTag,
                        icon: TikumIcons.coins,
                        text: feeLabel,
                        style: TikumText.body13Medium,
                        iconColor: context.colors.ink,
                        iconOpacity: 0.7,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        // As in [TikumSessionCard].
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: TikumSlotMeter(
                            heroTag: heroTag,
                            filled: filled,
                            max: max,
                          ),
                        ),
                      ),
                      Text(
                        hostLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body12.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                action,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
