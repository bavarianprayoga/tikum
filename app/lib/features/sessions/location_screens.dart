import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../core/config.dart';
import '../../core/motion.dart';
import '../../core/models/models.dart'
    show Area, GeoPoint, PlaceDetails, PlaceSuggestion, Session;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/grow_clip.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/ticket.dart';
import 'create_widgets.dart';

/// Google Maps for the venue ([Maps URLs](https://developers.google.com/maps/documentation/urls/get-started),
/// search action): the place for a searched venue (`place_id`), the
/// coordinates for a dropped pin, the venue text when there's no pin.
Uri mapsUri(Session s) => Uri.https('www.google.com', '/maps/search/', {
  'api': '1',
  'query': switch (s.location) {
    final p? => '${p.lat},${p.lng}',
    null => [s.placeName, s.address].where((t) => t.isNotEmpty).join(', '),
  },
  'query_place_id': ?s.placeId,
});

final _kecamatan = RegExp(r'^Kec(\.|amatan) ');

/// The address up to its kecamatan, which the line below it names with the
/// city: "Jl. Bintaro Utama 3A, Pondok Karya" of Google's "Jl. Bintaro Utama
/// 3A, Pondok Karya, Kec. Pd. Aren, Kota Tangerang Selatan, Banten 15225".
String _streetAddress(Session s) => s.address
    .split(', ')
    .takeWhile((p) => p != s.area.district && !_kecamatan.hasMatch(p))
    .join(', ');

/// The venue row of the session ticket: place, address, [areaLine] and the
/// host's location note. Tapping it opens Google Maps
/// (app-structure.md § Session details).
TikumInfoRow sessionLocationRow(
  Session s, {
  required String areaLine,
  String? heroTag,
}) {
  final street = _streetAddress(s);
  final note = s.locationNote;
  return TikumInfoRow(
    heroTag: heroTag,
    icon: TikumIcons.pin,
    title: s.placeName,
    detail: [
      if (street.isNotEmpty && street != s.placeName) street,
      areaLine,
      if (note != null && note.isNotEmpty) note,
    ].join('\n'),
    // ponytail: no error toast; Android always has a browser for https.
    onTap: () => launchUrl(
      mapsUri(s),
      mode: LaunchMode.externalApplication,
    ).catchError((Object _) => false),
  );
}

/// The result of the location flow (Figma 6e-6h): the `sessions` columns
/// place_name, address, area_id, location_note, place_id and location.
class PickedLocation {
  const PickedLocation({
    required this.placeName,
    required this.address,
    required this.area,
    this.locationNote,
    this.placeId,
    this.location,
  });

  /// A searched venue (GET /places/{place_id}). Outside every area the
  /// nearest of `nearby_areas` is preselected; the host can change it.
  factory PickedLocation.fromDetails(PlaceDetails d) => PickedLocation(
    placeName: d.name,
    address: d.address,
    area: d.area ?? d.nearbyAreas.firstOrNull ?? Area.none,
    placeId: d.placeId,
    location: d.location,
  );

  final String placeName;
  final String address;
  final Area area;
  final String? locationNote;

  /// Google place id; null for a dropped pin.
  final String? placeId;

  /// The pin; null only for a location saved before pins existed.
  final GeoPoint? location;

  PickedLocation copyWith({
    String? placeName,
    String? address,
    Area? area,
    String? locationNote,
  }) => PickedLocation(
    placeName: placeName ?? this.placeName,
    address: address ?? this.address,
    area: area ?? this.area,
    locationNote: locationNote ?? this.locationNote,
    placeId: placeId,
    location: location,
  );
}

/// Where a map pin starts when the current location isn't known (and
/// nothing was picked): central Jakarta Selatan.
const GeoPoint defaultMapPoint = (lat: -6.2615, lng: 106.8106);

/// Shown when Use current location finds no position.
const String _noLocationMessage =
    "Couldn't get your location. Search for a place or drop a pin.";

/// The current location for Use current location. Without one yet, reads
/// it again, asking for the permission if Android still allows it. Null
/// after a toast when there's no position.
Future<GeoPoint?> locateOrToast(BuildContext context, WidgetRef ref) async {
  final point = await ref
      .read(currentLocationProvider.notifier)
      .locate(ask: true);
  if (point == null && context.mounted) {
    showTikumToast(context, _noLocationMessage);
  }
  return point;
}

