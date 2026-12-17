import 'dart:async';
import 'dart:ui' show GestureSettings;

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/labels.dart';
import 'package:tikum/core/widgets/theme_spread.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';
import 'package:tikum/features/users/other_profile_screen.dart';
import 'package:tikum/features/users/profile_screen.dart';
import 'package:tikum/features/users/settings_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend; GET [held] waits for [gate].
class _Held implements ApiTransport {
  _Held(this._backend, this.held);

  final SampleBackend _backend;
  final String held;
  final gate = Completer<void>();

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (path == held) await gate.future;
    return _backend.handle(method, path, query: query, body: body);
  }
}

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

/// The avatars drawn at [size] anywhere on screen.
Finder _avatar(double size) =>
    find.byWidgetPredicate((w) => w is TikumAvatar && w.size == size);

void main() {
  testWidgets('Danger Zone exposes one delete action', (tester) async {
    await pumpTikumApp(tester);
    unawaited(_router(tester).push('/settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete account'));
    await tester.pumpAndSettle();
    expect(find.text('Danger Zone'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Delete account')).hint,
      'Removes your profile and friends for good.',
    );
  });
  group('the avatar grows into the profile', () {
    testWidgets('from a friend row, and the page waits for it to land', (
      tester,
    ) async {
      final backend = fileBackedBackend();
      final api = _Held(backend, '/users/u-raka');
      await pumpTikumApp(
        tester,
        api: TikumApi(backend: backend, live: api),
      );
      unawaited(_router(tester).push('/friends'));
      await tester.pumpAndSettle();
      final row = find.ancestor(
        of: find.text('Raka Pratama'),
        matching: find.byType(Row),
      );
      final from = tester.getRect(
        find.descendant(of: row.first, matching: find.byType(TikumAvatar)),
      );

      await tester.tap(find.text('Raka Pratama'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      // Between the two sizes, on its way to the middle of the page.
      final flying = tester.getRect(find.byType(FittedBox).last);
      expect(flying.width, inExclusiveRange(from.width, 88));
      final initials = tester.widget<RichText>(
        find
            .descendant(
              of: find.byType(FittedBox).last,
              matching: find.byType(RichText),
            )
            .first,
      );
      expect(
        initials.text.style?.decoration ?? TextDecoration.none,
        TextDecoration.none,
      );

      // The photo, the name and the handle are there before the profile is.
      await tester.pump(const Duration(milliseconds: 600));
      final page = find.byType(OtherProfileScreen);
      expect(
        find.descendant(of: page, matching: find.text('Raka Pratama')),
        findsOneWidget,
      );
      final landed = tester.getRect(_avatar(88));
      expect(landed.width, 88);

      api.gate.complete();
      await tester.pumpAndSettle();
      expect(tester.getRect(_avatar(88)), landed, reason: 'nothing moves');
      expect(find.text('Message'), findsOneWidget);

      _router(tester).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(page, findsNothing);
    });

    testWidgets('a profile opened from a link has none', (tester) async {
      await pumpTikumApp(tester);
      unawaited(_router(tester).push('/user/u-raka'));
      await tester.pumpAndSettle();
      expect(
        find.ancestor(of: _avatar(88), matching: find.byType(Hero)),
        findsNothing,
      );
      expect(tester.widget<TikumAvatar>(_avatar(88)).heroTag, isNull);
    });

    testWidgets("Home's avatar into my profile", (tester) async {
      await pumpTikumApp(tester);
      await tester.tap(_avatar(32));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(FittedBox), findsWidgets);
      await tester.pumpAndSettle();
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(tester.widget<TikumAvatar>(_avatar(72)).heroTag, myAvatarHero);
    });
  });

  group('pull a photo away', () {
    Future<void> open(WidgetTester tester) async {
      await pumpTikumApp(tester);
      // A phone's touch slop: 8 px, less than Flutter's default of 18.
      tester.view.gestureSettings = const GestureSettings(
        physicalTouchSlop: 24,
        physicalDoubleTapSlop: 300,
      );
      await tester.pump();
      final router = _router(tester);
      unawaited(router.push('/chat/c-s1'));
      await tester.pumpAndSettle();
      unawaited(router.push('/chat/c-s1/media/m-s1-5/0'));
      await tester.pumpAndSettle();
    }

    final viewer = find.byType(MediaViewerScreen);
    final photo = find.byType(InteractiveViewer);
    double black(WidgetTester tester) => tester
        .widget<Scaffold>(
          find.descendant(of: viewer, matching: find.byType(Scaffold)),
        )
        .backgroundColor!
        .a;

    testWidgets('a short pull springs back', (tester) async {
      await open(tester);
      final at = tester.getCenter(photo);
      final finger = await tester.startGesture(at);
      for (var i = 0; i < 18; i++) {
        await finger.moveBy(const Offset(0, 4));
      }
      await tester.pump();
      expect(tester.getCenter(photo).dy, greaterThan(at.dy + 40));
      expect(black(tester), lessThan(0.9));
      await finger.up();
      await tester.pumpAndSettle();
      expect(viewer, findsOneWidget);
      expect(tester.getCenter(photo), at);
      expect(black(tester), 1);
    });

    for (final (name, by) in [
      ('down', const Offset(0, 130)),
      ('up', const Offset(0, -130)),
    ]) {
      testWidgets('a long pull $name closes it', (tester) async {
        await open(tester);
        final finger = await tester.startGesture(tester.getCenter(photo));
        for (var i = 0; i < 40; i++) {
          await finger.moveBy(by / 32);
        }
        await tester.pump();
        expect(find.byType(ChatScreen), findsOneWidget);
        await finger.up();
        await tester.pumpAndSettle();
        expect(viewer, findsNothing);
        expect(find.byType(ChatScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('zoomed in, a drag moves around in the photo', (tester) async {
      await open(tester);
      final zoom = tester
          .widget<InteractiveViewer>(photo)
          .transformationController!;
      zoom.value = Matrix4.diagonal3Values(2, 2, 1);
      await tester.pumpAndSettle();
      await tester.drag(photo, const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(viewer, findsOneWidget);
      expect(black(tester), 1);
    });
  });

  group('the new theme spreads from the tap', () {
    Finder circle() => find.byWidgetPredicate(
      (w) =>
          w is CustomPaint && '${w.painter.runtimeType}' == '_OutsidePainter',
    );

    Future<void> chooseLight(WidgetTester tester) async {
      unawaited(_router(tester).push('/settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Theme'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Theme'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Light'));
      await tester.pump();
    }

    Brightness look(WidgetTester tester) =>
        Theme.of(tester.element(find.byType(SettingsScreen))).brightness;

    testWidgets('over a picture of the old screen', (tester) async {
      await pumpTikumApp(tester);
      await chooseLight(tester);
      await tester.pump();
      expect(circle(), findsOneWidget);
      // The new theme is there at once, under the picture.
      await tester.pump(const Duration(milliseconds: 20));
      expect(look(tester), Brightness.light);
      await tester.pumpAndSettle();
      expect(circle(), findsNothing);
    });

    testWidgets('reduced motion just changes it', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpTikumApp(tester);
      await chooseLight(tester);
      expect(circle(), findsNothing);
      await tester.pumpAndSettle();
      expect(look(tester), Brightness.light);
    });

    testWidgets('a theme that looks the same changes nothing', (tester) async {
      var changed = 0;
      await tester.pumpWidget(
        TikumThemeSpread(
          builder: (context, spreading) => MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => TikumThemeSpread.run(
                  context,
                  to: Brightness.light,
                  change: () async => changed++,
                ),
                child: const Text('Light'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Light'));
      await tester.pump();
      expect(changed, 1);
      expect(circle(), findsNothing);
    });
  });
}
