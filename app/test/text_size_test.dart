import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferencesWithCache;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tikum/core/format.dart' show textScaleFor, textSizeLabel;
import 'package:tikum/core/models/json.dart' show asJson;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/rows.dart' show TikumRadioRow;
import 'package:tikum/features/users/settings_screen.dart';

import 'test_app.dart';

ProviderContainer _container(SharedPreferencesWithCache? prefs) {
  final container = ProviderContainer(
    overrides: [displayPrefsProvider.overrideWithValue(prefs)],
  );
  addTearDown(container.dispose);
  return container;
}

const _labels = ['Small', 'Default', 'Large', 'Extra large'];

/// Opens Settings > Text size with [textSize] saved on the device.
Future<void> _openTextSizeSheet(
  WidgetTester tester, {
  String textSize = 'default',
}) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final prefs = (await tester.runAsync(() async {
    final p = await devicePrefs();
    await p.setString('text_size', textSize);
    return p;
  }))!;
  await pumpTikumApp(tester, prefs: prefs);
  GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/settings');
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Text size'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Text size'));
  await tester.pumpAndSettle();
}

/// Android's own font size setting (1.3 is Largest). Set with the sheet
/// open, so only Settings and the sheet are laid out with it.
void _setPhoneFontSize(WidgetTester tester, double scale) {
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Finder _row(String label) => find.widgetWithText(TikumRadioRow, label);

Finder _sample(String label) =>
    find.descendant(of: _row(label), matching: find.text('Aa'));

double _drawnSize(RenderParagraph text) =>
    text.textScaler.scale(text.text.style!.fontSize!);

/// The size each option's "Aa" is drawn at, in [_labels] order.
List<double> _sampleSizes(WidgetTester tester) => [
  for (final label in _labels)
    _drawnSize(tester.renderObject<RenderParagraph>(_sample(label))),
];

Matcher _sizes(List<double> sizes) =>
    pairwiseCompare<double, double>(sizes, (a, b) => (a - b).abs() < 0.001, '');

void main() {
  test('textScaleFor and textSizeLabel cover every size', () {
    expect(textScaleFor('small'), 0.9);
    expect(textScaleFor('default'), 1.0);
    expect(textScaleFor('large'), 1.15);
    expect(textScaleFor('extra_large'), 1.3);
    expect(textSizeLabel('small'), 'Small');
    expect(textSizeLabel('default'), 'Default');
    expect(textSizeLabel('large'), 'Large');
    expect(textSizeLabel('extra_large'), 'Extra large');
  });

  test('GET /me carries no text_size (it lives on the device)', () async {
    final me = asJson(await fileBackedApi().get('/me'));
    expect(me.containsKey('text_size'), isFalse);
  });

  group('text size preference', () {
    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });

    test('defaults to Default (scale 1.0)', () async {
      final container = _container(await devicePrefs());
      expect(container.read(textSizeProvider), 'default');
      expect(container.read(textScaleProvider), 1.0);
    });

    test('a chosen size is saved on the device', () async {
      final prefs = await devicePrefs();
      final first = _container(prefs);
      await first.read(textSizeProvider.notifier).set('large');
      expect(first.read(textSizeProvider), 'large');
      expect(first.read(textScaleProvider), 1.15);
      expect(prefs.getString('text_size'), 'large');

      final second = _container(prefs);
      expect(second.read(textSizeProvider), 'large');
      expect(second.read(textScaleProvider), 1.15);
    });

    test('an invalid stored value reads as Default', () async {
      final prefs = await devicePrefs();
      await prefs.setString('text_size', 'huge');
      final container = _container(prefs);
      expect(container.read(textSizeProvider), 'default');
      expect(container.read(textScaleProvider), 1.0);
    });

    test('without a device store the choice still applies', () async {
      final container = _container(null);
      expect(container.read(textSizeProvider), 'default');
      await container.read(textSizeProvider.notifier).set('small');
      expect(container.read(textSizeProvider), 'small');
      expect(container.read(textScaleProvider), 0.9);
    });

    test('a failed save does not throw and the choice still applies', () async {
      SharedPreferencesAsyncPlatform.instance = FailingSavePrefs();
      final container = _container(await devicePrefs());
      await container.read(textSizeProvider.notifier).set('extra_large');
      expect(container.read(textSizeProvider), 'extra_large');
      expect(container.read(textScaleProvider), 1.3);
    });
  });

  testWidgets('Settings > Text size reads and saves the device value', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = (await tester.runAsync(() async {
      final p = await devicePrefs();
      await p.setString('text_size', 'small');
      return p;
    }))!;

    await pumpTikumApp(tester, prefs: prefs);
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/settings');
    await tester.pumpAndSettle();

    final settings = find.byType(SettingsScreen);
    expect(find.text('Small'), findsOneWidget);
    expect(
      MediaQuery.textScalerOf(tester.element(settings)).scale(10),
      closeTo(9, 0.001),
    );

    await tester.ensureVisible(find.text('Text size'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text size'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Extra large'));
    await tester.pumpAndSettle();

    // The tap saves it and closes the sheet: no Done.
    expect(
      find.text('Makes all text in the app smaller or larger.'),
      findsNothing,
    );
    expect(find.text('Extra large'), findsOneWidget);
    expect(prefs.getString('text_size'), 'extra_large');
    expect(
      MediaQuery.textScalerOf(tester.element(settings)).scale(10),
      closeTo(13, 0.001),
    );
  });

  group('Settings > Text size samples', () {
    testWidgets('each size has an "Aa" in that size on the right', (
      tester,
    ) async {
      await _openTextSizeSheet(tester);

      expect(_sampleSizes(tester), _sizes([16.2, 18, 20.7, 23.4]));
      for (final label in _labels) {
        final row = tester.getRect(_row(label));
        final sample = tester.getRect(_sample(label));
        expect(sample.right, row.right);
        expect(sample.left, greaterThan(row.center.dx));
      }
      // The samples don't make the larger options taller.
      expect({
        for (final label in _labels) tester.getSize(_row(label)).height,
      }, hasLength(1));
    });

    testWidgets('the samples stay the same whatever size is on', (
      tester,
    ) async {
      await _openTextSizeSheet(tester, textSize: 'extra_large');
      expect(_sampleSizes(tester), _sizes([16.2, 18, 20.7, 23.4]));

      // The new size is on while the sheet still slides out.
      await tester.tap(_row('Small'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        MediaQuery.textScalerOf(tester.element(_row('Small'))).scale(10),
        closeTo(9, 0.001),
      );
      expect(_sampleSizes(tester), _sizes([16.2, 18, 20.7, 23.4]));
      await tester.pumpAndSettle();
    });

    testWidgets("the samples follow the phone's own font size", (tester) async {
      await _openTextSizeSheet(tester, textSize: 'large');
      _setPhoneFontSize(tester, 1.5);
      await tester.pumpAndSettle();

      expect(_sampleSizes(tester), _sizes([24.3, 27, 31.05, 35.1]));
    });

    testWidgets('fits a narrow phone with the largest text', (tester) async {
      await _openTextSizeSheet(tester, textSize: 'extra_large');
      _setPhoneFontSize(tester, 1.3);
      tester.view.physicalSize = const Size(1080, 2340);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(_sampleSizes(tester).last, closeTo(30.42, 0.001));
      for (final label in _labels) {
        expect(tester.getRect(_sample(label)).right, lessThanOrEqualTo(360));
      }
    });

    testWidgets('screen readers hear the size, not the sample', (tester) async {
      final semantics = tester.ensureSemantics();
      await _openTextSizeSheet(tester);

      expect(_sample('Large'), findsOneWidget);
      expect(find.semantics.byLabel('Large'), findsOne);
      expect(find.semantics.byLabel(RegExp('Aa')), findsNothing);
      semantics.dispose();
    });
  });
}
