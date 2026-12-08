import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/location.dart';
import 'package:tikum/core/permission_turn.dart';

/// geolocator's channel when no platform implementation registers, as in
/// tests.
const _geolocator = MethodChannel('flutter.baseflow.com/geolocator');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a permission request starts after the one before it ends', () async {
    final first = Completer<void>();
    final firstDone = inPermissionTurn(() => first.future);
    var started = false;
    final second = inPermissionTurn(() async => started = true);

    await pumpEventQueue();
    expect(started, isFalse);

    first.complete();
    await firstDone;
    expect(await second, isTrue);
  });

  test('a failed request lets the next one start', () async {
    final failed = inPermissionTurn<void>(() async => throw StateError('no'));
    await expectLater(failed, throwsStateError);
    expect(await inPermissionTurn(() async => 'next'), 'next');
  });

  test(
    'the location request waits while the notification dialog is open',
    () async {
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_geolocator, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'checkPermission' => 0, // denied: not decided yet
          'requestPermission' => 2, // whileInUse
          'isLocationServiceEnabled' => true,
          'getLastKnownPosition' => {'latitude': -6.234, 'longitude': 106.853},
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_geolocator, null));

      // Push asks for notifications first, and the user hasn't answered yet.
      final notificationAnswer = Completer<void>();
      final notifications = inPermissionTurn(() => notificationAnswer.future);
      final position = readDevicePosition();

      await pumpEventQueue();
      expect(calls, ['checkPermission']);

      notificationAnswer.complete();
      await notifications;
      expect(await position, (lat: -6.234, lng: 106.853));
      expect(calls, [
        'checkPermission',
        'requestPermission',
        'isLocationServiceEnabled',
        'getLastKnownPosition',
      ]);
    },
  );
}
