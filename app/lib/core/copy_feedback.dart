import 'dart:async' show TimeoutException;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';

/// MainActivity.kt answers `sdkInt` with Build.VERSION.SDK_INT.
const deviceChannel = MethodChannel('tikum/device');

bool? _systemConfirmsCopy;

/// Whether the system confirms a clipboard copy on its own: Android 13+
/// (API 33) shows a copy preview, so the app's "copied" toast would say it
/// twice (architecture.md, the share link bullet). False elsewhere, and
/// when the version can't be read (tests), so the toast still shows.
Future<bool> systemConfirmsCopy() async {
  final known = _systemConfirmsCopy;
  if (known != null) return known;
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return _systemConfirmsCopy = false;
  }
  try {
    // An engine without the handler may never answer (widget tests).
    final sdkInt = await deviceChannel
        .invokeMethod<int>('sdkInt')
        .timeout(const Duration(milliseconds: 500));
    return _systemConfirmsCopy = (sdkInt ?? 0) >= 33;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  } on TimeoutException {
    return false;
  }
}

/// Forgets the cached answer, for tests that mock [deviceChannel].
@visibleForTesting
void resetSystemConfirmsCopy() => _systemConfirmsCopy = null;
