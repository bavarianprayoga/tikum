import 'package:material_ui/material_ui.dart';

/// Auth screen frame on Canvas without a top bar: a column (gap 16, padding
/// 56,24,24,24) that scrolls when the keyboard is up, with [footer] pinned to
/// the bottom when there is room.
class TikumAuthFrame extends StatelessWidget {
  const TikumAuthFrame({super.key, required this.children, this.footer});

  final List<Widget> children;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                // 80 = the frame's vertical padding (56 + 24).
                minHeight: constraints.maxHeight > 80
                    ? constraints.maxHeight - 80
                    : 0.0,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: children,
                  ),
                  if (footer != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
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
