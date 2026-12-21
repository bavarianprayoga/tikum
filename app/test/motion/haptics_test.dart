import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/widgets/labels.dart' show TikumSectionTitle;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/haptics.dart';
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/profile_widgets.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/features/participants/manage_participants_screen.dart';
import 'package:tikum/features/users/other_profile_screen.dart';

import '../test_app.dart';

/// Records HapticFeedback calls by type, e.g. "HapticFeedbackType.lightImpact".
List<String> _recordHaptics(WidgetTester tester) {
  final haptics = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') {
      haptics.add('${call.arguments}');
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return haptics;
}

const _success = 'HapticFeedbackType.lightImpact';

Future<void> _pumpWidget(WidgetTester tester, Widget child) =>
    tester.pumpWidget(
      MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(body: Center(child: child)),
      ),
    );

Future<void> _pumpScreen(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (_, _) => screen)],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(fileBackedApi())],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

/// Lets a toast hide so no timer outlives the test.
Future<void> _dismissToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('TikumHaptics.success is a light impact', (tester) async {
    final haptics = _recordHaptics(tester);
    await TikumHaptics.success();
    expect(haptics, [_success]);
  });

  group('a finished hold', () {
    Future<List<String>> pumpHold(WidgetTester tester) async {
      final confirmed = <String>[];
      await _pumpWidget(
        tester,
        SizedBox(
          width: 300,
          child: TikumHoldButton(
            label: 'Hold to delete',
            semanticLabel: 'Delete account',
            hint: 'Keep holding',
            onConfirmed: () => confirmed.add('confirmed'),
          ),
        ),
      );
      return confirmed;
    }

    testWidgets('taps once as it confirms', (tester) async {
      final haptics = _recordHaptics(tester);
      final confirmed = await pumpHold(tester);
      final finger = await tester.startGesture(
        tester.getCenter(find.byType(TikumHoldButton)),
      );
      await tester.pump();
      await tester.pump(TikumMotion.hold + const Duration(milliseconds: 20));
      await finger.up();
      await tester.pumpAndSettle();
      expect(confirmed, ['confirmed']);
      expect(haptics, [_success]);
    });

    testWidgets('a hold let go early is silent', (tester) async {
      final haptics = _recordHaptics(tester);
      final confirmed = await pumpHold(tester);
      final finger = await tester.startGesture(
        tester.getCenter(find.byType(TikumHoldButton)),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await finger.up();
      await tester.pumpAndSettle();
      expect(confirmed, isEmpty);
      expect(haptics, isEmpty);
    });
  });

  group('an accepted request', () {
    testWidgets('a friend request Accept taps once it worked', (tester) async {
      final haptics = _recordHaptics(tester);
      await _pumpWidget(
        tester,
        TikumAnswerButtons(
          onDecline: () => Future<bool>.value(true),
          onAccept: () => Future<bool>.value(true),
        ),
      );
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(haptics, [_success]);
    });

    testWidgets('Decline, or an Accept that failed, is silent', (tester) async {
      final haptics = _recordHaptics(tester);
      await _pumpWidget(
        tester,
        TikumAnswerButtons(
          onDecline: () => Future<bool>.value(true),
          // A Future<bool> of false: the call failed. (An async closure, or
          // an untyped Future.value, would make a Future<void> here.)
          onAccept: () => Future<bool>.value(false),
        ),
      );
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(haptics, isEmpty);
      await tester.tap(find.text('Decline'));
      await tester.pumpAndSettle();
      expect(haptics, isEmpty);
    });

    testWidgets('Accept on a profile that asked me', (tester) async {
      final haptics = _recordHaptics(tester);
      await _pumpScreen(tester, const OtherProfileScreen(userId: 'u-nadia'));
      await tester.tap(find.widgetWithText(TikumButton, 'Accept'));
      await tester.pumpAndSettle();
      expect(haptics, [_success]);
      await _dismissToast(tester);
    });

    testWidgets('approving a join request in Manage participants', (
      tester,
    ) async {
      final haptics = _recordHaptics(tester);
      await _pumpScreen(
        tester,
        const ManageParticipantsScreen(sessionId: 's19'),
      );
      final andre = find.ancestor(
        of: find.text('Andre Putra'),
        matching: find.byType(TikumUserRow),
      );
      await tester.tap(
        find.descendant(
          of: andre,
          matching: find.byWidgetPredicate(
            (w) => w is TikumIcon && w.icon == TikumIcons.check,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Requests'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(TikumSectionTitle, 'Requests'),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      expect(haptics, [_success]);
    });
  });
}
