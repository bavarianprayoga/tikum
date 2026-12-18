import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'icon.dart';

/// A supporting fact with a decorative icon. The label may wrap.
class TikumMetaRow extends StatelessWidget {
  const TikumMetaRow(this.icon, this.child, {super.key});

  final TikumIcons icon;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    spacing: TikumSpace.xs,
    children: [
      TikumIcon(icon, size: 14, color: context.colors.inkMuted),
      Expanded(
        child: Align(alignment: Alignment.centerLeft, child: child),
      ),
    ],
  );
}

/// Keeps a pair together. Further facts have a separate icon row each.
/// Facts arrive separately so punctuation inside a name is never parsed.
class TikumMetaLines extends StatelessWidget {
  const TikumMetaLines(
    this.facts, {
    super.key,
    required this.extraIcon,
    required this.style,
  });

  final List<String> facts;
  final TikumIcons extraIcon;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    spacing: TikumSpace.xs,
    children: [
      Text(facts.take(2).join(' · '), style: style),
      for (var i = 2; i < facts.length; i++)
        TikumMetaRow(extraIcon, Text(facts[i], style: style)),
    ],
  );
}
