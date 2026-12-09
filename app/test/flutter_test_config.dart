import 'dart:async';

import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/clock.dart';

/// Every test runs in the sample data's world, as sample mode does
/// (main.dart): "now" is Friday 14 November 2025, 19:30 Asia/Jakarta.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  tikumClock = () => SampleBackend.sampleNow;
  await testMain();
}
