import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart'
    show ApiTransport, TikumApiException;
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/sessions/edit_session_screen.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Records the requests on live routes and answers them from the sample
/// backend, apart from a PATCH with [patchError] set.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend, {this.patchError});

  final SampleBackend _backend;
  final TikumApiException? patchError;
  final calls = <(String, String, Object?)>[];

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) {
    calls.add((method, path, body));
    if (patchError case final error? when method == 'PATCH') throw error;
    return _backend.handle(method, path, query: query, body: body);
  }
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumTextField, label),
  matching: find.byType(TextField),
);

Future<_RecordingTransport> _pumpEdit(
  WidgetTester tester,
  String sessionId, {
  TikumApiException? patchError,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend, patchError: patchError);
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(
          TikumApi(backend: backend, live: transport),
        ),
      ],
      child: MaterialApp(
        navigatorKey: navigator,
        theme: tikumTheme(),
        home: const Scaffold(),
      ),
    ),
  );
  // Pushed over a page, as from the session page: a save closes it.
  unawaited(
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => EditSessionScreen(sessionId: sessionId),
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

    await tester.enterText(_field('Description (optional)'), '   ');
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

  // sessions.md § Published sessions. The app had its own list of these
  // edits: an edit missing from it could never be saved.
  testWidgets('the API says which edits need a new session', (tester) async {
    final transport = await _pumpEdit(
      tester,
      's19',
      patchError: const TikumApiException(
        409,
        'These changes need a new session',
        code: 'IMPORTANT_CHANGE',
        importantFields: ['max_participants'],
      ),
    );

    // More people (6 → 8) is saved in place today.
    await tester.enterText(_field('Max people'), '8');
    await tester.enterText(_field('Description (optional)'), 'Bring a mug');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('The maximum changed'), findsOneWidget);
    // Nothing was saved, so nothing loads again.
    expect(transport.calls.map((c) => (c.$1, c.$2)), [
      ('PATCH', '/sessions/s19'),
    ]);

    await tester.tap(find.text('Create new session'));
    await tester.pumpAndSettle();
    final (_, _, body) = transport.calls.singleWhere(
      (c) => c.$1 == 'POST' && c.$2 == '/sessions/s19/reschedule',
    );
    expect(body, containsPair('max_participants', 8));
    expect(body, containsPair('description', 'Bring a mug'));
  });

  // s19: 3 joined, at most 6. Only the API knows who joined meanwhile.
  testWidgets('more reserved spots than are free says what to do', (
    tester,
  ) async {
    await _pumpEdit(tester, 's19');
    await tester.enterText(_field('Reserved spots'), '4');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(
      find.text('Reserve fewer spots or raise the maximum'),
      findsOneWidget,
    );
  });

  testWidgets('a note changed in the location flow is saved and pre-filled', (
    tester,
  ) async {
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
            () => AuthNotifier(const Ready(sampleUserId)),
          ),
          fixedLocation(),
        ],
        child: const TikumApp(),
      ),
    );
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .push('/session/s19/edit');
    await tester.pumpAndSettle();

    Future<void> openDetails() async {
      await tester.ensureVisible(find.text('Seduh Lab'));
      await tester.tap(find.text('Seduh Lab')); // the Location field
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use this location')); // the map's pin card
      await tester.pumpAndSettle();
    }

    await openDetails();
    await tester.enterText(_field('Note (optional)'), 'Second floor');
    await tester.tap(find.text('Use this location'));
    await tester.pumpAndSettle();

    // Opening the flow again starts from the note just picked.
    await openDetails();
    expect(find.text('Second floor'), findsOneWidget);
    await tester.tap(find.text('Use this location'));
    await tester.pumpAndSettle();

    transport.calls.clear();
    await tester.ensureVisible(find.text('Save changes'));
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final patch = transport.calls.singleWhere(
      (c) => c.$1 == 'PATCH' && c.$2 == '/sessions/s19',
    );
    expect((patch.$3! as Map)['location_note'], 'Second floor');
  });
}
