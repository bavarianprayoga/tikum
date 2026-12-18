import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/providers.dart' show TikumApi;
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/features/discover/discover_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend. With [hold] on, GET /sessions waits
/// until the test completes its entry in [pending]; with [empty] on, it
/// answers with no sessions.
class _Gate implements ApiTransport {
  _Gate(this._backend);

  final SampleBackend _backend;
  bool hold = false;
  bool empty = false;

  /// Held searches: their `q` and the completer that lets them answer.
  final pending = <(String?, Completer<void>)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final search = method == 'GET' && path == '/sessions';
    if (search && hold) {
      final gate = Completer<void>();
      pending.add((query?['q'], gate));
      await gate.future;
    }
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    if (!search || !empty) return answer;
    if (answer is List) return const <Object?>[];
    if (answer is Map<String, Object?>) {
      return {
        for (final e in answer.entries)
          e.key: e.value is List
              ? const <Object?>[]
              : e.key == 'total'
              ? 0
              : e.value,
      };
    }
    return answer;
  }

  /// Lets the held searches for [q] answer.
  void release(String q) {
    for (final (pq, gate) in pending) {
      if (pq == q && !gate.isCompleted) gate.complete();
    }
  }

  void releaseAll() {
    hold = false;
    for (final (_, gate) in pending) {
      if (!gate.isCompleted) gate.complete();
    }
  }
}

Future<_Gate> _pump(WidgetTester tester) async {
  final backend = fileBackedBackend();
  final gate = _Gate(backend);
  addTearDown(gate.releaseAll);
  await pumpTikumApp(
    tester,
    api: TikumApi(backend: backend, live: gate),
  );
  await tester.tap(
    find.descendant(
      of: find.byType(TikumTabBar),
      matching: find.text('Discover'),
    ),
  );
  await tester.pumpAndSettle();
  return gate;
}

Future<void> _submit(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText), text);
  await tester.testTextInput.receiveAction(TextInputAction.search);
}

/// 40 frames of 16 ms (for when a progress line keeps pumpAndSettle busy).
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Opens the filter sheet, turns on "Slots" and applies it; [beforeApply]
/// runs just before "Show sessions" is tapped.
Future<void> _applySlotsFilter(
  WidgetTester tester, {
  void Function()? beforeApply,
}) async {
  await tester.tap(find.bySemanticsLabel('Filter'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('More filters'));
  await tester.tap(find.text('More filters'));
  await tester.pumpAndSettle();
  final slots = find.byType(TikumToggle);
  await tester.ensureVisible(slots);
  await tester.tap(slots);
  await tester.pumpAndSettle();
  beforeApply?.call();
  await tester.tap(find.text('Show sessions'));
}

/// The results' dimming layer (the outermost one in the results).
AnimatedOpacity _dim(WidgetTester tester) => tester.widget<AnimatedOpacity>(
  find
      .descendant(
        of: find.byType(KeepPreviousResults),
        matching: find.byType(AnimatedOpacity),
      )
      .first,
);

void main() {
  group('Discover motion', () {
    testWidgets('categories and results crossfade', (tester) async {
      await _pump(tester);
      expect(find.byType(TikumCategoryTile), findsWidgets);

      await _submit(tester, 'padel');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Mid-switch: the categories are leaving while the results arrive.
      expect(find.byType(TikumCategoryTile), findsWidgets);
      expect(find.byType(KeepPreviousResults), findsOneWidget);
      final switcher = tester.widget<AnimatedSwitcher>(
        find
            .ancestor(
              of: find.byType(KeepPreviousResults),
              matching: find.byType(AnimatedSwitcher),
            )
            .first,
      );
      expect(switcher.duration, TikumMotion.crossFade);
      expect(switcher.reverseDuration, TikumMotion.crossFade * 0.7);

      await tester.pumpAndSettle();
      expect(find.byType(TikumCategoryTile), findsNothing);
      expect(find.text('2 sessions for “padel”'), findsOneWidget);
    });

    testWidgets('filter change keeps old results dimmed with a progress line', (
      tester,
    ) async {
      final gate = await _pump(tester);
      await _submit(tester, 'padel');
      await tester.pumpAndSettle();
      expect(find.text('Padel Fun Match'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(_dim(tester).opacity, 1);

      await _applySlotsFilter(tester, beforeApply: () => gate.hold = true);
      await _frames(tester);

      expect(gate.pending, isNotEmpty);
      // The old results stay, at 50%, under a 2 px accent line.
      expect(find.text('Padel Fun Match'), findsOneWidget);
      expect(find.text('2 sessions for “padel”'), findsOneWidget);
      expect(_dim(tester).opacity, 0.5);
      final line = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(line.minHeight, 2);
      expect(line.color, TikumPalette.dark.accent);

      gate.releaseAll();
      await _frames(tester);
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('for “padel”'), findsOneWidget);
      expect(_dim(tester).opacity, 1);
      // The new results crossfade in (medium).
      final switcher = tester.widget<AnimatedSwitcher>(
        find
            .descendant(
              of: find.byType(KeepPreviousResults),
              matching: find.byType(AnimatedSwitcher),
            )
            .first,
      );
      expect(switcher.duration, const Duration(milliseconds: 250));
    });

    testWidgets("only the newest query's results show when two loads overlap", (
      tester,
    ) async {
      final gate = await _pump(tester);
      gate.hold = true;
      await _submit(tester, 'board');
      await _frames(tester);
      await _submit(tester, 'padel');
      await _frames(tester);
      expect(gate.pending.map((p) => p.$1), containsAll(['board', 'padel']));

      // The newest answers first, then the older one arrives late.
      gate.release('padel');
      await _frames(tester);
      expect(find.text('2 sessions for “padel”'), findsOneWidget);
      gate.release('board');
      await _frames(tester);
      gate.releaseAll();
      await tester.pumpAndSettle();

      expect(find.text('2 sessions for “padel”'), findsOneWidget);
      expect(find.text('Padel Fun Match'), findsOneWidget);
      expect(find.textContaining('for “board”'), findsNothing);
    });

    testWidgets('empty result after a filter still shows the empty state', (
      tester,
    ) async {
      final gate = await _pump(tester);
      await _submit(tester, 'padel');
      await tester.pumpAndSettle();
      expect(find.text('Padel Fun Match'), findsOneWidget);

      await _applySlotsFilter(tester, beforeApply: () => gate.empty = true);
      await tester.pumpAndSettle();

      expect(find.text('No sessions found'), findsOneWidget);
      expect(find.text('Padel Fun Match'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });
  });
}
