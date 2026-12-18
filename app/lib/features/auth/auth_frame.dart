import 'dart:math' show max;

import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// Auth frame without a top bar. Scrolls when the keyboard is up and pins
/// [footer] to the bottom when there is room.
class TikumAuthFrame extends StatelessWidget {
  const TikumAuthFrame({super.key, required this.children, this.footer});

  final List<Widget> children;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final padding = TikumInsets.page.copyWith(top: TikumSpace.xxxl);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: padding,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: max(0, constraints.maxHeight - padding.vertical),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: TikumSpace.lg,
                    children: children,
                  ),
                  if (footer != null)
                    Padding(
                      padding: const EdgeInsets.only(top: TikumSpace.lg),
                      child: footer,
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
