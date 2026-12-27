import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField, TimePickerDialog;
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/auth/auth_state.dart';
import 'package:tikum/core/local_store.dart';
import 'package:tikum/core/location.dart';
import 'package:tikum/core/models/models.dart' show GeoPoint;
import 'package:tikum/core/providers.dart';
import 'package:tikum/main.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

/// A [SampleBackend] that reads the fixtures straight from disk (the test
/// runs in app/), so loading finishes inside the fake-async zone.
SampleBackend fileBackedBackend() =>
    SampleBackend(loadAsset: (key) async => File(key).readAsStringSync());

/// A [TikumApi] on [fileBackedBackend].
TikumApi fileBackedApi() => TikumApi(backend: fileBackedBackend());

/// The device store as `main()` opens it, on whatever
/// SharedPreferencesAsyncPlatform.instance the test set.
Future<SharedPreferencesWithCache> devicePrefs() =>
    SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: displayPrefsKeys,
      ),
    );

/// The current location as [point] (null: denied or off), so tests never
/// call the geolocator plugin.
Override fixedLocation([GeoPoint? point]) => currentLocationProvider
    .overrideWith(() => CurrentLocation(({ask = true}) async => point));

/// A device store whose writes fail (e.g. a full or broken disk).
final class FailingSavePrefs extends InMemorySharedPreferencesAsync {
  FailingSavePrefs() : super.empty();

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async => throw StateError('disk full');
}

/// Types a time in the open time picker and confirms it.
Future<void> enterPickerTime(
  WidgetTester tester,
  String hour,
  String minute,
) async {
  final picker = find.byType(TimePickerDialog);
  await tester.tap(find.byTooltip('Switch to text input mode'));
  await tester.pumpAndSettle();
  final fields = find.descendant(of: picker, matching: find.byType(TextField));
  await tester.enterText(fields.first, hour);
  await tester.enterText(fields.last, minute);
  await tester.tap(find.descendant(of: picker, matching: find.text('OK')));
  await tester.pumpAndSettle();
}

/// Pumps the app in the 412x917 Figma frame. [signedIn] overrides
/// [authProvider] so the app opens on Home instead of Login. [prefs] is the
/// device store behind [displayPrefsProvider] (e.g. with `theme` = `light`
/// to start in light mode); without it the defaults apply (Dark, Default
/// size). [location] is the device's position, read when Home opens; null
/// by default (location off). [api] replaces [fileBackedApi]. [store] holds
/// the device copies; without it none are kept. [settle] false stops at the
/// first frame, for a page that keeps loading.
Future<void> pumpTikumApp(
  WidgetTester tester, {
  bool signedIn = true,
  SharedPreferencesWithCache? prefs,
  GeoPoint? location,
  TikumApi? api,
  LocalStore? store,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(api ?? fileBackedApi()),
        if (signedIn)
          authProvider.overrideWith(
            () => AuthNotifier(const Ready(sampleUserId)),
          ),
        if (prefs != null) displayPrefsProvider.overrideWithValue(prefs),
        if (store != null) localStoreProvider.overrideWithValue(store),
        fixedLocation(location),
      ],
      child: const TikumApp(),
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

/// Records the URLs the app opens instead of leaving the test; with
/// [failWith] set it throws, like Android without an app for the link.
class FakeLauncher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  final launched = <String>[];
  Object? failWith;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    if (failWith != null) throw failWith!;
    launched.add(url);
    return true;
  }
}

/// Installs a [FakeLauncher] for this test and restores the platform after.
FakeLauncher installFakeLauncher() {
  final launcher = FakeLauncher();
  final previous = UrlLauncherPlatform.instance;
  UrlLauncherPlatform.instance = launcher;
  addTearDown(() => UrlLauncherPlatform.instance = previous);
  return launcher;
}
