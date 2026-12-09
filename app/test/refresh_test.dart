import 'dart:async' show unawaited;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show RefreshIndicator, Scaffold;
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/bars.dart' show TikumTabBar;
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend);

  final SampleBackend _backend;
  final paths = <String>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    if (method == 'GET') paths.add(path);
    return _backend.handle(method, path, query: query, body: body);
  }
}

Future<_RecordingTransport> _pumpHome(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend);
  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
        authProvider.overrideWith(
          () => AuthNotifier(const AuthState(signedIn: true)),
        ),
        fixedLocation(),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

int _homeLoads(_RecordingTransport t) =>
    t.paths.where((p) => p == '/home').length;

int _searches(_RecordingTransport t) =>
    t.paths.where((p) => p == '/sessions').length;

Future<void> _openDiscover(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(TikumTabBar),
      matching: find.text('Discover'),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pullDown(WidgetTester tester) async {
  await tester.fling(find.byType(RefreshIndicator), const Offset(0, 500), 1000);
  await tester.pumpAndSettle();
}

void _resume(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  // architecture.md § Data freshness: lists load on open, on
  // pull-to-refresh and when the app returns to the foreground.
  testWidgets('pulling Home down loads it again', (tester) async {
    final transport = await _pumpHome(tester);
    expect(_homeLoads(transport), 1);

    await tester.fling(
      find.byType(Scrollable).first,
      const Offset(0, 500),
      1000,
    );
    await tester.pumpAndSettle();

    expect(_homeLoads(transport), 2);
  });

  testWidgets('returning to the foreground loads Home again', (tester) async {
    final transport = await _pumpHome(tester);
    expect(_homeLoads(transport), 1);

    _resume(tester);
    await tester.pumpAndSettle();

    expect(_homeLoads(transport), 2);
  });

  // BB-01-08: the Discover lists load again too.
  group('a category list', () {
    Future<_RecordingTransport> openSports(WidgetTester tester) async {
      final transport = await _pumpHome(tester);
      await _openDiscover(tester);
      await tester.tap(find.text('Sports'));
      await tester.pumpAndSettle();
      expect(_searches(transport), 1);
      return transport;
    }

    testWidgets('loads again when pulled down', (tester) async {
      final transport = await openSports(tester);
      await _pullDown(tester);
      expect(_searches(transport), 2);
    });

    testWidgets('loads again when the app returns to the foreground', (
      tester,
    ) async {
      final transport = await openSports(tester);
      _resume(tester);
      await tester.pumpAndSettle();
      expect(_searches(transport), 2);
    });

    testWidgets('loads again when reopened', (tester) async {
      final transport = await openSports(tester);
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sports'));
      await tester.pumpAndSettle();
      expect(_searches(transport), 2);
    });
  });

  testWidgets('search results load again when pulled down', (tester) async {
    final transport = await _pumpHome(tester);
    await _openDiscover(tester);
    await tester.enterText(find.byType(EditableText), 'badminton');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(_searches(transport), 1);

    await _pullDown(tester);
    expect(_searches(transport), 2);
  });

  // BB-05-04: the host's session page keeps its participants, so
  // Participants and Mark attendance load them again each time they open.
  for (final (id, card) in [
    ('s19', 'Manage participants'),
    // s1 is under way at the sample "now", so attendance is open.
    ('s1', 'Mark attendance'),
  ]) {
    testWidgets('$card loads the participants each time it opens', (
      tester,
    ) async {
      final transport = await _pumpHome(tester);
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      int loads() => transport.paths
          .where((p) => p == '/sessions/$id/participants')
          .length;

      unawaited(router.push('/session/$id'));
      await tester.pumpAndSettle();
      final onPage = loads();
      expect(onPage, 1);

      for (var opens = 1; opens <= 2; opens++) {
        await tester.tap(find.text(card));
        await tester.pumpAndSettle();
        expect(loads(), onPage + opens);
        router.pop();
        await tester.pumpAndSettle();
      }
    });
  }

  // Closing the session drops its participants, also after Invite friends
  // (which reads them).
  testWidgets('reopening a hosted session loads its participants again', (
    tester,
  ) async {
    final transport = await _pumpHome(tester);
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    int loads() =>
        transport.paths.where((p) => p == '/sessions/s19/participants').length;

    unawaited(router.push('/session/s19'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage participants'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Invite friends'));
    await tester.pumpAndSettle();
    final before = loads();

    for (var i = 0; i < 3; i++) {
      router.pop();
      await tester.pumpAndSettle();
    }
    unawaited(router.push('/session/s19'));
    await tester.pumpAndSettle();
    expect(loads(), before + 1);
  });
}
