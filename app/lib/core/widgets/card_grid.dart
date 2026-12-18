import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// [children] in as many equal columns as fit at [minColumnWidth]: one on a
/// phone, two or more on a tablet, an unfolded foldable or in landscape.
/// The columns follow the available width, so folding, unfolding or
/// rotating the device rearranges them.
class TikumCardGrid extends StatelessWidget {
  const TikumCardGrid({
    super.key,
    required this.children,
    this.minColumnWidth = cardWidth,
    this.spacing = TikumSpace.md,
    this.fillRow = false,
  });

  /// [minColumnWidth] for session cards: two columns from a 600 dp screen.
  static const double cardWidth = 272;

  /// [minColumnWidth] for rows with a photo beside the text (ticket rows,
  /// category tiles), which need more width than a card.
  static const double rowWidth = 300;

  final List<Widget> children;

  /// At the default text size; larger text needs wider columns.
  final double minColumnWidth;
  final double spacing;

  /// No more columns than children, so one row alone keeps the full width.
  final bool fillRow;

  @override
  Widget build(BuildContext context) {
    final textScale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    final minWidth = minColumnWidth * textScale;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        var columns = math.max(
          1,
          ((width + spacing) / (minWidth + spacing)).floor(),
        );
        if (fillRow) columns = math.min(columns, math.max(1, children.length));
        final columnWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: TikumSpace.sm,
          children: [
            for (final child in children)
              SizedBox(width: columnWidth, child: child),
          ],
        );
      },
    );
  }
}

/// The sizes of Home's sections and carousels. They follow the width of the
/// page inside its margins, so every carousel cuts off at the same place on
/// every phone: two category stubs are as wide as one session card.
abstract final class TikumCarousel {
  static const double spacing = TikumSpace.md;

  static double cardWidth(double pageWidth) =>
      (pageWidth * 0.615).roundToDouble().clamp(208, 260);

  static double stubWidth(double pageWidth) =>
      (cardWidth(pageWidth) - spacing) / 2;

  static double stubPhotoHeight(double stubWidth) =>
      (stubWidth * 0.54).roundToDouble();
}
