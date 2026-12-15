import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// [children] in as many equal columns as fit at [minColumnWidth]: one on a
/// phone, two or more on a tablet, an unfolded foldable or in landscape.
/// The columns follow the available width, so folding, unfolding or
/// rotating the device rearranges them.
class TikumCardGrid extends StatelessWidget {
  const TikumCardGrid({
    super.key,
    required this.children,
    this.minColumnWidth = cardWidth,
    this.spacing = 12,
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
          runSpacing: spacing,
          children: [
            for (final child in children)
              SizedBox(width: columnWidth, child: child),
          ],
        );
      },
    );
  }
}
