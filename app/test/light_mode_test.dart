import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferencesWithCache;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/display_widgets.dart';
import 'package:tikum/features/participants/participant_avatars.dart';
import 'package:tikum/features/users/profile_screen.dart';
import 'package:tikum/features/users/settings_screen.dart';

import 'test_app.dart';

/// Colours only the dark palette has (canvas, surfaceMuted, border).
const _darkOnly = {0xFF0A0200, 0xFF2C2B29, 0xFF353432};

/// Every on-stage ColoredBox, Container, DecoratedBox and Material that
/// paints a dark-only colour (fill, border or shape side).
List<String> _darkPaints(WidgetTester tester) {
  final hits = <String>[];
  void check(Widget w, Color? c, String what) {
    if (c != null && _darkOnly.contains(c.toARGB32())) {
      hits.add(
        '${w.runtimeType} $what '
        '#${c.toARGB32().toRadixString(16).toUpperCase()}',
      );
    }
  }

  void checkDecoration(Widget w, Decoration? d) {
    if (d is! BoxDecoration) return;
    check(w, d.color, 'fill');
    final border = d.border;
    if (border is Border) {
      final sides = [border.top, border.right, border.bottom, border.left];
      for (final side in sides) {
        if (side.style != BorderStyle.none) check(w, side.color, 'border');
      }
    }
  }

  for (final w in tester.widgetList<ColoredBox>(find.byType(ColoredBox))) {
    check(w, w.color, 'fill');
  }
  for (final w in tester.widgetList<Container>(find.byType(Container))) {
    check(w, w.color, 'fill');
    checkDecoration(w, w.decoration);
  }
  for (final w in tester.widgetList<DecoratedBox>(find.byType(DecoratedBox))) {
    checkDecoration(w, w.decoration);
  }
  for (final w in tester.widgetList<Material>(find.byType(Material))) {
    check(w, w.color, 'fill');
    final shape = w.shape;
    if (shape is OutlinedBorder && shape.side.style != BorderStyle.none) {
      check(w, shape.side.color, 'border');
    }
  }
  return hits;
}

/// WCAG 2 relative luminance of an opaque colour.
double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// WCAG 2 contrast ratio between two opaque colours (1 to 21).
double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// [text]'s contrast on screen, over whatever fills are behind it.
double _contrastOnScreen(WidgetTester tester, String text) {
  final element = tester.element(find.text(text));
  final fills = <Color>[];
  element.visitAncestorElements((e) {
    final fill = switch (e.widget) {
      DecoratedBox(decoration: BoxDecoration(:final color)) => color,
      Material(:final color) => color,
      _ => null,
    };
    if (fill != null) fills.add(fill);
    return fill == null || fill.a < 1;
  });
  final ground = fills.reversed.reduce(
    (below, c) => Color.alphaBlend(c, below),
  );
  final ink = tester
      .renderObject<RenderParagraph>(
        find.descendant(of: find.text(text), matching: find.byType(RichText)),
      )
      .text
      .style!
      .color!;
  return _contrast(Color.alphaBlend(ink, ground), ground);
}

