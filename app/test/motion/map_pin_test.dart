import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/core/models/models.dart' show GeoPoint, PinLookup;
import 'package:tikum/core/motion.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/host_widgets.dart';
import 'package:tikum/features/sessions/location_screens.dart';

import '../test_app.dart';

const GeoPoint _b = (lat: -6.25, lng: 106.80);
const GeoPoint _c = (lat: -6.24, lng: 106.79);

/// The location map with a stand-in map whose camera the test drives, and
/// spot lookups the test answers.
class _Harness {
  final lookups = <GeoPoint, Completer<PinLookup>>{};
  late LocationMapCallbacks map;

  /// Answers the lookup of [point] (the start spot when null).
  void answer(String address, [GeoPoint? point]) {
    final completer = point == null ? lookups.values.first : lookups[point]!;
    completer.complete(PinLookup(address: address));
  }

  /// The camera moves to [point] and stops there.
  void moveTo(GeoPoint point) {
    map.onMoveStarted();
    map.onMove(point);
    map.onIdle();
  }
}

Future<_Harness> _pump(WidgetTester tester, {bool reduced = false}) async {
  tester.view.physicalSize = const Size(412, 917);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = _Harness();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        pinLookupProvider.overrideWith(
          (ref, point) => (h.lookups[point] ??= Completer<PinLookup>()).future,
        ),
      ],
      child: MaterialApp(
        theme: tikumTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: LocationMapScreen(
          mapBuilder: (map) {
            h.map = map;
            return const ColoredBox(color: Color(0xFF000000));
          },
        ),
      ),
    ),
  );
  await tester.pump();
  return h;
}

/// Shows the sheet with [address] for the start spot, then lets the
/// map's first stop (the start position) pass.
Future<_Harness> _pumpWithSheet(
  WidgetTester tester, {
  bool reduced = false,
}) async {
  final h = await _pump(tester, reduced: reduced);
  h.answer('First address');
  await tester.pumpAndSettle();
  h.map.onIdle();
  await tester.pumpAndSettle();
  return h;
}

Finder _inPin(Type type) =>
    find.descendant(of: find.byType(TikumMapPin), matching: find.byType(type));

/// How far the pin is above its resting place, in px.
double _lift(WidgetTester tester) =>
    -tester
        .widget<FractionalTranslation>(_inPin(FractionalTranslation))
        .translation
        .dy *
    TikumMapPin.height;

double _shadowScale(WidgetTester tester) =>
    tester.widget<AnimatedScale>(_inPin(AnimatedScale)).scale;

/// The dimming layer over the venue text.
AnimatedOpacity _venueText(WidgetTester tester) => tester.widget(
  find
      .ancestor(
        of: find.text('Dropped pin'),
        matching: find.byType(AnimatedOpacity),
      )
      .first,
);

VoidCallback? _use(WidgetTester tester) => tester
    .widget<TikumButton>(
      find.descendant(
        of: find.byType(TikumVenueSheetBody),
        matching: find.byType(TikumButton),
      ),
    )
    .onPressed;

Finder get _sheetSlide => find
    .ancestor(
      of: find.byType(TikumVenueSheetBody),
      matching: find.byType(SlideTransition),
    )
    .first;

double _sheetOffset(WidgetTester tester) =>
    tester.widget<SlideTransition>(_sheetSlide).position.value.dy;

/// Samples [read] over [frames] frames of 16 ms.
Future<List<double>> _sample(
  WidgetTester tester,
  double Function() read, {
  int frames = 30,
}) async {
  final samples = <double>[];
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    samples.add(read());
  }
  return samples;
}

