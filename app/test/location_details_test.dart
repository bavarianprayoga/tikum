import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart' show GeoPoint, PinLookup;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/features/sessions/location_screens.dart';

import 'test_app.dart';

const GeoPoint _start = (lat: -6.25, lng: 106.80);
const GeoPoint _moved = (lat: -6.24, lng: 106.79);

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(TikumTextField, label),
  matching: find.byType(TextField),
);

String _text(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

/// The location flow over a form, with spots whose address is [address] of
/// the point. Returns the map's callbacks and the flow's result.
Future<(LocationMapCallbacks Function(), Future<PickedLocation?>)> _pump(
  WidgetTester tester,
  String? Function(GeoPoint) address,
) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late LocationMapCallbacks map;
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold()),
      GoRoute(
        path: '/create/location',
        builder: (_, _) => LocationMapScreen(
          mapBuilder: (m) {
            map = m;
            return const ColoredBox(color: Color(0xFF000000));
          },
        ),
      ),
      GoRoute(
        path: '/create/location/details',
        builder: (_, state) =>
            LocationDetailsScreen(initial: state.extra! as PickedLocation),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        fixedLocation(_start),
        pinLookupProvider.overrideWith(
          (ref, point) async => PinLookup(address: address(point)),
        ),
      ],
      child: MaterialApp.router(theme: tikumTheme(), routerConfig: router),
    ),
  );
  final result = router.push<PickedLocation>('/create/location');
  await tester.pumpAndSettle();
  map.onIdle(); // the start position
  await tester.pumpAndSettle();
  return (() => map, result);
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  // The API requires an address and refused the session only when it was
  // published.
  testWidgets('a place without an address is refused on the details page', (
    tester,
  ) async {
    final (_, result) = await _pump(tester, (_) => null);
    await _tap(tester, 'Use this location');
    await tester.enterText(_field('Venue name'), 'Lapangan Banteng');
    await _tap(tester, 'Use this location');
    expect(find.text('Add the address'), findsOneWidget);

    await tester.enterText(_field('Address'), 'Jl. Banteng 1');
    await tester.pumpAndSettle();
    expect(find.text('Add the address'), findsNothing);
    await _tap(tester, 'Use this location');
    expect((await result)?.address, 'Jl. Banteng 1');
  });

  testWidgets('what was typed is still there after moving the pin', (
    tester,
  ) async {
    final (map, result) = await _pump(
      tester,
      (p) => p == _moved ? 'New street' : 'Old street',
    );
    await _tap(tester, 'Use this location');
    await tester.enterText(_field('Venue name'), 'Lapangan Banteng');
    await tester.enterText(_field('Note (optional)'), 'Gate 2');
    await tester.pumpAndSettle();
    await _tap(tester, 'Move pin');
    expect(find.byType(LocationMapScreen), findsOneWidget);
    // The typed name is the place's name now.
    expect(find.text('Lapangan Banteng'), findsOneWidget);

    map()
      ..onMoveStarted()
      ..onMove(_moved)
      ..onIdle();
    await tester.pumpAndSettle();
    await _tap(tester, 'Use this location');
    expect(_text(tester, 'Venue name'), 'Lapangan Banteng');
    expect(_text(tester, 'Note (optional)'), 'Gate 2');
    // The address is the new spot's.
    expect(_text(tester, 'Address'), 'New street');

    await _tap(tester, 'Use this location');
    expect((await result)?.location, _moved);
  });
}
