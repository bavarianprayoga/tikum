import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/discover/filter_sheet.dart';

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
    paths.add('$method $path');
    return _backend.handle(method, path, query: query, body: body);
  }
}

void main() {
  // app-structure.md § Discover: the apply button reads "Show sessions",
  // without a count, which would need a request on every filter change.
  testWidgets('the filter sheet shows no count and searches nothing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final backend = fileBackedBackend();
    final transport = _RecordingTransport(backend);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWithValue(
            TikumApi(backend: backend, live: transport),
          ),
        ],
        child: MaterialApp(
          theme: tikumTheme(),
          home: const Scaffold(
            body: FilterSheet(initial: SessionQuery(), showCategory: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('More filters'));
    await tester.tap(find.text('More filters'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Slots available'));
    await tester.tap(find.text('Slots available'));
    await tester.pumpAndSettle();

    expect(find.text('Show sessions'), findsOneWidget);
    expect(transport.paths, isNot(contains('GET /sessions')));
  });
}
