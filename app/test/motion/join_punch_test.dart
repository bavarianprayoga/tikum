import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/motion_widgets.dart';
import 'package:tikum/core/widgets/ticket.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend. [holdSessionGet] holds GET
/// /sessions/s26 until it completes; [refuseJoin] refuses every join with
/// 409, as the API does when the session filled up meanwhile.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  Completer<void>? holdSessionGet;
  bool refuseJoin = false;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (refuseJoin && method == 'POST' && path.endsWith('/join')) {
      throw const TikumApiException(
        409,
        'This session is full',
        code: 'SESSION_FULL',
      );
    }
    final hold = holdSessionGet;
    if (hold != null && method == 'GET' && path == '/sessions/s26') {
      await hold.future;
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

Widget _reducedMotion(bool reduced, Widget? child) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
    child: child!,
  ),
);

Future<_Transport> _pumpDetail(
  WidgetTester tester,
  String id, {
  bool reduced = false,
}) async {
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
      ],
      child: MaterialApp(
        theme: tikumTheme(),
        builder: (context, child) => _reducedMotion(reduced, child),
        home: SessionDetailScreen(sessionId: id),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

Future<void> _pumpMeter(
  WidgetTester tester,
  int filled,
  int max, {
  bool reduced = false,
}) => tester.pumpWidget(
  MaterialApp(
    theme: tikumTheme(),
    builder: (context, child) => _reducedMotion(reduced, child),
    home: Scaffold(
      body: Center(
        child: TikumSlotMeter(filled: filled, max: max),
      ),
    ),
  ),
);

Finder _hole(int i) => find.byKey(ValueKey('slot-hole-$i'));

double _scale(WidgetTester tester, int i) =>
    tester.widget<ScaleTransition>(_hole(i)).scale.value;

/// The colour the hole is drawn with right now.
Color? _holeColor(WidgetTester tester, int i) {
  final box = tester.widget<DecoratedBox>(
    find.descendant(of: _hole(i), matching: find.byType(DecoratedBox)).first,
  );
  return (box.decoration as BoxDecoration).color;
}

/// Records HapticFeedback calls (their type, e.g.
/// "HapticFeedbackType.lightImpact").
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

/// The page's Join button (its label stays laid out while busy).
TikumButton _joinButton(WidgetTester tester) => tester.widget<TikumButton>(
  find
      .ancestor(
        of: find.textContaining('Join for ', skipOffstage: false),
        matching: find.byType(TikumButton, skipOffstage: false),
      )
      .first,
);

Future<void> _openJoinDialog(WidgetTester tester) async {
  await tester.tap(find.textContaining('Join for '));
  await tester.pumpAndSettle();
}

Future<void> _pumpFrames(WidgetTester tester, int frames) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  group('slot meter', () {
    testWidgets('meter punches the new hole', (tester) async {
      await _pumpMeter(tester, 4, 10);
      await tester.pumpAndSettle();
      final filledColor = _holeColor(tester, 0);
      expect(_holeColor(tester, 4), isNot(filledColor));

      await _pumpMeter(tester, 5, 10);
      // The punch starts on the frame after the change.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(_scale(tester, 4), lessThan(1));
      expect(_scale(tester, 4), greaterThanOrEqualTo(0.5 - 1e-6));
      // Mid-roll: the old digit leaves while the new one comes in; "/10"
      // holds still.
      expect(find.text('4'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.textContaining('/10'), findsOneWidget);
      expect(find.text('1'), findsNothing);
      expect(find.text('0'), findsNothing);

      final samples = <double>[];
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        samples.add(_scale(tester, 4));
        for (var j = 0; j < 10; j++) {
          if (j != 4) expect(_scale(tester, j), 1, reason: 'hole $j');
        }
      }
      expect(samples.reduce(math.min), greaterThanOrEqualTo(0.5 - 1e-6));

      await tester.pumpAndSettle();
      expect(_scale(tester, 4), 1);
      expect(_holeColor(tester, 4), filledColor);
      expect(find.text('4/10'), findsNothing);
      expect(find.text('5/10'), findsOneWidget);
      expect(find.byType(TikumCountTicker), findsOneWidget);
    });

    testWidgets('no punch when filled drops or max changes', (tester) async {
      Future<void> expectNoPunch() async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          for (var j = 0; j < 10; j++) {
            expect(_scale(tester, j), 1, reason: 'hole $j');
          }
        }
        await tester.pumpAndSettle();
      }

      await _pumpMeter(tester, 5, 10);
      await tester.pumpAndSettle();

      await _pumpMeter(tester, 4, 10);
      await expectNoPunch();

      await _pumpMeter(tester, 5, 12);
      await expectNoPunch();

      // Two at once is not a punch either.
      await _pumpMeter(tester, 7, 12);
      await expectNoPunch();
    });

    testWidgets('reduced motion: the fill is instant and nothing scales', (
      tester,
    ) async {
      await _pumpMeter(tester, 4, 10, reduced: true);
      await tester.pumpAndSettle();
      final filledColor = _holeColor(tester, 0);

      await _pumpMeter(tester, 5, 10, reduced: true);
      await tester.pump();
      expect(_holeColor(tester, 4), filledColor);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(_scale(tester, 4), 1);
      }
      expect(find.text('5/10'), findsOneWidget);
      expect(find.text('4/10'), findsNothing);
    });
  });

  group('join', () {
    testWidgets('join keeps the button busy until the refreshed session '
        'arrives', (tester) async {
      final transport = await _pumpDetail(tester, 's26');
      await _openJoinDialog(tester);

      final refetch = Completer<void>();
      transport.holdSessionGet = refetch;
      await tester.tap(find.text('Join session'));
      // The popup closes and the join returns; the refetch is held.
      await _pumpFrames(tester, 30);

      expect(_joinButton(tester).busy, isTrue);
      expect(find.text('Leave'), findsNothing);
      expect(find.textContaining('You joined'), findsNothing);

      transport.holdSessionGet = null;
      refetch.complete();
      await tester.pumpAndSettle();

      expect(find.text('Leave'), findsOneWidget);
      expect(
        find.textContaining('Join for ', skipOffstage: false),
        findsNothing,
      );
      expect(find.textContaining('You joined'), findsOneWidget);
    });

    testWidgets('the bar morphs: Join fades out of its button as Leave '
        'grows in', (tester) async {
      await _pumpDetail(tester, 's26');
      await _openJoinDialog(tester);
      await tester.tap(find.text('Join session'));

      final leave = find.text('Leave');
      for (var i = 0; i < 60 && leave.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(leave, findsOneWidget);
      // The Join label is still fading out of the same button (Chat).
      expect(
        find.textContaining('Join for ', skipOffstage: false),
        findsOneWidget,
      );

      await tester.pumpAndSettle();
      expect(leave, findsOneWidget);
      expect(find.bySemanticsLabel('Leave session'), findsOneWidget);
      expect(
        tester.getSize(find.widgetWithText(TikumButton, 'Chat')).width /
            tester.getSize(find.widgetWithText(TikumButton, 'Leave')).width,
        closeTo(1.6, .01),
      );
      expect(
        find.textContaining('Join for ', skipOffstage: false),
        findsNothing,
      );
    });

    testWidgets('haptic fires once on success', (tester) async {
      final haptics = _recordHaptics(tester);
      await _pumpDetail(tester, 's26');
      await _openJoinDialog(tester);
      await tester.tap(find.text('Join session'));
      await tester.pumpAndSettle();

      expect(find.text('Leave'), findsOneWidget);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
    });

    testWidgets('failed join: no punch, no haptic, button idle, error shown', (
      tester,
    ) async {
      final haptics = _recordHaptics(tester);
      final transport = await _pumpDetail(tester, 's26');
      transport.refuseJoin = true;
      await _openJoinDialog(tester);
      await tester.tap(find.text('Join session'));

      final holes = find.descendant(
        of: find.byType(TikumSlotMeter),
        matching: find.byType(ScaleTransition),
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        for (final e in holes.evaluate()) {
          expect((e.widget as ScaleTransition).scale.value, 1);
        }
      }
      await tester.pumpAndSettle();

      expect(find.text('This session is full'), findsOneWidget);
      expect(find.textContaining('You joined'), findsNothing);
      expect(haptics, isEmpty);
      expect(_joinButton(tester).busy, isFalse);
    });

    testWidgets('reduced motion: the bar swaps and the haptic still fires', (
      tester,
    ) async {
      final haptics = _recordHaptics(tester);
      await _pumpDetail(tester, 's26', reduced: true);
      await _openJoinDialog(tester);
      await tester.tap(find.text('Join session'));
      await tester.pumpAndSettle();

      expect(find.text('Leave'), findsOneWidget);
      expect(
        find.textContaining('Join for ', skipOffstage: false),
        findsNothing,
      );
      expect(haptics, ['HapticFeedbackType.lightImpact']);
    });
  });
}
