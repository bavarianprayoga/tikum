import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Lets the running test reach a server on this computer. flutter_test answers
/// every request with a 400 once a test in the same process has started its
/// binding, and CI runs many test files in one process (tool/test-shard.sh).
void useRealHttp() {
  final previous = HttpOverrides.current;
  HttpOverrides.global = null;
  addTearDown(() => HttpOverrides.global = previous);
}
