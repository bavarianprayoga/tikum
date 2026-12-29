import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart' show TikumTextField;
import 'package:tikum/core/widgets/rows.dart' show TikumDistanceSlider;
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
  test('feeLabel for every fee filter the sheet can set', () {
    for (final (min, max, label) in const [
      (null, null, null),
      (null, 0, 'Free'),
      (200000, null, 'Rp200k+'),
      (25000, 100000, 'Rp25k–100k'),
      (50000, 50000, 'Rp50k'),
    ]) {
      expect(feeLabel(SessionQuery(feeMin: min, feeMax: max)), label);
    }
  });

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
    await tester.ensureVisible(find.text('Spots available'));
    await tester.tap(find.text('Spots available'));
    await tester.pumpAndSettle();

    expect(find.text('Show sessions'), findsOneWidget);
    expect(transport.paths, isNot(contains('GET /sessions')));
  });

  // Dragging the thumb inwards from "Over 20 km" was Android's back gesture:
  // the sheet closed and the filters were lost.
  testWidgets('the distance slider keeps clear of the back gesture', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 917);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(fileBackedApi())],
        child: MaterialApp(
          theme: tikumTheme(),
          home: const Scaffold(body: FilterSheet(initial: SessionQuery())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (gesture, edge) in [(12.0, 16.0), (32.0, 32.0)]) {
      tester.view.systemGestureInsets = FakeViewPadding(
        left: gesture,
        right: gesture,
      );
      await tester.pumpAndSettle();
      final slider = tester.getRect(find.byType(TikumDistanceSlider));
      expect((slider.left, slider.right), (edge, 412 - edge));
    }
  });

  // The API answers 400 to it, which the results showed as "Try again in a
  // moment".
  testWidgets('a time range that ends before it starts is stopped here', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SessionQuery? applied;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(fileBackedApi())],
        child: MaterialApp(
          theme: tikumTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => applied = await showFilterSheet(
                  context,
                  initial: const SessionQuery(timeFrom: '18:00'),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More filters'));
    await tester.pumpAndSettle();

    Future<void> setEnd(String hour) async {
      final end = find.widgetWithText(TikumTextField, 'End');
      await tester.ensureVisible(end);
      await tester.tap(end);
      await tester.pumpAndSettle();
      await enterPickerTime(tester, hour, '00');
    }

    await setEnd('17');
    expect(find.text(endBeforeStartMessage), findsOneWidget);
    // Folded away, the message shows again when the sheet refuses.
    await tester.ensureVisible(find.text('More filters'));
    await tester.tap(find.text('More filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show sessions'));
    await tester.pumpAndSettle();
    expect(applied, isNull);
    expect(find.text(endBeforeStartMessage).hitTestable(), findsOneWidget);

    await setEnd('20');
    expect(find.text(endBeforeStartMessage), findsNothing);
    await tester.tap(find.text('Show sessions'));
    await tester.pumpAndSettle();
    expect((applied?.timeFrom, applied?.timeTo), ('18:00', '20:00'));

    // The only end can be opened again, and the other one set.
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More filters'));
    await tester.pumpAndSettle();
    final clear = find.bySemanticsLabel('Clear start');
    await tester.ensureVisible(clear);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await setEnd('20');
    expect(find.text('Until 20:00'), findsOneWidget);
    await tester.tap(find.text('Show sessions'));
    await tester.pumpAndSettle();
    expect((applied?.timeFrom, applied?.timeTo), (null, '20:00'));
  });

  // `time_to` 23:59 would leave out the sessions that run past midnight.
  testWidgets('OK on the time a picker opens with keeps Any', (tester) async {
    tester.view.physicalSize = const Size(1236, 2751);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SessionQuery? applied;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(fileBackedApi())],
        child: MaterialApp(
          theme: tikumTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => applied = await showFilterSheet(
                  context,
                  initial: const SessionQuery(),
                  only: FilterSection.time,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    for (final field in ['Start', 'End']) {
      await tester.tap(find.widgetWithText(TikumTextField, field));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Any'), findsNWidgets(2));
    }
    await tester.tap(find.text('Show sessions'));
    await tester.pumpAndSettle();
    expect((applied?.timeFrom, applied?.timeTo), (null, null));
  });
}
