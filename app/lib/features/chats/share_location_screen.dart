import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../core/models/models.dart' show ChatLocation;
import '../../core/models/place.dart' show GeoPoint;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../sessions/location_screens.dart' show defaultMapPoint, locateOrToast;

/// What [ShareLocationScreen] pops with: the point and an optional caption.
typedef SharedLocation = ({ChatLocation location, String caption});

/// "Share location", full screen over the chat.
Route<SharedLocation> shareLocationRoute() => MaterialPageRoute(
  fullscreenDialog: true,
  builder: (_) => const ShareLocationScreen(),
);

/// Share a location (chats.md § Share a location): a single point, not
/// live. The user moves the map under the pin, which starts at the current
/// location; the address is looked up once the map stops (GET
/// /places/reverse-geocode). No place search: picking a suggestion would
/// bill Place Details. An optional name and caption, then Send location
/// pops with a [SharedLocation].
class ShareLocationScreen extends ConsumerStatefulWidget {
  const ShareLocationScreen({super.key});

  @override
  ConsumerState<ShareLocationScreen> createState() =>
      _ShareLocationScreenState();
}

class _ShareLocationScreenState extends ConsumerState<ShareLocationScreen> {
  final _name = TextEditingController();
  final _caption = TextEditingController();
  GoogleMapController? _map;

  /// Where the pin is.
  late GeoPoint _point;

  /// The camera is moving: the pin is lifted.
  bool _moving = false;

  /// The address at [_point]; null while it's looked up or when none was
  /// found ([_lookingUp] tells which).
  String? _address;
  bool _lookingUp = false;

  /// Numbers the lookups: only the latest one's answer is used.
  int _lookups = 0;

  /// The first camera stop is the start position, not a move.
  bool _ignoreNextIdle = true;

  @override
  void initState() {
    super.initState();
    _point = ref.read(currentLocationProvider) ?? defaultMapPoint;
    unawaited(_lookUp(_point));
  }

  @override
  void dispose() {
    _map?.dispose();
    _name.dispose();
    _caption.dispose();
    super.dispose();
  }

  Future<void> _lookUp(GeoPoint point) async {
    final id = ++_lookups;
    _lookingUp = true;
    _address = null;
    if (mounted) setState(() {});
    String? address;
    try {
      address = (await ref.read(pinLookupProvider(point).future)).address;
    } on TikumApiException {
      address = null; // The point can still be sent without one.
    }
    if (!mounted || id != _lookups) return;
    setState(() {
      _lookingUp = false;
      _address = address;
    });
  }

  Future<void> _useCurrentLocation() async {
    final point = await locateOrToast(context, ref);
    if (point == null || !mounted) return;
    _point = point;
    _ignoreNextIdle = true;
    unawaited(_map?.animateCamera(CameraUpdate.newLatLng(_latLng(point))));
    await _lookUp(point);
  }

  void _onCameraIdle() {
    if (_moving) setState(() => _moving = false);
    if (_ignoreNextIdle) {
      _ignoreNextIdle = false;
      return;
    }
    unawaited(_lookUp(_point));
  }

  void _send() {
    final name = _name.text.trim();
    Navigator.of(context).pop<SharedLocation>((
      location: ChatLocation(
        lat: _point.lat,
        lng: _point.lng,
        name: name.isEmpty ? null : name,
        address: _address,
      ),
      caption: _caption.text.trim(),
    ));
  }

  static LatLng _latLng(GeoPoint p) => LatLng(p.lat, p.lng);

  Widget _mapView() {
    if (!Env.hasMaps) return const TikumMapView(showAttribution: false);
    return GoogleMap(
      initialCameraPosition: CameraPosition(target: _latLng(_point), zoom: 16),
      onMapCreated: (c) => _map = c,
      onCameraMoveStarted: () {
        if (!_moving) setState(() => _moving = true);
      },
      onCameraMove: (p) =>
          _point = (lat: p.target.latitude, lng: p.target.longitude),
      onCameraIdle: _onCameraIdle,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
    );
  }

  Widget _addressLine() {
    final colors = context.colors;
    final style = TikumText.body14.copyWith(color: colors.inkMuted);
    final Widget line;
    if (_lookingUp) {
      line = Text('Finding the address…', style: style);
    } else {
      line = Text(
        _address ?? 'Address not found',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: _address == null ? style : style.copyWith(color: colors.ink),
      );
    }
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TikumIcon(TikumIcons.pin, size: 18, color: colors.accentText),
          const SizedBox(width: 8),
          Expanded(child: line),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final inset = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _mapView(),
                IgnorePointer(
                  child: Center(
                    child: Transform.translate(
                      offset: Offset(
                        0,
                        TikumMapPin.height / 2 - TikumMapPin.tipOffset.dy,
                      ),
                      child: TikumMapPin(lifted: _moving),
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  top: 0,
                  child: SafeArea(
                    child: TikumIconButton(
                      icon: TikumIcons.x,
                      semanticLabel: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                ),
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: TikumIconButton(
                    icon: TikumIcons.locate,
                    semanticLabel: 'Use current location',
                    onPressed: _useCurrentLocation,
                  ),
                ),
              ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + inset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Text('Share location', style: TikumText.title18),
                  _addressLine(),
                  TikumTextField(
                    label: 'Name (optional)',
                    hint: 'e.g. North gate',
                    controller: _name,
                    textInputAction: TextInputAction.next,
                  ),
                  TikumTextField(
                    label: 'Caption (optional)',
                    controller: _caption,
                    textInputAction: TextInputAction.done,
                  ),
                  TikumButton(
                    label: 'Send location',
                    onPressed: _lookingUp ? null : _send,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
