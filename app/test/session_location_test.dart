import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/features/sessions/location_screens.dart';
import 'package:tikum/features/sessions/session_detail_screen.dart';

import 'test_app.dart';

Future<FakeLauncher> _pumpDetail(WidgetTester tester, String id) async {
  final launcher = installFakeLauncher();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiProvider.overrideWithValue(fileBackedApi())],
      child: MaterialApp(
        theme: tikumTheme(),
        home: SessionDetailScreen(sessionId: id),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return launcher;
}

void main() {
  testWidgets('s4: the venue shows the address and note and opens Maps', (
    tester,
  ) async {
    final launcher = await _pumpDetail(tester, 's4');

    final row = find.textContaining('Meet at the main fountain.');
    expect(row, findsOneWidget);
    expect(
      find.textContaining('Jl. Scientia Boulevard, Gading Serpong'),
      findsOneWidget,
    );

    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(launcher.launched, [
      'https://www.google.com/maps/search/?api=1&query=Scientia+Garden%2C+'
          'Jl.+Scientia+Boulevard%2C+Gading+Serpong%2C+Kelapa+Dua',
    ]);
  });

  testWidgets('s19 (host view): the venue shows the address and opens Maps', (
    tester,
  ) async {
    final launcher = await _pumpDetail(tester, 's19');

    final address = find.textContaining('Jl. Kebayoran Lama Raya No. 88');
    expect(address, findsOneWidget);
    await tester.ensureVisible(address);
    await tester.tap(address);
    await tester.pumpAndSettle();
    expect(launcher.launched.single, contains('query=Seduh+Lab'));
  });

  test("the venue names the kecamatan and city once, in Google's "
      'address too', () async {
    final json = asJson(await fileBackedApi().get('/sessions/s4'));
    for (final (address, street) in const [
      (
        'Jl. Scientia Boulevard No.1, Curug Sangereng, Kec. Klp. Dua, '
            'Kabupaten Tangerang, Banten 15810, Indonesia',
        'Jl. Scientia Boulevard No.1, Curug Sangereng\n',
      ),
      ('Jl. Scientia Boulevard, Kelapa Dua', 'Jl. Scientia Boulevard\n'),
      ('Kec. Klp. Dua, Kabupaten Tangerang, Banten 15810', ''),
    ]) {
      final session = Session.fromJson({...json, 'address': address});
      final row = sessionLocationRow(
        session,
        areaLine: session.area.nameWithCity,
      );
      expect(row.detail, startsWith('${street}Kelapa Dua, Tangerang Regency'));
    }
  });

  test('mapsUri: a searched place and a dropped pin', () async {
    final api = fileBackedApi();
    final json = asJson(await api.get('/sessions/s4'));
    const pin = {'lat': -6.2567, 'lng': 106.6185};

    final place = Session.fromJson({
      ...json,
      'place_id': 'ChIJ123',
      'location': pin,
    });
    expect(
      mapsUri(place).toString(),
      'https://www.google.com/maps/search/?api=1&query=-6.2567%2C106.6185'
      '&query_place_id=ChIJ123',
    );

    final dropped = Session.fromJson({...json, 'location': pin});
    expect(
      mapsUri(dropped).toString(),
      'https://www.google.com/maps/search/?api=1&query=-6.2567%2C106.6185',
    );
  });
}
