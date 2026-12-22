import 'dart:async';
import 'dart:ui' show GestureSettings;

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/features/chats/chat_screen.dart';
import 'package:tikum/features/chats/media_viewer_screen.dart';
import 'package:tikum/features/users/settings_screen.dart';

import '../test_app.dart';

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

void main() {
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
  });
}
