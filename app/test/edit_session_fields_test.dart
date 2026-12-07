import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/sessions/edit_session_screen.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend);

  final SampleBackend _backend;
  final calls = <(String, String, Object?)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    calls.add((method, path, body));
    return _backend.handle(method, path, query: query, body: body);
  }
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumTextField, label),
  matching: find.byType(TextField),
);

Future<_RecordingTransport> _pumpEdit(
  WidgetTester tester,
  String sessionId,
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
        home: EditSessionScreen(sessionId: sessionId),
      ),
    ),
  );
  await tester.pumpAndSettle();
  transport.calls.clear();
  return transport;
}

void main() {
  // s19 Coffee Cupping, hosted by the signed-in user, with a description.
  testWidgets('clearing the description sends null, not an empty string', (
    tester,
  ) async {
    final transport = await _pumpEdit(tester, 's19');

    await tester.enterText(_field('Description'), '   ');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final patch = transport.calls.singleWhere(
      (c) => c.$1 == 'PATCH' && c.$2 == '/sessions/s19',
    );
    final body = patch.$3! as Map;
    expect(body.containsKey('description'), isTrue);
    expect(body['description'], isNull);
  });
}
