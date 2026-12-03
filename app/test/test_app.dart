import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferencesWithCache;
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/main.dart';

/// A [SampleBackend] that reads the fixtures straight from disk (the test
/// runs in app/), so loading finishes inside the fake-async zone.
SampleBackend fileBackedBackend() =>
    SampleBackend(loadAsset: (key) async => File(key).readAsStringSync());

/// A [TikumApi] on [fileBackedBackend].
TikumApi fileBackedApi() => TikumApi(backend: fileBackedBackend());

/// Pumps the app in the 412x917 Figma frame. [signedIn] overrides
/// [authProvider] so the app opens on Home instead of Login. [prefs] is the
/// device store behind [displayPrefsProvider] (e.g. with `theme` = `light`
/// to start in light mode); without it the defaults apply (dark).
Future<void> pumpTikumApp(
  WidgetTester tester, {
  bool signedIn = true,
  SharedPreferencesWithCache? prefs,
}) async {
  tester.view.physicalSize = const Size(1236, 2751);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        apiProvider.overrideWithValue(fileBackedApi()),
        if (signedIn)
          authProvider.overrideWith(
            () => AuthNotifier(const AuthState(signedIn: true)),
          ),
        if (prefs != null) displayPrefsProvider.overrideWithValue(prefs),
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
}