ProviderContainer _container(SharedPreferencesWithCache? prefs) {
  final container = ProviderContainer(
    overrides: [displayPrefsProvider.overrideWithValue(prefs)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('contrast', () {
    for (final (name, palette) in [
      ('dark', TikumPalette.dark),
      ('light', TikumPalette.light),
    ]) {
      test('$name: ink and inkMuted are readable on every background', () {
        final backgrounds = {
          'canvas': palette.canvas,
          'surface': palette.surface,
          'surfaceMuted': palette.surfaceMuted,
        };
        for (final MapEntry(key: bgName, value: bg) in backgrounds.entries) {
          expect(
            _contrast(palette.ink, bg),
            greaterThanOrEqualTo(4.5),
            reason: 'ink on $bgName',
          );
          expect(
            _contrast(palette.inkMuted, bg),
            greaterThanOrEqualTo(4.5),
            reason: 'inkMuted on $bgName',
          );
        }
      });

      test(
        '$name: the on switch (success) stands out from every background',
        () {
          for (final bg in [
            palette.canvas,
            palette.surface,
            palette.surfaceMuted,
          ]) {
            expect(_contrast(TikumColors.success, bg), greaterThanOrEqualTo(3));
          }
        },
      );
    }

    test('onColor text is readable on every category colour', () {
      for (final slug in [
        'sports',
        'games',
        'automotive',
        'food_drinks',
        'entertainment',
        'creative_learning',
        'others',
      ]) {
        expect(
          _contrast(TikumColors.onColor, TikumColors.category(slug)),
          greaterThanOrEqualTo(4.5),
          reason: slug,
        );
      }
    });

    test('the switch thumb (onColor) stands out on success', () {
      expect(
        _contrast(TikumColors.onColor, TikumColors.success),
        greaterThanOrEqualTo(3),
      );
    });

    for (final accent in TikumAccent.values) {
      for (final brightness in Brightness.values) {
        test('${accent.name} in ${brightness.name} mode: accent fills, '
            'onAccent, accentOnInk and the read tick stay readable', () {
          final palette = tikumTheme(
            brightness,
            accent,
          ).extension<TikumPalette>()!;
          expect(
            _contrast(palette.onAccent, palette.accent),
            greaterThanOrEqualTo(4.5),
          );
          for (final bg in [palette.canvas, palette.surface]) {
            expect(_contrast(palette.accent, bg), greaterThanOrEqualTo(3));
          }
          expect(
            _contrast(palette.accentOnInk, palette.ink),
            greaterThanOrEqualTo(4.5),
          );
          // The read tick on my chat bubble (the accent).
          expect(
            _contrast(palette.readTickOnAccent, palette.accent),
            greaterThanOrEqualTo(3),
          );
        });
      }
    }

    test('light: accent and alert are readable on surface', () {
      const palette = TikumPalette.light;
      expect(
        _contrast(palette.accent, palette.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(TikumColors.alert, palette.surface),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('chat text', () {
    for (final brightness in Brightness.values) {
      testWidgets('${brightness.name}: a sender reads in their own colour, '
          'on the bubble and quoted', (tester) async {
        // Every colour a person can have.
        final colors = {for (var i = 0; i < 100; i++) avatarColorFor('u-$i')};
        expect(colors, hasLength(8));
        final names = <Color?>{};
        for (final color in colors) {
          await tester.pumpWidget(
            MaterialApp(
              theme: tikumTheme(brightness),
              themeAnimationDuration: Duration.zero,
              home: Scaffold(
                body: TikumChatBubble(
                  isMe: false,
                  senderName: 'Bima',
                  senderColor: color,
                  quote: TikumQuote(
                    name: 'Sari',
                    text: 'See you',
                    color: color,
                  ),
                  text: 'Yes',
                  time: '19:02',
                ),
              ),
            ),
          );
          for (final text in ['Bima', 'Sari', 'See you']) {
            expect(
              _contrastOnScreen(tester, text),
              greaterThanOrEqualTo(4.5),
              reason: '$text in $color',
            );
          }
          names.add(tester.widget<Text>(find.text('Bima')).style!.color);
        }
        expect(names, hasLength(8), reason: 'two people look the same');
      });

      testWidgets('${brightness.name}: the small text on my bubble reads in '
          'every accent', (tester) async {
        for (final accent in TikumAccent.values) {
          await tester.pumpWidget(
            MaterialApp(
              theme: tikumTheme(brightness, accent),
              themeAnimationDuration: Duration.zero,
              home: const Scaffold(
                body: TikumChatBubble(
                  isMe: true,
                  forwarded: true,
                  quote: TikumQuote(name: 'Sari', text: 'See you'),
                  text: 'Yes',
                  time: '19:02',
                ),
              ),
            ),
          );
          for (final text in ['Forwarded', 'Sari', 'See you', '19:02']) {
            expect(
              _contrastOnScreen(tester, text),
              greaterThanOrEqualTo(4.5),
              reason: '$text in ${accent.name}',
            );
          }
        }
      });
    }
  });

  group('theme preference', () {
    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });

    test('a chosen theme is saved on the device', () async {
      final prefs = await devicePrefs();
      final first = _container(prefs);
      await first.read(themeProvider.notifier).set('light');
      expect(first.read(themeProvider), 'light');

      expect(_container(prefs).read(themeProvider), 'light');
    });

    test('a failed save does not throw and the choice still applies', () async {
      SharedPreferencesAsyncPlatform.instance = FailingSavePrefs();
      final container = _container(await devicePrefs());
      await container.read(themeProvider.notifier).set('light');
      expect(container.read(themeProvider), 'light');
    });
  });

  group('accent preference', () {
    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });

    test('a chosen preset is saved on the device', () async {
      final prefs = await devicePrefs();
      final first = _container(prefs);
      await first.read(accentProvider.notifier).set(TikumAccent.orange);
      expect(first.read(accentProvider), TikumAccent.orange);
      expect(prefs.getString('accent'), 'orange');

      expect(_container(prefs).read(accentProvider), TikumAccent.orange);
    });

    test('an invalid stored value reads as violet', () async {
      final prefs = await devicePrefs();
      await prefs.setString('accent', 'green');
      expect(_container(prefs).read(accentProvider), TikumAccent.violet);
    });
  });

  group('status bar icons follow the theme', () {
    Finder overlay(SystemUiOverlayStyle style) => find.byWidgetPredicate(
      (w) => w is AnnotatedRegion<SystemUiOverlayStyle> && w.value == style,
    );

    testWidgets('dark icons in light mode', (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final prefs = (await tester.runAsync(() async {
        final p = await devicePrefs();
        await p.setString('theme', 'light');
        return p;
      }))!;

      await pumpTikumApp(tester, prefs: prefs);

      expect(overlay(SystemUiOverlayStyle.dark), findsWidgets);
    });

    testWidgets('light icons in dark mode (the default)', (tester) async {
      await pumpTikumApp(tester);

      expect(overlay(SystemUiOverlayStyle.light), findsWidgets);
    });
  });

  testWidgets('Settings > Theme switches the app to Light and back', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/settings');
    await tester.pumpAndSettle();

    Future<void> choose(String label) async {
      await tester.ensureVisible(find.text('Theme'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Theme'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    expect(find.text('Dark'), findsOneWidget);

    await choose('Light');

    expect(
      Theme.of(tester.element(find.byType(Scaffold).last)).brightness,
      Brightness.light,
    );
    expect(find.text('Light theme is coming later'), findsNothing);
    expect(find.text('Light'), findsOneWidget);

    await choose('Same as device');

    expect(find.text('Same as device'), findsOneWidget);
  });

  testWidgets('Settings > Accent colour recolours the app and saves it', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = (await tester.runAsync(devicePrefs))!;
    await pumpTikumApp(tester, prefs: prefs);

    GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/settings');
    await tester.pumpAndSettle();

    expect(find.text('Violet'), findsOneWidget);
    await tester.ensureVisible(find.text('Accent colour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accent colour'));
    await tester.pumpAndSettle();
    // Every option shows its colour, in the dark theme's tone.
    expect(
      [
        for (final box in tester.widgetList<Container>(
          find.descendant(
            of: find.byType(TikumAccentSwatch),
            matching: find.byType(Container),
          ),
        ))
          (box.decoration! as BoxDecoration).color,
      ],
      [for (final a in TikumAccent.values) a.light],
    );
    await tester.tap(find.text('Teal').last);
    await tester.pumpAndSettle();

    final theme = Theme.of(tester.element(find.byType(Scaffold).last));
    expect(theme.extension<TikumPalette>()!.accent, TikumAccent.teal.light);
    expect(theme.colorScheme.primary, TikumAccent.teal.light);
    expect(find.text('Teal'), findsOneWidget);
    expect(prefs.getString('accent'), 'teal');
  });

  testWidgets('light mode: the main screens paint no dark-only colour', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = (await tester.runAsync(() async {
      final p = await devicePrefs();
      await p.setString('theme', 'light');
      return p;
    }))!;

    await pumpTikumApp(tester, prefs: prefs);

    expect(
      Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
      Brightness.light,
    );

    void expectLight(String screen) {
      expect(_darkPaints(tester), isEmpty, reason: screen);
    }

    Future<void> openTab(String label) async {
      await tester.tap(
        find.descendant(
          of: find.byType(TikumTabBar),
          matching: find.text(label),
        ),
      );
      await tester.pumpAndSettle();
    }

    expect(find.text('Happening now'), findsOneWidget);
    expectLight('Home');

    await openTab('Discover');
    expect(find.text('Browse categories'), findsOneWidget);
    expectLight('Discover');

    await openTab('Sessions');
    expectLight('My sessions');

    await openTab('Social');
    expect(find.text('Search chats'), findsOneWidget);
    expectLight('Chats');

    await openTab('Home');
    await tester.tap(find.bySemanticsLabel('Profile').first);
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
    expectLight('Profile');

    GoRouter.of(tester.element(find.byType(Scaffold).last)).push('/settings');
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expectLight('Settings');
  });

  // Fade Forwards painted ColorScheme.surface (white) behind the page it
  // covered: the see-through category showed it for the whole push.
  testWidgets('light mode: a page push paints the canvas behind it', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = (await tester.runAsync(() async {
      final p = await devicePrefs();
      await p.setString('theme', 'light');
      return p;
    }))!;
    await pumpTikumApp(tester, prefs: prefs);

    /// Screen-wide boxes in another colour than the canvas.
    List<Color> backdrops() => [
      for (final e in find.byType(ColoredBox).evaluate())
        if ((e.renderObject! as RenderBox).size.width == 412 &&
            (e.widget as ColoredBox).color != TikumPalette.light.canvas &&
            (e.widget as ColoredBox).color.a == 1)
          (e.widget as ColoredBox).color,
    ];

    await tester.tap(
      find.descendant(
        of: find.byType(TikumTabBar),
        matching: find.text('Discover'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sports'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(backdrops(), isEmpty, reason: 'category');
    await tester.pumpAndSettle();

    final router = GoRouter.of(tester.element(find.byType(TikumTabBar)));
    router.push('/settings');
    await tester.pumpAndSettle();
    router.push('/settings/help');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(backdrops(), isEmpty, reason: 'Settings > Help');
    await tester.pumpAndSettle();
  });
}
