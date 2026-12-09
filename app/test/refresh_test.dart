import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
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
    await tester.pumpAndSettle();

    expect(_homeLoads(transport), 2);
  });
}
