import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/location.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/host_widgets.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/features/sessions/location_screens.dart';
import 'package:tikum/main.dart';

import 'test_app.dart';

/// Tebet's centre in the sample areas, away from the picker's default pin.
const GeoPoint _here = (lat: -6.234, lng: 106.853);

/// A searched venue the picker can open on.
const _venue = PickedLocation(
  placeName: 'GOR Bintaro',
  address: 'Jl. Bintaro Utama 3A',
  area: Area.none,
  location: (lat: -6.2722, lng: 106.7183),
);

/// The current location whose first read finds nothing and whose second
/// finds [_here], counting the reads in [reads].
Override _foundOnSecondRead(void Function() onRead) {
  final answers = <GeoPoint?>[null, _here];
  var reads = 0;
  return currentLocationProvider.overrideWith(
    () => CurrentLocation(({ask = true}) async {
      onRead();
      return answers[reads++];
    }),
  );
}

/// Records the GET requests on live routes and answers them from the sample
/// backend.
class _RecordingTransport implements ApiTransport {
  _RecordingTransport(this._backend);

  final SampleBackend _backend;
  final gets = <(String, Map<String, String>)>[];

  /// The query of each GET [path], in order.
  List<Map<String, String>> queriesOf(String path) => [
    for (final (p, q) in gets)
      if (p == path) q,
  ];

  /// GET /home and GET /places/reverse-geocode wait for these to complete.
  Completer<void>? holdHome, holdPin;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (method == 'GET') gets.add((path, query ?? const {}));
    if (path == '/home') await holdHome?.future;
    if (path == '/places/reverse-geocode') await holdPin?.future;
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// Loads every call that measures distances, after the location is read.
Future<_RecordingTransport> _loadAll(GeoPoint? location) async {
  final backend = fileBackedBackend();
  final transport = _RecordingTransport(backend);
  final container = ProviderContainer(
    overrides: [
      apiProvider.overrideWithValue(
        TikumApi(backend: backend, live: transport),
      ),
      fixedLocation(location),
    ],
  );
  addTearDown(container.dispose);
  await container.read(currentLocationProvider.notifier).locate();
  await container.read(homeFeedProvider.future);
  await container.read(sessionSearchProvider(const SessionQuery()).future);
  await container.read(sessionProvider('s1').future);
  await container.read(
    placeSuggestionsProvider((q: 'futsal', sessionToken: 'token')).future,
  );
  return transport;
}

const _paths = ['/home', '/sessions', '/sessions/s1', '/places/autocomplete'];

/// The app on Home with [location] in place of the device's position.
Future<_RecordingTransport> _pumpApp(
  WidgetTester tester,
  Override location,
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
          () => AuthNotifier(const AuthState(signedIn: true)),
        ),
        location,
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
  return transport;
}

GoRouter _router(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(HomeScreen)));

/// The address GET /places/reverse-geocode gives for [point].
Future<String?> _addressAt(GeoPoint point) async => PinLookup.fromJson(
  asJson(
    await fileBackedApi().get(
      '/places/reverse-geocode',
      query: geoPointQuery(point),
    ),
  ),
).address;

TikumVenueSheetBody _venueSheet(WidgetTester tester) =>
    tester.widget(find.byType(TikumVenueSheetBody));

