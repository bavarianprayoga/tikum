import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/clock.dart';
import 'package:tikum/core/models/models.dart' show GeoPoint;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/menu.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/features/discover/filter_bar.dart';

import 'test_app.dart';

/// Pumps a [FilterBar] on [initial], with the device at [location] (null:
/// location off), and returns a getter for the query it reported last.
Future<SessionQuery Function()> _pumpBar(
  WidgetTester tester,
  SessionQuery initial, {
  GeoPoint? location,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  var query = initial;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        fixedLocation(location),
      ],
      child: MaterialApp(
        theme: tikumTheme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => FilterBar(
              query: query,
              onChanged: (next) => setState(() => query = next),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return () => query;
}

Future<void> _tapChip(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Finder _inSheet(Finder finder) =>
    find.descendant(of: find.byType(BottomSheet), matching: finder);

Finder _inMenu(Finder finder) =>
    find.descendant(of: find.byType(TikumMenuPanel), matching: finder);

void main() {
  tearDown(() => debugTikumNowOverride = null);

  // app-structure.md § Discover: a chip edits only its own filter.
  testWidgets('each chip opens only its own filter', (tester) async {
    await _pumpBar(tester, const SessionQuery(maxDistanceKm: 8));
    // Date and Time are short menus under their chip; the results stay in
    // view.
    for (final (chip, option) in [
      ('Any date', 'Tomorrow'),
      ('Any time', 'Custom range'),
    ]) {
      final at = tester.getRect(find.widgetWithText(TikumChip, chip));
      await _tapChip(tester, chip);
      expect(_inMenu(find.text(option)), findsOneWidget, reason: chip);
      expect(find.byType(BottomSheet), findsNothing, reason: chip);
      final menu = tester.getRect(find.byType(TikumMenuPanel));
      expect(menu.top, closeTo(at.bottom + 4, 1), reason: chip);
      await tester.tapAt(const Offset(10, 800));
      await tester.pumpAndSettle();
      expect(find.byType(TikumMenuPanel), findsNothing, reason: chip);
    }
    for (final (chip, title) in [
      ('Within 8 km', 'Distance'),
      ('Area', 'Area'),
      ('Fee', 'Fee'),
    ]) {
      await _tapChip(tester, chip);
      expect(_inSheet(find.text(title)), findsOneWidget, reason: chip);
      expect(_inSheet(find.text('Filters')), findsNothing, reason: chip);
      await tester.tapAt(const Offset(10, 10)); // the scrim closes it
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing, reason: chip);
    }
  });

  testWidgets('a time preset applies at once and names the chip', (
    tester,
  ) async {
    final query = await _pumpBar(tester, const SessionQuery());
    await _tapChip(tester, 'Any time');
    await tester.tap(_inMenu(find.textContaining('Evening')));
    await tester.pumpAndSettle();

    expect(find.byType(TikumMenuPanel), findsNothing);
    expect(query().timeFrom, '17:00');
    expect(query().timeTo, isNull);
    expect(find.text('Evening'), findsOneWidget);
  });

  testWidgets('Tomorrow is the next Jakarta day', (tester) async {
    debugTikumNowOverride = DateTime.utc(2026, 12, 10, 3); // 10:00 WIB
    final query = await _pumpBar(tester, const SessionQuery());
    await _tapChip(tester, 'Any date');
    await tester.tap(_inMenu(find.text('Tomorrow')));
    await tester.pumpAndSettle();

    expect(find.byType(TikumMenuPanel), findsNothing);
    expect(query().date, DateTime.utc(2026, 12, 11, 5));
    expect(find.text('Tomorrow'), findsOneWidget);
  });

  testWidgets('Free and Rp200k+ are one tap in the fee sheet', (tester) async {
    final query = await _pumpBar(tester, const SessionQuery());
    await _tapChip(tester, 'Fee');
    await tester.tap(_inSheet(find.widgetWithText(TikumChip, 'Free')));
    await tester.pumpAndSettle();
    expect(query().feeMax, isNull); // applies on Show sessions only
    await tester.tap(_inSheet(find.text('Show sessions')));
    await tester.pumpAndSettle();
    expect(query().feeMin, isNull);
    expect(query().feeMax, 0);

    await _tapChip(tester, 'Free');
    await tester.tap(_inSheet(find.widgetWithText(TikumChip, 'Rp200k+')));
    await tester.tap(_inSheet(find.text('Show sessions')));
    await tester.pumpAndSettle();
    expect(query().feeMin, 200000);
    expect(query().feeMax, isNull);
    expect(find.text('Rp200k+'), findsOneWidget);
  });

  testWidgets('the fee slider sets a paid range from Rp1k to Rp200k', (
    tester,
  ) async {
    final query = await _pumpBar(tester, const SessionQuery());
    await _tapChip(tester, 'Fee');
    final rect = tester.getRect(_inSheet(find.byType(RangeSlider)));
    // The upper thumb starts at Rp200k, the right end: drag it halfway.
    await tester.dragFrom(
      Offset(rect.right - 24, rect.center.dy),
      Offset(-rect.width / 2, 0),
    );
    await tester.tap(_inSheet(find.text('Show sessions')));
    await tester.pumpAndSettle();

    expect(query().feeMin, 1000);
    expect(query().feeMax, allOf(greaterThan(1000), lessThan(200000)));
  });

  testWidgets('the kecamatan near you come first and apply at once', (
    tester,
  ) async {
    // Cilandak's centre in the sample data.
    final query = await _pumpBar(
      tester,
      const SessionQuery(),
      location: (lat: -6.29, lng: 106.793),
    );
    await _tapChip(tester, 'Area');
    final chip = _inSheet(find.widgetWithText(TikumChip, 'Cilandak'));
    expect(chip, findsOneWidget);

    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(query().districtCode, '31.74.06');
  });

  testWidgets('with location off, Near you is the home area', (tester) async {
    await _pumpBar(tester, const SessionQuery());
    await _tapChip(tester, 'Area');
    expect(
      _inSheet(find.widgetWithText(TikumChip, 'Pondok Aren')),
      findsOneWidget,
    );
  });

  testWidgets('Any area clears the area', (tester) async {
    final query = await _pumpBar(
      tester,
      const SessionQuery(districtCode: '31.74.06'),
    );
    await _tapChip(tester, 'Cilandak');
    await tester.tap(_inSheet(find.text('Any area')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(query().districtCode, isNull);
    expect(find.text('Area'), findsOneWidget);
  });

  testWidgets('searching narrows the area list', (tester) async {
    await _pumpBar(tester, const SessionQuery());
    await _tapChip(tester, 'Area');
    await tester.enterText(_inSheet(find.byType(TextField)), 'serp');
    await tester.pumpAndSettle();

    expect(_inSheet(find.text('Serpong')), findsOneWidget);
    expect(_inSheet(find.text('Serpong Utara')), findsOneWidget);
    expect(_inSheet(find.text('Cilandak')), findsNothing);
    expect(_inSheet(find.text('Pondok Aren')), findsNothing);
  });

  testWidgets('an area applies at once', (tester) async {
    final query = await _pumpBar(tester, const SessionQuery());
    await _tapChip(tester, 'Area');
    expect(_inSheet(find.text('Any area')), findsOneWidget);
    await tester.tap(_inSheet(find.byType(TikumRadioRow)).at(1));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsNothing);
    expect(query().districtCode, isNotNull);
  });

  testWidgets('Open spots turns on and off without a sheet', (tester) async {
    final query = await _pumpBar(tester, const SessionQuery());
    await _tapChip(tester, 'Open spots');
    expect(find.byType(BottomSheet), findsNothing);
    expect(query().hasSlots, isTrue);

    await _tapChip(tester, 'Open spots');
    expect(query().hasSlots, isFalse);
  });

  testWidgets('the filters chip counts the filters and opens them all', (
    tester,
  ) async {
    // The default 8 km is not counted.
    await _pumpBar(
      tester,
      const SessionQuery(maxDistanceKm: 8, hasSlots: true, feeMax: 0),
    );
    expect(
      find.descendant(
        of: find.widgetWithText(TikumChip, 'Filters'),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    await _tapChip(tester, 'Filters');

    expect(_inSheet(find.text('Filters')), findsOneWidget);
    expect(_inSheet(find.text('Reset')), findsOneWidget);
  });

  testWidgets('Reset in a one-filter sheet clears only that filter', (
    tester,
  ) async {
    final query = await _pumpBar(
      tester,
      const SessionQuery(timeFrom: '09:00', timeTo: '14:00', hasSlots: true),
    );
    await _tapChip(tester, '09:00–14:00');
    await tester.tap(_inMenu(find.text('09:00–14:00')));
    await tester.pumpAndSettle();
    expect(_inSheet(find.text('Time')), findsOneWidget);
    expect(_inSheet(find.text('Spots available')), findsNothing);

    await tester.tap(_inSheet(find.text('Reset')));
    await tester.tap(_inSheet(find.text('Show sessions')));
    await tester.pumpAndSettle();
    expect(query().timeFrom, isNull);
    expect(query().timeTo, isNull);
    expect(query().hasSlots, isTrue);
  });

  testWidgets('a chip names its filter to a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpBar(tester, const SessionQuery(feeMax: 0));
    expect(find.bySemanticsLabel(RegExp(r'Fee filter\s+Free')), findsOne);
    semantics.dispose();
  });

  testWidgets('the distance applies on Show sessions only', (tester) async {
    final query = await _pumpBar(tester, const SessionQuery(maxDistanceKm: 8));
    await _tapChip(tester, 'Within 8 km');
    await tester.drag(
      _inSheet(find.byType(TikumDistanceSlider)),
      const Offset(-150, 0),
    );
    await tester.pumpAndSettle();
    expect(query().maxDistanceKm, 8);

    await tester.tap(_inSheet(find.text('Show sessions')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(query().maxDistanceKm, lessThan(8));
  });
}