void main() {
  group('Location map motion', () {
    testWidgets('pin lifts while moving and settles on idle', (tester) async {
      final h = await _pumpWithSheet(tester);
      expect(_lift(tester), 0);
      expect(_shadowScale(tester), 1);

      h.map.onMoveStarted();
      h.map.onMove(_b);
      await tester.pump();
      final slide = tester.widget<AnimatedSlide>(_inPin(AnimatedSlide));
      expect(slide.duration, TikumMotion.short);
      expect(_shadowScale(tester), TikumMapPin.liftedShadowScale);
      final rising = await _sample(tester, () => _lift(tester));
      expect(rising.any((y) => y > 0.5 && y < 7.5), isTrue);
      await tester.pumpAndSettle();
      expect(_lift(tester), moreOrLessEquals(TikumMapPin.liftHeight));

      h.map.onIdle();
      await tester.pump();
      expect(
        tester.widget<AnimatedSlide>(_inPin(AnimatedSlide)).duration,
        TikumMotion.medium,
      );
      expect(_shadowScale(tester), 1);
      final settling = await _sample(tester, () => _lift(tester));
      expect(settling.any((y) => y > 0.5 && y < 7.5), isTrue);
      await tester.pumpAndSettle();
      expect(_lift(tester), moreOrLessEquals(0));

      h.answer('Second address', _b);
      await tester.pumpAndSettle();
    });

    testWidgets('address dims and button disables during lookup', (
      tester,
    ) async {
      final h = await _pumpWithSheet(tester);
      expect(_venueText(tester).opacity, 1);
      expect(_use(tester), isNotNull);

      h.moveTo(_b);
      await tester.pump();
      expect(_venueText(tester).opacity, 0.4);
      expect(_use(tester), isNull);
      await tester.pumpAndSettle();
      expect(find.text('First address'), findsOneWidget);

      h.answer('Second address', _b);
      await tester.pumpAndSettle();
      expect(_venueText(tester).opacity, 1);
      expect(_use(tester), isNotNull);
      expect(find.text('Second address'), findsOneWidget);
      expect(find.text('First address'), findsNothing);
    });

    testWidgets('the new address crossfades in', (tester) async {
      final h = await _pumpWithSheet(tester);
      h.moveTo(_b);
      await tester.pump();
      h.answer('Second address', _b);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      // Part-way: the old address leaves while the new one comes in.
      expect(find.text('First address'), findsOneWidget);
      expect(find.text('Second address'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('First address'), findsNothing);
    });

    testWidgets('only the newest lookup result shows', (tester) async {
      final h = await _pumpWithSheet(tester);
      h.moveTo(_b);
      await tester.pump();
      h.moveTo(_c);
      await tester.pump();

      h.answer('Third address', _c);
      await tester.pumpAndSettle();
      h.answer('Second address', _b);
      await tester.pumpAndSettle();

      expect(find.text('Third address'), findsOneWidget);
      expect(find.text('Second address'), findsNothing);
      expect(_venueText(tester).opacity, 1);
      expect(_use(tester), isNotNull);
      expect(_lift(tester), moreOrLessEquals(0));
    });

    testWidgets('sheet slides in once', (tester) async {
      final h = await _pump(tester);
      expect(find.byType(TikumVenueSheetBody), findsNothing);

      h.answer('First address');
      await tester.pump();
      await tester.pump();
      expect(find.byType(TikumVenueSheetBody), findsOneWidget);
      final rising = await _sample(tester, () => _sheetOffset(tester));
      expect(rising.any((dy) => dy > 0.01 && dy < 0.99), isTrue);
      await tester.pumpAndSettle();
      expect(_sheetOffset(tester), 0);

      h.map.onIdle(); // the start position
      h.moveTo(_b);
      await tester.pump();
      h.answer('Second address', _b);
      final later = await _sample(tester, () => _sheetOffset(tester));
      expect(later.every((dy) => dy == 0), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Second address'), findsOneWidget);
    });

    testWidgets('reduced motion', (tester) async {
      final h = await _pump(tester, reduced: true);
      h.answer('First address');
      await tester.pump();
      await tester.pump();
      // The sheet is in place on the frame it appears.
      expect(_sheetOffset(tester), 0);
      await tester.pumpAndSettle();
      h.map.onIdle();
      await tester.pump();

      h.map.onMoveStarted();
      await tester.pump();
      await tester.pump();
      expect(_lift(tester), moreOrLessEquals(TikumMapPin.liftHeight));

      h.map.onMove(_b);
      h.map.onIdle();
      await tester.pump();
      await tester.pump();
      expect(_lift(tester), moreOrLessEquals(0));
      // The dim is a fade: at most 100 ms.
      expect(_venueText(tester).opacity, 0.4);
      expect(
        _venueText(tester).duration,
        lessThanOrEqualTo(const Duration(milliseconds: 100)),
      );

      h.answer('Second address', _b);
      await tester.pumpAndSettle();
      expect(find.text('Second address'), findsOneWidget);
    });
  });
}
