import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'models/models.dart' show GeoPoint;
import 'permission_turn.dart';

/// The device's last known position, a quick lookup: with [ask], asks for
/// the permission when it isn't granted and Android still allows asking
/// (after the notification dialog, if one is open). Null when there is none,
/// the permission isn't granted, location is off or anything fails.
Future<GeoPoint?> readDevicePosition({bool ask = true}) =>
    _read(ask: ask, Geolocator.getLastKnownPosition);

/// One fix with medium accuracy within 10 s, null as for
/// [readDevicePosition]. Never asks for the permission.
Future<GeoPoint?> readDeviceFix() => _read(
  ask: false,
  () => Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.medium,
      timeLimit: Duration(seconds: 10),
    ),
  ),
);

Future<GeoPoint?> _read(
  Future<Position?> Function() read, {
  required bool ask,
}) async {
  try {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && ask) {
      permission = await inPermissionTurn(Geolocator.requestPermission);
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return null;
    }
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    final position = await read();
    return position == null
        ? null
        : (lat: position.latitude, lng: position.longitude);
  } catch (_) {
    return null;
  }
}

/// The current location for distances: null until [locate] finds it, then
/// the same point for the rest of the app run (it's never tracked). The
/// providers that send `lat`/`lng` watch it, so they load without it and
/// reload once it's known. Tests pass a fixed [readPosition].
class CurrentLocation extends Notifier<GeoPoint?> {
  CurrentLocation(this.readPosition, [this.readFix]);

  /// Reads the last known position; asks for the permission only with `ask`.
  final Future<GeoPoint?> Function({bool ask}) readPosition;

  /// Finds the position when there is no last known one.
  final Future<GeoPoint?> Function()? readFix;

  Future<GeoPoint?>? _located;

  /// The [readPosition] of the read on its way, or done: Home waits for it,
  /// so it loads once and not again a moment later. Not for [readFix], which
  /// can take 10 s. Null before the first [locate].
  Future<void>? lastKnown;

  @override
  GeoPoint? build() => null;

  /// Reads the position the first time it's called in an app run. Home's
  /// first open reads it without asking: the permission is asked where the
  /// user picks live location (onboarding's Location step) or taps Use
  /// current location, both with [ask]. Later calls return that result, so
  /// Home doesn't read again; with [ask], a null result is read again,
  /// asking for the permission if Android still allows it.
  Future<GeoPoint?> locate({bool ask = false}) async {
    final previous = _located;
    if (previous == null) return _located = _read(ask: ask);
    final point = await previous;
    if (point != null || !ask) return point;
    // Two taps share one new read.
    if (identical(_located, previous)) _located = _read(ask: true);
    return _located!;
  }

  Future<GeoPoint?> _read({required bool ask}) async {
    final last = readPosition(ask: ask).then(_found);
    lastKnown = last;
    return await last ?? _found(await readFix?.call());
  }

  GeoPoint? _found(GeoPoint? point) {
    if (ref.mounted) state = point;
    return point;
  }
}

final currentLocationProvider = NotifierProvider<CurrentLocation, GeoPoint?>(
  () => CurrentLocation(readDevicePosition, readDeviceFix),
);