LatLng _latLng(GeoPoint p) => LatLng(p.lat, p.lng);

/// A dropped pin at [point] (GET /places/reverse-geocode). The venue name
/// is typed on the details screen.
Future<PickedLocation> _pinAt(WidgetRef ref, GeoPoint point) async {
  final pin = pinLookupProvider(point);
  // A failed lookup is kept like an answer: ask again.
  if (ref.read(pin).hasError) ref.invalidate(pin);
  final lookup = await readAnswer(ref, pin.future);
  return PickedLocation(
    placeName: '',
    address: lookup.address ?? '',
    area: lookup.area ?? lookup.nearbyAreas.firstOrNull ?? Area.none,
    location: point,
  );
}

/// "Google" attribution, PJS Bold 12 Ink muted, for the static map (the
/// real map draws its own logo). It sits on the map, which is dark in both
/// modes, so it keeps the dark palette.
Widget _googleLabel() => ExcludeSemantics(
  child: Text(
    'Google',
    style: TikumText.body12SemiBold.copyWith(
      fontWeight: FontWeight.w700,
      color: TikumPalette.dark.inkMuted,
    ),
  ),
);

// ---------------------------------------------------------------- 6g

/// Sheet "Area for this pin" (6g): the 6 areas nearest [point]
/// (GET /areas/nearby). Returns the chosen area.
Future<Area?> showAreaSheet(
  BuildContext context,
  Area current,
  GeoPoint? point,
) {
  return showTikumSheet<Area>(
    context,
    builder: (_) => _AreaSheet(current: current, point: point),
  );
}

class _AreaSheet extends ConsumerWidget {
  const _AreaSheet({required this.current, required this.point});

  final Area current;
  final GeoPoint? point;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = point;
    final async = p == null ? null : ref.watch(areasNearbyProvider(p));
    final areas = async?.value;

    final Widget content;
    if (areas != null) {
      content = ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.6,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < areas.length; i++) ...[
                if (i > 0) const TikumDivider(),
                TikumAreaRow(
                  name: areas[i].name,
                  detail: areas[i].nameWithCity,
                  selected: areas[i].id == current.id,
                  onTap: () => Navigator.of(context).pop(areas[i]),
                ),
              ],
            ],
          ),
        ),
      );
    } else if (p == null || async == null) {
      // A location saved before pins existed has no areas around it.
      content = const TikumEmptyState(
        icon: TikumIcons.alert,
        title: "Couldn't load the areas",
      );
    } else if (async.hasError && !async.retrying) {
      content = TikumLoadError(
        title: "Couldn't load the areas",
        retrying: async.isLoading,
        onRetry: () => ref.invalidate(areasNearbyProvider(p)),
        centered: false,
      );
    } else {
      content = Padding(
        padding: EdgeInsets.all(TikumSpace.xl),
        child: Center(
          child: CircularProgressIndicator(color: context.colors.accent),
        ),
      );
    }

    return TikumSheet(
      title: 'Area for this pin',
      showCancel: false,
      children: [content],
    );
  }
}

// ---------------------------------------------------------------- 6e

/// The camera callbacks of [LocationMapScreen]'s map: the camera starts
/// moving, moves to a centre, and stops.
typedef LocationMapCallbacks = ({
  VoidCallback onMoveStarted,
  ValueChanged<GeoPoint> onMove,
  VoidCallback onIdle,
});

/// Full-screen map with the pin in the centre and the venue sheet (6e).
/// With a Maps key the map is Google Maps: the host moves the map under the
/// pin, and the spot is looked up once the map stops. While the map moves
/// the pin lifts and the search bar and the sheet step aside ([_StepAside]). Pops with the [PickedLocation]
/// confirmed on the details screen.
class LocationMapScreen extends ConsumerStatefulWidget {
  const LocationMapScreen({super.key, this.initial, this.mapBuilder});

  final PickedLocation? initial;

  /// For tests: builds a stand-in for the map, which drives the camera
  /// callbacks itself.
  final Widget Function(LocationMapCallbacks map)? mapBuilder;

  @override
  ConsumerState<LocationMapScreen> createState() => _LocationMapScreenState();
}

