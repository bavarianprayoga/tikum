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
import 'package:tikum/features/users/settings_screen.dart';

import 'test_app.dart';

ProviderContainer _container(SharedPreferencesWithCache? prefs) {
  final container = ProviderContainer(
    overrides: [displayPrefsProvider.overrideWithValue(prefs)],
  );
  addTearDown(container.dispose);
  return container;
}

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
}
