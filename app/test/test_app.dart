import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/auth/auth_state.dart';
import 'package:tikum/main.dart';

/// A [TikumApi] whose sample backend reads the fixtures straight from disk
/// (the test runs in app/), so loading finishes inside the fake-async zone.
TikumApi fileBackedApi() => TikumApi(
  backend: SampleBackend(
    loadAsset: (key) async => File(key).readAsStringSync(),
  ),
);

/// Pumps the app in the 412x917 Figma frame. [signedIn] overrides
/// [authProvider] so the app opens on Home instead of Login.
Future<void> pumpTikumApp(WidgetTester tester, {bool signedIn = true}) async {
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
      ],
      child: const TikumApp(),
    ),
  );
  await tester.pumpAndSettle();
}