class _LocationMapScreenState extends ConsumerState<LocationMapScreen> {
  PickedLocation? _picked;
  GoogleMapController? _map;

  /// The camera centre.
  late GeoPoint _center;

  /// The camera is moving: the pin is lifted.
  bool _moving = false;
  bool _sheetHidden = false;

  /// Where the app moves the camera itself (the start position, a searched
  /// place), until it stops: a stop there doesn't replace the place with a
  /// dropped pin. A stop anywhere else is the host's, who took over the map.
  GeoPoint? _target;

  /// The spot whose lookup failed and why, until another lookup answers.
  (GeoPoint, String)? _failed;

  /// What the host typed on the details page before going back to move the
  /// pin: the next spot keeps the name and the note.
  PickedLocation? _typed;

  /// Numbers the spot lookups: only the latest one's answer is used, and
  /// "Use this location" waits for it, so [_picked] is never a spot the map
  /// has left.
  int _lookups = 0;
  int _answered = 0;
  bool get _lookingUp => _answered != _lookups;

  /// Drops the lookups still running ([_picked] was set another way).
  void _dropLookups() => _answered = ++_lookups;

  @override
  void initState() {
    super.initState();
    _picked = widget.initial;
    // The pin starts at the current location when it's known.
    final start =
        _picked?.location ??
        ref.read(currentLocationProvider) ??
        defaultMapPoint;
    // The first camera stop is the start position, not a move.
    _center = _target = start;
    if (_picked == null) _lookUp(start);
  }

  @override
  void dispose() {
    _map?.dispose();
    super.dispose();
  }

  Future<void> _lookUp(GeoPoint point) async {
    _sheetHidden = false;
    final id = ++_lookups;
    // From initState nothing is built yet (and no sheet shows).
    if (_picked != null || _failed != null) setState(() {});
    try {
      final pin = await _pinAt(ref, point);
      if (mounted && id == _lookups) {
        setState(() {
          _picked = pin.copyWith(
            placeName: _typed?.placeName,
            locationNote: _typed?.locationNote,
          );
          _failed = null;
        });
      }
    } on TikumApiException catch (e) {
      if (mounted && id == _lookups) {
        // The earlier spot isn't where the map is now: Use this location
        // would send it. Try again or moving the map looks it up again.
        setState(() {
          _picked = null;
          _failed = (point, e.message);
        });
      }
    } finally {
      if (id == _lookups) {
        _answered = id;
        if (mounted) setState(() {});
      }
    }
  }

  void _moveCamera(GeoPoint point) {
    _target = point;
    _map?.animateCamera(CameraUpdate.newLatLng(_latLng(point)));
  }

  /// Moves the pin to the current location; without one, it stays.
  Future<void> _useCurrentLocation() async {
    final point = await locateOrToast(context, ref);
    if (point == null || !mounted) return;
    _moveCamera(point);
    await _lookUp(point);
  }

  void _onCameraMoveStarted() {
    if (!_moving) setState(() => _moving = true);
  }

  void _onCameraMove(GeoPoint center) => _center = center;

  void _onCameraIdle() {
    // The pin settles on every stop, also the app's own.
    if (_moving) setState(() => _moving = false);
    final target = _target;
    _target = null;
    if (target == null || !_samePlace(_center, target)) _lookUp(_center);
  }

  Future<void> _openSearch() async {
    final result = await context.push<PickedLocation>(
      '/create/location/search',
    );
    if (!mounted || result == null) return;
    setState(() {
      _dropLookups();
      _sheetHidden = false;
      _picked = result;
      _failed = _typed = null;
    });
    final location = result.location;
    if (location != null) _moveCamera(location);
  }

  Future<void> _changeArea() async {
    final picked = _picked;
    if (picked == null) return;
    final area = await showAreaSheet(context, picked.area, picked.location);
    // An area near another pin, when a lookup answered meanwhile.
    if (!mounted || area == null || !identical(picked, _picked)) return;
    setState(() => _picked = picked.copyWith(area: area));
  }

  Future<void> _use() async {
    final picked = _picked;
    if (picked == null) return;
    final result = await context.push<LocationDetails>(
      '/create/location/details',
      extra: picked,
    );
    if (!mounted || result == null) return;
    final location = result.location;
    if (result.confirmed) return context.pop(location);
    setState(() {
      _picked = location;
      // A searched place's own name stays with the place.
      _typed = location.placeName == picked.placeName && picked.placeId != null
          ? location.copyWith(placeName: '')
          : location;
    });
  }

