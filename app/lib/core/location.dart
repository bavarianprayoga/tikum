import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'models/models.dart' show GeoPoint;
import 'permission_turn.dart';

/// The device's position: asks for the permission when it isn't granted
/// and Android still allows asking (after the notification dialog, if one
/// is open), then takes the last known position, or one fix with medium
/// accuracy within 10 s. Null when the permission is denied, location is
/// off or anything fails.
Future<GeoPoint?> readDevicePosition() async {
  try {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await inPermissionTurn(Geolocator.requestPermission);
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return null;
    }
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    final position =
        await Geolocator.getLastKnownPosition() ??
        await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 10),
          ),
        );
    return (lat: position.latitude, lng: position.longitude);
  } catch (_) {
    return null;
  }
}

/// The current location for distances: null until [locate] finds it, then
/// the same point for the rest of the app run (it's never tracked). The
/// providers that send `lat`/`lng` watch it, so they load without it and
/// reload once it's known. Tests pass a fixed [readPosition].
class CurrentLocation extends Notifier<GeoPoint?> {
  CurrentLocation([this.readPosition = readDevicePosition]);

  final Future<GeoPoint?> Function() readPosition;

  Future<GeoPoint?>? _located;

  @override
  GeoPoint? build() => null;

  /// Reads the position the first time it's called in an app run (Home's
  /// first open). Later calls return that result, so Home doesn't ask again
  /// after a denial. With [retry] (Use current location, which the user
  /// asks for), a null result is read again, asking for the permission if
  /// Android still allows it.
  Future<GeoPoint?> locate({bool retry = false}) async {
    final first = _located ??= _read();
    final point = await first;
    if (point != null || !retry) return point;
    // Two taps share one new read.
    if (identical(_located, first)) _located = _read();
    return _located!;
  }

  Future<GeoPoint?> _read() => readPosition().then((point) {
    if (ref.mounted) state = point;
    return point;
  });
}

final currentLocationProvider = NotifierProvider<CurrentLocation, GeoPoint?>(
  CurrentLocation.new,
);
