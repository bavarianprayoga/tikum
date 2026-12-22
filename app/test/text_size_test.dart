import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferencesWithCache;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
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

void main() {
  group('text size preference', () {
    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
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
      find.text('Makes all text in the app smaller or larger'),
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
