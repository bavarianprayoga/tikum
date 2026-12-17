import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers.dart' show themeProvider;
import '../theme.dart';
import 'theme_spread.dart';

/// A theme (`dark`, `light` or `system`) as a small screen in its colours;
/// `system` is half dark, half light. Fills its parent; [small] fits it to
/// a row.
class TikumThemePreview extends StatelessWidget {
  const TikumThemePreview({super.key, required this.theme, this.small = false});

  final String theme;
  final bool small;

  Widget _screen(TikumPalette palette) {
    final line = small ? 3.0 : 5.0;
    return ColoredBox(
      color: palette.canvas,
      child: Padding(
        padding: small
            ? const EdgeInsets.symmetric(horizontal: 5, vertical: 6)
            : const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (width, color) in [
              (0.7, palette.ink),
              (0.9, palette.border),
              (0.5, palette.border),
            ])
              FractionallySizedBox(
                widthFactor: width,
                child: Container(
                  height: line,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => switch (theme) {
    'light' => _screen(TikumPalette.light),
    'system' => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _screen(TikumPalette.dark)),
        Expanded(child: _screen(TikumPalette.light)),
      ],
    ),
    _ => _screen(TikumPalette.dark),
  };
}

/// [accent] as a dot in the current mode's tone, the one it gives buttons
/// and highlights.
class TikumAccentSwatch extends StatelessWidget {
  const TikumAccentSwatch({
    super.key,
    required this.accent,
    required this.size,
    this.child,
  });

  final TikumAccent accent;
  final double size;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: dark ? accent.light : accent.deep,
      ),
      child: child,
    );
  }
}

/// Sets the app's theme to [theme] (`dark`, `light` or `system`). When that
/// turns the app dark or light, the new look spreads from the option that
/// was just tapped ([TikumThemeSpread]).
Future<void> spreadTheme(BuildContext context, WidgetRef ref, String theme) =>
    TikumThemeSpread.run(
      context,
      to: switch (theme) {
        'light' => Brightness.light,
        'system' => MediaQuery.platformBrightnessOf(context),
        _ => Brightness.dark,
      },
      change: () => ref.read(themeProvider.notifier).set(theme),
    );
