import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/skeleton.dart';
import 'package:tikum/core/widgets/ticket.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/features/sessions/my_sessions_screen.dart';

import 'test_app.dart';

/// Answers from the sample backend, but a GET of a path in [offline] gets no
/// answer, and one of a path in [empty] has no items.
class _Transport implements ApiTransport {
  _Transport(this._backend);

  final SampleBackend _backend;
  final offline = <String>{};
  final empty = <String>{};

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (offline.contains(path)) {
      throw const TikumApiException(
        0,
        connectionErrorMessage,
        code: TikumApiException.networkUnavailable,
      );
    }
    if (empty.contains(path)) {
      return {'items': <Object?>[], 'next_cursor': null};
    }
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// The app on Home, with the path [offline] failing or [empty] without
/// items.
Future<_Transport> _pump(
  WidgetTester tester, {
  String? offline,
  String? empty,
}) async {
  final backend = fileBackedBackend();
  final transport = _Transport(backend);
  if (offline != null) transport.offline.add(offline);
  if (empty != null) transport.empty.add(empty);
  await pumpTikumApp(
    tester,
    api: TikumApi(backend: backend, live: transport),
  );
  return transport;
}

/// Long enough for [tikumRetry]'s three tries.
Future<void> _giveUp(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _openSessions(WidgetTester tester) => tester.tap(
  find.descendant(
    of: find.byType(TikumTabBar),
    matching: find.text('Sessions'),
  ),
);

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(HomeScreen)));

Finder get _rows => find.descendant(
  of: find.byType(MySessionsScreen),
  matching: find.byType(TikumSessionListRow),
);

// Finding 4: an error had nothing to press, and a failed reload replaced
// what was on screen with it.
void main() {
  testWidgets('Sessions keeps its list when loading it again fails', (
    tester,
  ) async {
    final transport = await _pump(tester);
    await _openSessions(tester);
    await tester.pumpAndSettle();
    final rows = _rows.evaluate().length;
    expect(rows, greaterThan(0));

    // As coming back to the app offline does.
    transport.offline.add('/me/sessions');
    ProviderScope.containerOf(tester.element(find.byType(MySessionsScreen)))
        .invalidate(mySessionsProvider);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      expect(_rows, findsNWidgets(rows));
    }
  });

  testWidgets('Sessions: Try again loads the list', (tester) async {
    final transport = await _pump(tester, offline: '/me/sessions');
    await _openSessions(tester);
    await _giveUp(tester);
    expect(find.text("Couldn't load your sessions"), findsOneWidget);

    transport.offline.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(_rows, findsWidgets);
  });

  testWidgets('Sessions: the empty tab can be pulled to refresh', (
    tester,
  ) async {
    final transport = await _pump(tester, empty: '/me/sessions');
    await _openSessions(tester);
    await tester.pumpAndSettle();
    expect(find.text('No upcoming sessions'), findsOneWidget);

    transport.empty.clear();
    await tester.timedDrag(
      find.text('No upcoming sessions'),
      const Offset(0, 400),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(_rows, findsWidgets);
  });

  testWidgets('the session page: Try again loads it', (tester) async {
    final transport = await _pump(tester, offline: '/sessions/s4');
    unawaited(_router(tester).push('/session/s4'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Still trying: no error yet.
    expect(find.byType(TikumSessionSkeleton), findsOneWidget);
    expect(find.text("Couldn't load this session"), findsNothing);
    await _giveUp(tester);
    expect(find.text("Couldn't load this session"), findsOneWidget);

    transport.offline.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byType(TikumSessionTicket), findsOneWidget);
  });

  // The lookup never ended: Use this location stayed off for good.
  testWidgets('the location map: Try again looks the spot up', (tester) async {
    final transport = await _pump(tester, offline: '/places/reverse-geocode');
    unawaited(_router(tester).push('/create/location'));
    await _giveUp(tester);
    expect(find.text(connectionErrorMessage), findsOneWidget);
    expect(find.text('Use this location'), findsNothing);

    transport.offline.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Use this location'), findsOneWidget);
  });

  testWidgets('the home area map: Try again finds the area', (tester) async {
    final transport = await _pump(tester, offline: '/areas/nearby');
    unawaited(_router(tester).push('/settings/home-area'));
    await _giveUp(tester);
    expect(find.text('Finding the area…'), findsNothing);
    expect(find.text('Set as home area'), findsNothing);

    transport.offline.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Set as home area'), findsOneWidget);
  });

  testWidgets('the home area map: no area there is said', (tester) async {
    await _pump(tester, empty: '/areas/nearby');
    unawaited(_router(tester).push('/settings/home-area'));
    await tester.pumpAndSettle();
    expect(find.text('Finding the area…'), findsNothing);
  });
}