void main() {
  test('the position is read once per app run, so a denial is not asked '
      'again', () async {
    var reads = 0;
    final container = ProviderContainer(
      overrides: [
        currentLocationProvider.overrideWith(
          () => CurrentLocation(({ask = true}) async {
            reads++;
            return null;
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    final location = container.read(currentLocationProvider.notifier);

    expect(await location.locate(), isNull);
    expect(await location.locate(), isNull);
    expect(reads, 1);
    expect(container.read(currentLocationProvider), isNull);
  });

  test('Home reads without asking; asking reads once more, and once', () async {
    final asks = <bool>[];
    final container = ProviderContainer(
      overrides: [
        currentLocationProvider.overrideWith(
          () => CurrentLocation(({ask = true}) async {
            asks.add(ask);
            return null;
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    final location = container.read(currentLocationProvider.notifier);

    await location.locate(); // Home's first open
    expect(asks, [false]);
    await location.locate(ask: true); // Use current location
    expect(asks, [false, true]);

    // Onboarding's live location is the first read in the run: one ask.
    final fresh = ProviderContainer(
      overrides: [
        currentLocationProvider.overrideWith(
          () => CurrentLocation(({ask = true}) async {
            asks.add(ask);
            return null;
          }),
        ),
      ],
    );
    addTearDown(fresh.dispose);
    asks.clear();
    await fresh.read(currentLocationProvider.notifier).locate(ask: true);
    expect(asks, [true]);
  });

  test('a retry reads again only while nothing was found', () async {
    var reads = 0;
    final container = ProviderContainer(
      overrides: [_foundOnSecondRead(() => reads++)],
    );
    addTearDown(container.dispose);
    final location = container.read(currentLocationProvider.notifier);

    expect(await location.locate(), isNull);
    expect(await location.locate(), isNull); // Home: no second read
    expect(reads, 1);

    final taps = await Future.wait([
      location.locate(ask: true),
      location.locate(ask: true),
    ]);
    expect(taps, [_here, _here]);
    expect(reads, 2); // two taps share one read
    expect(container.read(currentLocationProvider), _here);

    expect(await location.locate(ask: true), _here);
    expect(reads, 2); // a known location isn't read again
  });

  test('a known location is sent as lat and lng', () async {
    final transport = await _loadAll(_here);

    for (final path in _paths) {
      final query = transport.queriesOf(path).single;
      expect(query, containsPair('lat', '-6.234000'), reason: path);
      expect(query, containsPair('lng', '106.853000'), reason: path);
    }
  });

  test('without a location neither lat nor lng is sent', () async {
    final transport = await _loadAll(null);

    for (final path in _paths) {
      final query = transport.queriesOf(path).single;
      expect(query.containsKey('lat'), isFalse, reason: path);
      expect(query.containsKey('lng'), isFalse, reason: path);
    }
  });

  testWidgets('Home shows before the location is read and reloads with it', (
    tester,
  ) async {
    final position = Completer<GeoPoint?>();
    final transport = await _pumpApp(
      tester,
      currentLocationProvider.overrideWith(
        () => CurrentLocation(({ask = true}) => position.future),
      ),
    );

    expect(find.text('Happening now'), findsOneWidget);
    expect(transport.queriesOf('/home'), [isNot(contains('lat'))]);

    // Audit B3: the first feed stays on screen while it reloads.
    final hold = transport.holdHome = Completer<void>();
    position.complete(_here);
    await tester.pump();
    await tester.pump();
    expect(transport.queriesOf('/home'), hasLength(2));
    expect(find.text('Happening now'), findsOneWidget);

    hold.complete();
    await tester.pumpAndSettle();

    expect(find.text('Happening now'), findsOneWidget);
    final homes = transport.queriesOf('/home');
    expect(homes, hasLength(2));
    expect(homes.last, containsPair('lat', '-6.234000'));
  });

  // With lat and lng the API measures popular_nearby from the device, not
  // from the home district.
  for (final (location, subtitle) in [
    (_here, null),
    (null, 'Sessions near Pondok Aren'),
  ]) {
    testWidgets('Popular near you says "$subtitle"', (tester) async {
      await pumpTikumApp(tester, location: location);
      await ProviderScope.containerOf(tester.element(find.byType(HomeScreen)))
          .read(meProvider.notifier)
          .setInterests(const []);
      await tester.pumpAndSettle();
      // Below Your tickets and the categories.
      await tester.scrollUntilVisible(
        find.text('Popular near you'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(HomeScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );

      expect(find.text('Popular near you'), findsOneWidget);
      if (subtitle == null) {
        expect(find.text('Sessions near you'), findsNothing);
        expect(find.text('Sessions near Pondok Aren'), findsNothing);
      } else {
        expect(find.text(subtitle), findsOneWidget);
      }
    });
  }

  testWidgets('without a location Home loads once', (tester) async {
    final transport = await _pumpApp(tester, fixedLocation());

    expect(transport.queriesOf('/home'), [isNot(contains('lat'))]);
  });

  testWidgets('the pin starts at the location read when Home opened', (
    tester,
  ) async {
    final address = await tester.runAsync(() => _addressAt(_here));
    await pumpTikumApp(tester, location: _here);

    unawaited(_router(tester).push('/create/location'));
    await tester.pumpAndSettle();

    expect(_venueSheet(tester).placeName, 'Dropped pin');
    expect(_venueSheet(tester).address, address);
  });

  testWidgets('Use current location moves the pin there', (tester) async {
    final address = await tester.runAsync(() => _addressAt(_here));
    await pumpTikumApp(tester, location: _here);

    unawaited(_router(tester).push('/create/location', extra: _venue));
    await tester.pumpAndSettle();
    expect(_venueSheet(tester).placeName, 'GOR Bintaro');

    await tester.tap(find.bySemanticsLabel('Use current location'));
    await tester.pumpAndSettle();

    expect(_venueSheet(tester).placeName, 'Dropped pin');
    expect(_venueSheet(tester).address, address);
  });

  // Audit B5: until the new spot's address is back, the sheet still shows
  // the old one, which Use would save.
  testWidgets('Use this location waits for the moved pin to be looked up', (
    tester,
  ) async {
    final transport = await _pumpApp(tester, fixedLocation(_here));
    unawaited(_router(tester).push('/create/location', extra: _venue));
    await tester.pumpAndSettle();
    TikumButton use() =>
        tester.widget(find.widgetWithText(TikumButton, 'Use this location'));
    expect(use().onPressed, isNotNull);

    final hold = transport.holdPin = Completer<void>();
    await tester.tap(find.bySemanticsLabel('Use current location'));
    await tester.pump();
    expect(_venueSheet(tester).placeName, 'GOR Bintaro');
    expect(use().onPressed, isNull);

    hold.complete();
    await tester.pumpAndSettle();
    expect(_venueSheet(tester).placeName, 'Dropped pin');
    expect(use().onPressed, isNotNull);
  });

  testWidgets('Use current location reads again after Home found nothing', (
    tester,
  ) async {
    final address = await tester.runAsync(() => _addressAt(_here));
    var reads = 0;
    await _pumpApp(tester, _foundOnSecondRead(() => reads++));
    expect(reads, 1);

    unawaited(_router(tester).push('/create/location', extra: _venue));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Use current location'));
    await tester.pumpAndSettle();

    expect(reads, 2);
    expect(_venueSheet(tester).placeName, 'Dropped pin');
    expect(_venueSheet(tester).address, address);
  });

  testWidgets('without a location the pin stays and a message says why', (
    tester,
  ) async {
    await pumpTikumApp(tester);
    unawaited(_router(tester).push('/create/location'));
    await tester.pumpAndSettle();
    final before = _venueSheet(tester).address;

    await tester.tap(find.bySemanticsLabel('Use current location'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        "Couldn't get your location. Search for a place or drop a pin.",
      ),
      findsOneWidget,
    );
    expect(_venueSheet(tester).address, before);
  });

  testWidgets('Use current location in the search drops a pin there', (
    tester,
  ) async {
    await pumpTikumApp(tester, location: _here);

    final picked = _router(tester)
        .push<PickedLocation>('/create/location/search');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use current location'));
    await tester.pumpAndSettle();

    expect((await picked)?.location, _here);
  });

  testWidgets('a second tap on Use current location in the search does '
      'nothing', (tester) async {
    final position = Completer<GeoPoint?>();
    await _pumpApp(
      tester,
      currentLocationProvider.overrideWith(
        () => CurrentLocation(({ask = true}) => position.future),
      ),
    );
    final router = _router(tester);
    unawaited(router.push('/create/location'));
    await tester.pumpAndSettle();
    final picked = router.push<PickedLocation>('/create/location/search');
    await tester.pumpAndSettle();

    // Both taps land while the location is still being read.
    await tester.tap(find.text('Use current location'));
    await tester.tap(find.text('Use current location'));
    position.complete(_here);
    await tester.pumpAndSettle();

    expect((await picked)?.location, _here);
    expect(find.byType(LocationMapScreen), findsOneWidget);
  });
}
