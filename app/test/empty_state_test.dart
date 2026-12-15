import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show CachingAssetBundle, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart' show svg;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/illustration.dart';

import 'test_app.dart';

/// The sample data without sessions, chats, friends or notifications.
TikumApi _emptyApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async {
      final raw = File(key).readAsStringSync();
      const kept = {'me', 'people', 'categories', 'districts', 'areas'};
      final name = key.split('/').last.split('.').first;
      return kept.contains(name) || jsonDecode(raw) is! List ? raw : '[]';
    },
  ),
);

Finder _illustration(TikumIllustration illustration) => find.byWidgetPredicate(
  (w) => w is TikumIllustrationView && w.illustration == illustration,
);

/// Read the real SVG inside the test clock, without waiting on platform I/O.
class _Assets extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(File(key).readAsBytesSync());
}

Future<void> _pumpScene(WidgetTester tester, {bool reduced = false}) async {
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: _Assets(),
      child: Theme(
        data: tikumTheme(),
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: const Center(
            child: TikumIllustrationView(TikumIllustration.chats),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  final paint = find.byType(CustomPaint);
  expect(tester.getSize(paint), const Size(200, 150));
  expect(tester.widget<CustomPaint>(paint).painter, isNotNull);
}

Finder _icon(TikumIcons icon) => find.descendant(
  of: find.byType(TikumEmptyState),
  matching: find.byWidgetPredicate((w) => w is TikumIcon && w.icon == icon),
);

void main() {
  test('layers cover each top-level group once in paint order', () {
    for (final scene in TikumIllustration.values) {
      final svg = File(scene.asset).readAsStringSync();
      final ids = RegExp(
        r'^  <g id="([^"]+)"',
        multiLine: true,
      ).allMatches(svg).map((m) => m[1]);
      expect(scene.layers.length, inInclusiveRange(1, 6));
      expect(
        scene.layers.expand((layer) => layer.groups),
        orderedEquals(ids),
        reason: scene.asset,
      );
    }
  });

  test('every layer finishes at full opacity in its drawn position', () {
    for (final scene in TikumIllustration.values) {
      for (final layer in scene.layers) {
        expect(layer.groups, isNotEmpty);
        expect(layer.start, inInclusiveRange(0, 1));
        expect(layer.end, greaterThan(layer.start));
        expect(layer.end, lessThanOrEqualTo(1));
        expect(layer.at(1), (
          offset: Offset.zero,
          turn: 0.0,
          scale: const Offset(1, 1),
          skew: 0.0,
          opacity: 1.0,
        ), reason: '${scene.asset} ${layer.groups}');
      }
    }
  });

  testWidgets('the scene plays once and settles', (tester) async {
    await _pumpScene(tester);
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('reduced motion schedules no frames after loading', (
    tester,
  ) async {
    await _pumpScene(tester, reduced: true);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  test('illustrations use only colours the mapper recolours', () {
    for (final illustration in TikumIllustration.values) {
      final svg = File(illustration.asset).readAsStringSync();
      final colors = RegExp('#([0-9a-fA-F]{6})')
          .allMatches(svg)
          .map((m) => Color(int.parse('FF${m[1]}', radix: 16)))
          .toSet();
      expect(colors, isNotEmpty);
      expect(
        colors.difference(IllustrationColors.roles.keys.toSet()),
        isEmpty,
        reason: illustration.asset,
      );
    }
  });

  test('the mapper follows the mode and the accent', () {
    Color map(ThemeData theme, Color drawn) =>
        IllustrationColors(theme.extension<TikumPalette>()!)
            .substitute(null, 'path', 'fill', drawn);

    final lightTeal = tikumTheme(Brightness.light, TikumAccent.teal);
    expect(map(lightTeal, TikumPalette.dark.accent), TikumAccent.teal.deep);
    expect(map(lightTeal, TikumPalette.dark.ink), TikumPalette.light.ink);
    expect(
      map(lightTeal, TikumPalette.dark.surface),
      TikumPalette.light.surface,
    );
    final darkPink = tikumTheme(Brightness.dark, TikumAccent.pink);
    expect(map(darkPink, TikumPalette.dark.accent), TikumAccent.pink.light);
    expect(map(darkPink, TikumPalette.dark.ink), TikumPalette.dark.ink);
  });

  testWidgets('a short window shows the icon instead of the illustration', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    Future<void> pump(Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          theme: tikumTheme(),
          home: const Scaffold(
            body: TikumEmptyState(
              icon: TikumIcons.chat,
              illustration: TikumIllustration.chats,
              title: 'No chats yet',
            ),
          ),
        ),
      );
    }

    await pump(const Size(412, 917));
    expect(_illustration(TikumIllustration.chats), findsOneWidget);
    expect(_icon(TikumIcons.chat), findsNothing);

    await pump(const Size(917, 412));
    expect(_illustration(TikumIllustration.chats), findsNothing);
    expect(_icon(TikumIcons.chat), findsOneWidget);
  });

  testWidgets('the empty screens show their illustration', (tester) async {
    await pumpTikumApp(tester, api: _emptyApi());
    final router = GoRouter.of(tester.element(find.byType(TikumTabBar)));
    Future<void> open(String path) async {
      router.go(path);
      await tester.pumpAndSettle();
    }

    await open('/sessions');
    expect(find.text('No upcoming sessions'), findsOneWidget);
    expect(_illustration(TikumIllustration.sessions), findsOneWidget);

    await open('/notifications');
    expect(find.text('No notifications yet'), findsOneWidget);
    expect(_illustration(TikumIllustration.notifications), findsOneWidget);

    await open('/friends');
    expect(find.text('No friends yet'), findsOneWidget);
    expect(_illustration(TikumIllustration.friends), findsOneWidget);

    await open('/discover/category/sports');
    expect(find.text('No sessions found'), findsOneWidget);
    expect(_illustration(TikumIllustration.search), findsOneWidget);

    await open('/discover');
    await tester.enterText(find.byType(EditableText), 'padel');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('No sessions found'), findsOneWidget);
    expect(_illustration(TikumIllustration.search), findsOneWidget);

    await open('/inbox');
    expect(find.text('No chats yet'), findsOneWidget);
    expect(_illustration(TikumIllustration.chats), findsOneWidget);

    // A search without matches isn't an empty inbox.
    await tester.enterText(find.byType(EditableText).first, 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No chats match "zzz"'), findsOneWidget);
    expect(_illustration(TikumIllustration.chats), findsNothing);
    expect(_icon(TikumIcons.chat), findsOneWidget);
  });

  testWidgets('choosing an accent recolours the empty screens at once', (
    tester,
  ) async {
    // An earlier test's cached loads never finish inside this test's clock.
    rootBundle.clear();
    svg.cache.clear();
    await pumpTikumApp(tester, api: _emptyApi());
    final app = tester.element(find.byType(TikumTabBar));
    GoRouter.of(app).go('/sessions');
    await tester.pumpAndSettle();

    /// The colours the illustration shows on screen.
    Future<Set<int>> shown() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.descendant(
          of: _illustration(TikumIllustration.sessions),
          matching: find.byType(RepaintBoundary),
        ),
      );
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 3);
        return image.toByteData();
      });
      return {
        for (var i = 0; i < pixels!.lengthInBytes; i += 4)
          // RGBA to ARGB.
          pixels.getUint32(i) >> 8 | 0xFF000000,
      };
    }

    final accents = ProviderScope.containerOf(app)
        .read(accentProvider.notifier);
    for (final accent in TikumAccent.values) {
      await accents.set(accent);
      await tester.pumpAndSettle();
      final colors = await shown();
      for (final other in TikumAccent.values) {
        expect(
          colors.contains(other.light.toARGB32()),
          other == accent,
          reason: '${other.label} on screen with ${accent.label} chosen',
        );
      }
    }
  });
}