  Widget _mapView(BuildContext context) {
    final mapBuilder = widget.mapBuilder;
    if (mapBuilder != null) {
      return mapBuilder((
        onMoveStarted: _onCameraMoveStarted,
        onMove: _onCameraMove,
        onIdle: _onCameraIdle,
      ));
    }
    // On web, only while this screen is on top: there the map is an HTML
    // element that keeps taking clicks under the screens pushed over it
    // (search, details), and coming back builds a new map at the picked
    // spot. On Android the map stays under them.
    final onTop = !kIsWeb || (ModalRoute.of(context)?.isCurrent ?? true);
    if (!Env.hasMaps || !onTop) {
      _map = null; // the old map's controller goes with it
      _moving = false; // and its move won't stop; the pin is built after
      return const TikumMapView(showAttribution: false);
    }
    return GoogleMap(
      initialCameraPosition: CameraPosition(
        target: _latLng(_picked?.location ?? _center),
        zoom: 16,
      ),
      onMapCreated: (c) {
        _map = c;
        // Its first stop is the start position, not a move.
        _center = _target = _picked?.location ?? _center;
      },
      onCameraMoveStarted: _onCameraMoveStarted,
      onCameraMove: (p) =>
          _onCameraMove((lat: p.target.latitude, lng: p.target.longitude)),
      onCameraIdle: _onCameraIdle,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
    );
  }

