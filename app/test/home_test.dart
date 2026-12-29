import 'dart:async' show Completer;

import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/skeleton.dart' show BrowseLoading;

import 'test_app.dart';

/// Answers from the sample backend; the tickets wait for [tickets].
class _LateTickets implements ApiTransport {
  _LateTickets(this._backend);

  final SampleBackend _backend;
  final tickets = Completer<void>();

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (path == '/me/sessions') await tickets.future;
    return _backend.handle(method, path, query: query, body: body);
  }
}

void main() {
  testWidgets('Home leads with my next tickets and the categories', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    expect(find.text('Your tickets'), findsOneWidget);
    expect(find.text('No tickets yet'), findsNothing);
    // Board Game Night is Happening now, so it isn't a ticket as well.
    expect(find.text('Board Game Night'), findsOneWidget);
    expect(find.text('Browse by category'), findsOneWidget);
    // No day header above them, so a ticket shows its date.
    expect(find.text('Sat 15 Nov'), findsWidgets);
    expect(find.text('Tomorrow'), findsNothing);
  });

  group('Home waits for my tickets', () {
    /// Home with everything but the tickets loaded.
    Future<_LateTickets> pumpLate(WidgetTester tester) async {
      final backend = fileBackedBackend();
      final late = _LateTickets(backend);
      addTearDown(() {
        if (!late.tickets.isCompleted) late.tickets.complete();
      });
      await pumpTikumApp(
        tester,
        api: TikumApi(backend: backend, live: late),
        settle: false,
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      return late;
    }

    testWidgets('so they never push the page down', (tester) async {
      final late = await pumpLate(tester);
      expect(find.byType(BrowseLoading), findsOneWidget);
      expect(find.text('Browse by category'), findsNothing);

      late.tickets.complete();
      await tester.pumpAndSettle();
      expect(find.text('Your tickets'), findsOneWidget);
      expect(find.byType(BrowseLoading), findsNothing);
    });

    testWidgets('but not for long', (tester) async {
      await pumpLate(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Browse by category'), findsOneWidget);
      expect(find.text('Your tickets'), findsNothing);
    });

    testWidgets('and shows without them when they fail', (tester) async {
      final late = await pumpLate(tester);
      late.tickets.completeError(const TikumApiException(404, 'Gone'));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Browse by category'), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });
}
