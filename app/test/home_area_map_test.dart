import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/home/home_screen.dart';
import 'package:tikum/features/users/settings_screen.dart';

import 'test_app.dart';

/// The centre of sample district 31.74.03, away from the sample home area
/// (Pondok Aren). Its areas' kecamatan is in districts.json (Tebet's isn't).
const GeoPoint _here = (lat: -6.243, lng: 106.828);

void main() {
  testWidgets('Home area: the kecamatan under the pin becomes the home area', (
    tester,
  ) async {
    final nearest = (await tester.runAsync(
      () => fileBackedApi().get('/areas/nearby', query: geoPointQuery(_here)),
    ))!;
    final area = Area.fromJson(asItems(nearest).first);
    final label = '${area.district}, ${area.city}';
    await pumpTikumApp(tester, location: _here);
    unawaited(
      GoRouter.of(tester.element(find.byType(HomeScreen))).push('/settings'),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Home area'));
    await tester.pumpAndSettle();
    expect(find.text(label), findsOneWidget);

    await tester.tap(find.text('Set as home area'));
    await tester.pumpAndSettle();

    final settings = find.byType(SettingsScreen);
    expect(settings, findsOneWidget);
    final me = ProviderScope.containerOf(tester.element(settings))
        .read(meProvider)
        .value!;
    expect(me.homeDistrict?.code, area.districtCode);
    expect(find.text(area.district), findsOneWidget);
  });
}