  /// The place under the pin, or why it couldn't be looked up; null until
  /// the first lookup answers.
  Widget? _sheet(BuildContext context) {
    if (_picked case final picked?) {
      return TikumVenueSheetBody(
        placeName: picked.placeName.isEmpty ? 'Dropped pin' : picked.placeName,
        address: picked.address.isEmpty ? null : picked.address,
        areaName: picked.area.name,
        areaDetail: picked.area.nameWithCity,
        lookingUp: _lookingUp,
        onChangeArea: _changeArea,
        onUse: _use,
      );
    }
    if (_failed case (final point, final message)) {
      return _mapPanel(
        context,
        child: TikumLoadError(
          title: message,
          retrying: _lookingUp,
          onRetry: () => _lookUp(point),
          centered: false,
        ),
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final sheet = _sheetHidden ? null : _sheet(context);

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // The map stays interactive. Tap again to recover the same pin.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _sheetHidden = !_sheetHidden),
            child: _mapView(context),
          ),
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
            left: 0,
            right: 0,
            top: 0,
            // On web the map is an HTML element that would take the
            // clicks meant for the widgets drawn over it.
            child: PointerInterceptor(
              child: SafeArea(
                bottom: false,
                child: _StepAside(
                  aside: _moving && _target == null,
                  to: const Offset(0, -1.4),
                  child: Padding(
                    padding: TikumInsets.horizontal.copyWith(
                      top: TikumSpace.sm,
                    ),
                    child: TikumMapSearchBar(
                      onBack: () => context.pop(),
                      onTap: _openSearch,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: PointerInterceptor(
              child: _StepAside(
                aside: _moving && _target == null,
                to: const Offset(0, 1),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: TikumInsets.horizontal.copyWith(
                        bottom: sheet == null
                            ? TikumInsets.bottomGutter(context)
                            : TikumSpace.sm,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (!Env.hasMaps) _googleLabel(),
                          const Spacer(),
                          TikumIconButton(
                            icon: TikumIcons.locate,
                            semanticLabel: 'Use current location',
                            onPressed: _useCurrentLocation,
                          ),
                        ],
                      ),
                    ),
                    if (sheet != null)
                      _SlideUpOnce(
                        child: _MapSheet(
                          onDismiss: () => setState(() => _sheetHidden = true),
                          child: sheet,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The surface of a panel at the bottom of a map.
Widget _mapPanel(BuildContext context, {required Widget child}) => Material(
  color: context.colors.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
  ),
  child: Padding(
    padding: TikumInsets.horizontal.copyWith(
      top: TikumSpace.lg,
      bottom: TikumInsets.bottomGutter(context),
    ),
    child: child,
  ),
);

/// Whether two camera centres are the same spot: about 5 metres apart at
/// most, as the map rounds the centre it was sent to.
bool _samePlace(GeoPoint a, GeoPoint b) =>
    (a.lat - b.lat).abs() < 5e-5 && (a.lng - b.lng).abs() < 5e-5;

/// Non-modal map panels leave panning available outside their bounds.
class _MapSheet extends StatefulWidget {
  const _MapSheet({required this.child, required this.onDismiss});

  final Widget child;
  final VoidCallback onDismiss;

  @override
  State<_MapSheet> createState() => _MapSheetState();
}

class _MapSheetState extends State<_MapSheet> {
  double _dy = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onVerticalDragStart: (_) => _dy = 0,
    onVerticalDragUpdate: (event) => _dy += event.delta.dy,
    onVerticalDragEnd: (event) {
      if (_dy > TikumSpace.xxxl || (event.primaryVelocity ?? 0) > 700) {
        widget.onDismiss();
      }
    },
    child: widget.child,
  );
}

/// Moves [child] off the map ([to], in its own size) and fades it while the
/// user drags the map ([aside]), so nothing covers where they aim, and
/// brings it back when the map stops (medium). It stays under reduced
/// motion.
class _StepAside extends StatelessWidget {
  const _StepAside({
    required this.aside,
    required this.to,
    required this.child,
  });

  final bool aside;
  final Offset to;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final away = aside && !TikumMotion.reduced(context);
    final duration = TikumMotion.of(context, TikumMotion.medium);
    return IgnorePointer(
      ignoring: away,
      child: AnimatedSlide(
        offset: away ? to : Offset.zero,
        duration: duration,
        curve: TikumMotion.enter,
        child: AnimatedOpacity(
          opacity: away ? 0 : 1,
          duration: duration,
          // Read out all the same: the map moves for a moment only.
          alwaysIncludeSemantics: true,
          child: child,
        ),
      ),
    );
  }
}

/// Slides [child] up from below (medium, enter) when it's first built;
/// later rebuilds don't replay it. Without motion it's there at once.
class _SlideUpOnce extends StatefulWidget {
  const _SlideUpOnce({required this.child});

  final Widget child;

  @override
  State<_SlideUpOnce> createState() => _SlideUpOnceState();
}

class _SlideUpOnceState extends State<_SlideUpOnce>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  late final Animation<Offset> _position = Tween(
    begin: const Offset(0, 1),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _controller, curve: TikumMotion.enter));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final duration = TikumMotion.of(context, TikumMotion.medium);
    if (duration == Duration.zero) {
      _controller.value = 1;
    } else {
      _controller
        ..duration = duration
        ..forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SlideTransition(position: _position, child: widget.child);
}

// ---------------------------------------------------------- Home area

/// Home area on a map (Settings, not in Figma): the user moves the map
/// under the pin, or searches a place, and the kecamatan of the nearest
/// area (GET /areas/nearby) is shown. Pops with that [Area]; Settings saves
/// its [Area.districtCode] as `home_district_code`. Only the kecamatan is
/// saved, never the point.
class HomeAreaMapScreen extends ConsumerStatefulWidget {
  const HomeAreaMapScreen({super.key, this.mapBuilder});

  /// For tests: see [LocationMapScreen.mapBuilder].
  final Widget Function(LocationMapCallbacks map)? mapBuilder;

  @override
  ConsumerState<HomeAreaMapScreen> createState() => _HomeAreaMapScreenState();
}

class _HomeAreaMapScreenState extends ConsumerState<HomeAreaMapScreen> {
  GoogleMapController? _map;
  late GeoPoint _center;

  /// The spot whose areas are shown: [_center] once the map stops. Only
  /// its lookup is watched, so earlier spots' answers are dropped.
  late GeoPoint _pin;

  /// The camera is moving: the pin is lifted.
  bool _moving = false;
  bool _sheetHidden = false;

  /// The app moves the camera itself (a searched place), not a finger.
  bool _appMoves = false;

  @override
  void initState() {
    super.initState();
    _center = _pin = ref.read(currentLocationProvider) ?? defaultMapPoint;
  }

  @override
  void dispose() {
    _map?.dispose();
    super.dispose();
  }

  void _lookUp(GeoPoint point) => setState(() {
    _sheetHidden = false;
    _pin = point;
  });

  /// Without Google Maps (no key) the camera doesn't move, so the spot is
  /// looked up here instead of on the camera stop.
  void _moveTo(GeoPoint point) {
    _center = point;
    if (_map case final map?) {
      _appMoves = true;
      map.animateCamera(CameraUpdate.newLatLng(_latLng(point)));
    }
    _lookUp(point);
  }

  Future<void> _useCurrentLocation() async {
    final point = await locateOrToast(context, ref);
    if (point != null && mounted) _moveTo(point);
  }

  Future<void> _openSearch() async {
    final result = await context.push<PickedLocation>(
      '/create/location/search',
    );
    final point = result?.location;
    if (mounted && point != null) _moveTo(point);
  }

  void _onCameraMoveStarted() {
    if (!_moving) setState(() => _moving = true);
  }

  void _onCameraMove(GeoPoint center) => _center = center;

  void _onCameraIdle() {
    _moving = _appMoves = false;
    _lookUp(_center);
  }

  Widget _mapView(BuildContext context) {
    final mapBuilder = widget.mapBuilder;
    if (mapBuilder != null) {
      return mapBuilder((
        onMoveStarted: _onCameraMoveStarted,
        onMove: _onCameraMove,
        onIdle: _onCameraIdle,
      ));
    }
    // See LocationMapScreen._mapView: on web the map would take the clicks
    // meant for the search screen pushed over it.
    final onTop = !kIsWeb || (ModalRoute.of(context)?.isCurrent ?? true);
    if (!Env.hasMaps || !onTop) {
      _map = null;
      _moving = false;
      return const TikumMapView(showAttribution: false);
    }
    return GoogleMap(
      initialCameraPosition: CameraPosition(target: _latLng(_center), zoom: 14),
      onMapCreated: (c) => _map = c,
      onCameraMoveStarted: _onCameraMoveStarted,
      onCameraMove: (p) =>
          _onCameraMove((lat: p.target.latitude, lng: p.target.longitude)),
      onCameraIdle: _onCameraIdle,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final nearby = areasNearbyProvider(_pin);
    final async = ref.watch(nearby);
    final area = async.value?.firstOrNull;
    final error = async.retrying ? null : async.error;
    final muted13 = TikumText.body13.copyWith(color: context.colors.inkMuted);

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // The map stays interactive. Tap again to recover the same pin.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _sheetHidden = !_sheetHidden),
            child: _mapView(context),
          ),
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
            left: 0,
            right: 0,
            top: 0,
            child: PointerInterceptor(
              child: SafeArea(
                bottom: false,
                child: _StepAside(
                  aside: _moving && !_appMoves,
                  to: const Offset(0, -1.4),
                  child: Padding(
                    padding: TikumInsets.horizontal.copyWith(
                      top: TikumSpace.sm,
                    ),
                    child: TikumMapSearchBar(
                      onBack: () => context.pop(),
                      onTap: _openSearch,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: PointerInterceptor(
              child: _StepAside(
                aside: _moving && !_appMoves,
                to: const Offset(0, 1),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: TikumInsets.horizontal.copyWith(
                        bottom: TikumSpace.sm,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (!Env.hasMaps) _googleLabel(),
                          const Spacer(),
                          TikumIconButton(
                            icon: TikumIcons.locate,
                            semanticLabel: 'Use current location',
                            onPressed: _useCurrentLocation,
                          ),
                        ],
                      ),
                    ),
                    if (!_sheetHidden)
                      _MapSheet(
                        onDismiss: () => setState(() => _sheetHidden = true),
                        child: _mapPanel(
                          context,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const TikumSheetHandle(),
                              const SizedBox(height: TikumSpace.sm),
                              Text(
                                'Home area',
                                style: TikumText.body12Medium.copyWith(
                                  color: context.colors.inkMuted,
                                ),
                              ),
                              const SizedBox(height: TikumSpace.xs),
                              Text(
                                area != null
                                    ? '${area.district}, ${area.city}'
                                    : error != null
                                    ? "Couldn't load the areas"
                                    : async.hasValue
                                    ? 'No area found here. Move the map.'
                                    : 'Finding the area…',
                                style: TikumText.title18Bold,
                              ),
                              const SizedBox(height: TikumSpace.xs),
                              Text(
                                error is TikumApiException
                                    ? error.message
                                    : 'We only save the area, not your exact '
                                          'spot',
                                style: muted13,
                              ),
                              const SizedBox(height: TikumSpace.lg),
                              if (error != null)
                                TikumButton(
                                  label: 'Try again',
                                  variant: TikumButtonVariant.secondary,
                                  busy: async.isLoading,
                                  onPressed: () => ref.invalidate(nearby),
                                )
                              else
                                TikumButton(
                                  label: 'Set as home area',
                                  onPressed: area == null
                                      ? null
                                      : () => context.pop(area),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 6f

/// Place search (6f): Google Places through the API, one session token per
/// search (reference-data.md § GET /places/autocomplete). Pops with the
/// chosen place as a [PickedLocation].
class LocationSearchScreen extends ConsumerStatefulWidget {
  const LocationSearchScreen({super.key});

  @override
  ConsumerState<LocationSearchScreen> createState() =>
      _LocationSearchScreenState();
}

class _LocationSearchScreenState extends ConsumerState<LocationSearchScreen> {
  final _controller = TextEditingController();
  final String _sessionToken = const Uuid().v4();
  Timer? _debounce;
  String _query = '';
  bool _picking = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Searches after a short pause, not on every keystroke.
  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _query = text);
    });
  }

  /// Pops with a pin at the current location. Like [_pick], it runs once at
  /// a time, so a second tap can't pop the map screen too.
  Future<void> _useCurrentLocation() async {
    if (_picking) return;
    setState(() => _picking = true);
    PickedLocation? pin;
    try {
      final point = await locateOrToast(context, ref);
      if (point != null) pin = await _pinAt(ref, point);
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
    if (!mounted) return;
    if (pin != null) {
      context.pop(pin);
    } else {
      setState(() => _picking = false);
    }
  }

  /// GET /places/{place_id} with the search's token, which ends the search.
  Future<void> _pick(PlaceSuggestion s) async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final details = await fetchPlaceDetails(
        ref.read(apiProvider),
        s.placeId,
        sessionToken: _sessionToken,
      );
      if (mounted) context.pop(PickedLocation.fromDetails(details));
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _picking = false);
      showTikumToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim();
    final async = q.length < 3
        ? null
        : ref.watch(
            placeSuggestionsProvider((q: q, sessionToken: _sessionToken)),
          );
    final places = async?.value;
    final muted = TikumText.body13.copyWith(color: context.colors.inkMuted);

    final top = MediaQuery.paddingOf(context).top;
    const barHeight = TikumMapSearchBar.height;
    return Scaffold(
      backgroundColor: const Color(0x00000000),
      body: Stack(
        children: [
          // The page grows out of the map's search bar, which is in the same
          // place, so the bar seems to stay and the map isn't replaced.
          Positioned.fill(
            child: TikumGrowClip(
              animation:
                  ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation,
              from: (size) => Rect.fromLTRB(
                TikumSpace.page + TikumMapSearchBar.pillLeft,
                top + TikumSpace.sm + 3,
                size.width - TikumSpace.page,
                top + TikumSpace.sm + barHeight - 3,
              ),
              child: ColoredBox(
                color: context.colors.canvas,
                child: Padding(
                  padding: EdgeInsets.only(
                    top: top + TikumSpace.sm + barHeight + TikumSpace.sm,
                  ),
                  child: _results(context, q, async, places, muted),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: TikumSpace.page,
                  vertical: TikumSpace.sm,
                ),
                child: TikumMapSearchBar(
                  controller: _controller,
                  autofocus: true,
                  onBack: () => context.pop(),
                  onChanged: _onChanged,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _results(
    BuildContext context,
    String q,
    AsyncValue<List<PlaceSuggestion>>? async,
    List<PlaceSuggestion>? places,
    TextStyle muted,
  ) => Material(
    type: MaterialType.transparency,
    child: SafeArea(
      top: false,
      child: ListView(
        padding: TikumInsets.page.copyWith(top: 0),
        children: [
          TikumPlaceRow(
            title: 'Use current location',
            icon: TikumIcons.locate,
            onTap: _useCurrentLocation,
          ),
          const TikumDivider(),
          if (async == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: TikumSpace.lg),
              child: Text('Type at least 3 letters', style: muted),
            )
          else if (places != null) ...[
            for (final p in places)
              TikumPlaceRow(
                title: p.primaryText,
                subtitle: p.secondaryText,
                onTap: () => _pick(p),
              ),
            if (places.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: TikumSpace.lg),
                child: Text('No places found', style: muted),
              ),
          ] else if (async.hasError && !async.retrying)
            TikumLoadError(
              title: "Couldn't search for places. Try again.",
              retrying: async.isLoading,
              onRetry: () => ref.invalidate(
                placeSuggestionsProvider((q: q, sessionToken: _sessionToken)),
              ),
              centered: false,
            )
          else
            Padding(
              padding: EdgeInsets.all(TikumSpace.xl),
              child: Center(
                child: CircularProgressIndicator(color: context.colors.accent),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: TikumSpace.lg),
            child: Center(
              child: Text(
                'powered by Google',
                style: TikumText.body12.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------- 6h

/// What [LocationDetailsScreen] pops with: the edited location, [confirmed]
/// with Use this location, or not when the host went back to the map.
typedef LocationDetails = ({PickedLocation location, bool confirmed});

/// Venue details (6h). Pops with [LocationDetails]; null when it's left
/// without a change.
class LocationDetailsScreen extends StatefulWidget {
  const LocationDetailsScreen({super.key, required this.initial});

  final PickedLocation initial;

  @override
  State<LocationDetailsScreen> createState() => _LocationDetailsScreenState();
}

class _LocationDetailsScreenState extends State<LocationDetailsScreen> {
  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _note;
  late Area _area;
  String? _nameError;
  String? _addressError;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.initial.placeName);
    _address = TextEditingController(text: widget.initial.address);
    _note = TextEditingController(text: widget.initial.locationNote ?? '');
    _area = widget.initial.area;
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _changeArea() async {
    final area = await showAreaSheet(context, _area, widget.initial.location);
    if (!mounted || area == null) return;
    setState(() => _area = area);
  }

  PickedLocation get _edited {
    final note = _note.text.trim();
    return PickedLocation(
      placeName: _name.text.trim(),
      address: _address.text.trim(),
      area: _area,
      locationNote: note.isEmpty ? null : note,
      placeId: widget.initial.placeId,
      location: widget.initial.location,
    );
  }

  bool get _changed {
    final PickedLocation(:placeName, :address, :area, :locationNote) =
        widget.initial;
    return _name.text != placeName ||
        _address.text != address ||
        _area.id != area.id ||
        _note.text != (locationNote ?? '');
  }

  void _use() {
    final location = _edited;
    // The API requires both (sessions.md § POST /sessions).
    if (location.placeName.isEmpty || location.address.isEmpty) {
      setState(() {
        _nameError = location.placeName.isEmpty ? 'Add the venue name' : null;
        _addressError = location.address.isEmpty ? 'Add the address' : null;
      });
      return;
    }
    context.pop((location: location, confirmed: true));
  }

  @override
  Widget build(BuildContext context) {
    final page = Scaffold(
      appBar: const TikumPageHeader(title: 'Location'),
      body: SingleChildScrollView(
        padding: TikumInsets.pageAboveBar,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TikumSpace.lg,
          children: [
            TikumMapPreview(
              center: widget.initial.location,
              onMovePin: () => Navigator.of(context).maybePop(),
            ),
            TikumTextField(
              label: 'Venue name',
              controller: _name,
              errorText: _nameError,
              onChanged: (_) => setState(() => _nameError = null),
            ),
            TikumTextField(
              label: 'Address',
              controller: _address,
              multiline: true,
              errorText: _addressError,
              onChanged: (_) => setState(() => _addressError = null),
            ),
            SessionPickerField(
              label: 'Area',
              value: _area.name,
              subValue: _area.nameWithCity,
              onTap: _changeArea,
            ),
            TikumTextField(
              label: 'Note (optional)',
              hint: 'e.g. Court 3, 2nd floor',
              controller: _note,
              maxLength: 200,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      bottomNavigationBar: TikumActionBar(
        primaryLabel: 'Use this location',
        onPrimary: _use,
      ),
    );
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.pop((location: _edited, confirmed: false));
      },
      child: page,
    );
  }
}
