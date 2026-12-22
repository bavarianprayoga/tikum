import 'dart:async';

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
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

Future<_Transport> _pumpDetail(WidgetTester tester, String id) async {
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
        home: SessionDetailScreen(sessionId: id),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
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
  });
}
