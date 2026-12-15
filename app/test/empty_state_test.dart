import 'dart:convert';
import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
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
  (w) =>
      w is SvgPicture &&
      w.bytesLoader is SvgAssetLoader &&
      (w.bytesLoader as SvgAssetLoader).assetName == illustration.asset,
);

Finder _icon(TikumIcons icon) => find.descendant(
  of: find.byType(TikumEmptyState),
  matching: find.byWidgetPredicate((w) => w is TikumIcon && w.icon == icon),
);

void main() {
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
}
