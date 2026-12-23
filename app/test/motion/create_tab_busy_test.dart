import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiTransport, TikumApiException;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/features/sessions/create_session_screen.dart';

import '../test_app.dart';

/// Answers from the sample backend; the drafts load (GET
/// /me/sessions?scope=drafts) waits for [gate] and, with [fail], fails with
/// it.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  Completer<void>? gate;
  TikumApiException? fail;
  var draftLoads = 0;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET' &&
        path == '/me/sessions' &&
        query?['scope'] == 'drafts') {
      draftLoads++;
      if (gate case final gate?) await gate.future;
      if (fail case final error?) throw error;
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

Future<_Transport> _pump(WidgetTester tester) async {
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  await pumpTikumApp(
    tester,
    api: TikumApi(backend: backend, live: transport),
  );
  // Drafts load on the tap, through the gate.
  transport.gate = Completer<void>();
  ProviderScope.containerOf(tester.element(find.byType(TikumTabBar)))
      .invalidate(draftsProvider);
  return transport;
}

Finder get _createTab => find.descendant(
  of: find.byType(TikumTabBar),
  matching: find.text('Create'),
);

Finder get _spinner => find.descendant(
  of: find.byType(TikumTabBar, skipOffstage: false),
  matching: find.byType(CircularProgressIndicator, skipOffstage: false),
);

/// Pumps 16 ms frames until [done] (at most 60), never waiting on the
/// spinner to settle.
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 60 && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// The sheet or the form opened from the Create tab.
int _opened(WidgetTester tester) =>
    find.byType(TikumSheet, skipOffstage: false).evaluate().length +
    find.byType(CreateSessionScreen, skipOffstage: false).evaluate().length;

void main() {
  group('Create tab shows it is opening', () {
    testWidgets('leaving while drafts load cancels the pending open', (
      tester,
    ) async {
      final transport = await _pump(tester);
      await tester.tap(_createTab);
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(TikumTabBar),
          matching: find.text('Discover'),
        ),
      );
      await tester.pump();
      transport.gate!.complete();
      await tester.pumpAndSettle();
      expect(_opened(tester), 0);
      expect(_spinner, findsNothing);
    });

    testWidgets('second tap during loading does not open a second sheet', (
      tester,
    ) async {
      final transport = await _pump(tester);

      await tester.tap(_createTab);
      await tester.pump(const Duration(milliseconds: 16));
      final loads = transport.draftLoads;
      await tester.tap(_createTab);
      await tester.pump(const Duration(milliseconds: 16));
      expect(_spinner, findsOneWidget);

      transport.gate!.complete();
      await _pumpUntil(tester, () => _spinner.evaluate().isEmpty);
      await tester.pumpAndSettle();
      expect(transport.draftLoads, loads);
      expect(_opened(tester), 1);
    });

    // Offline: the drafts load is retried, which only happens while
    // something listens to it. Create never opened, and no other action
    // (runOnce) worked until the app was restarted.
    testWidgets('offline, the form opens and the next tap asks again', (
      tester,
    ) async {
      final transport = await _pump(tester);
      transport
        ..fail = const TikumApiException(0, 'Offline')
        ..gate = null;

      await tester.tap(_createTab);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(CreateSessionScreen), findsOneWidget);
      expect(await runOnce(() async {}), isTrue);

      transport.fail = null;
      await tester.tap(find.bySemanticsLabel('Close'));
      await tester.pumpAndSettle();
      await tester.tap(_createTab);
      await tester.pumpAndSettle();
      expect(find.text('Futsal Night'), findsOneWidget);
    });

    testWidgets('spinner clears if the drafts fail to load', (tester) async {
      final transport = await _pump(tester);
      transport.fail = const TikumApiException(404, 'Not found');

      await tester.tap(_createTab);
      await tester.pump(const Duration(milliseconds: 16));
      expect(_spinner, findsOneWidget);

      transport.gate!.complete();
      await _pumpUntil(tester, () => _spinner.evaluate().isEmpty);
      expect(_spinner, findsNothing);
      await tester.pumpAndSettle();
      // As with no drafts, the form opens.
      expect(find.byType(CreateSessionScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
