import 'area.dart';
import 'json.dart';

/// A point in decimal degrees: `{lat, lng}` (objects.md § Session
/// `location`). A record, so it compares by value (provider family key).
typedef GeoPoint = ({double lat, double lng});

GeoPoint geoPointFromJson(Json json) => (
  lat: (json['lat'] as num).toDouble(),
  lng: (json['lng'] as num).toDouble(),
);

Json geoPointToJson(GeoPoint p) => {'lat': p.lat, 'lng': p.lng};

/// The `lat`/`lng` query parameters of a point.
Map<String, String> geoPointQuery(GeoPoint p) => {
  'lat': p.lat.toStringAsFixed(6),
  'lng': p.lng.toStringAsFixed(6),
};

List<Area> _areas(Object? json) => asJsonList(json).map(Area.fromJson).toList();

/// An item of GET /places/autocomplete (reference-data.md).
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.placeId,
    required this.primaryText,
    this.secondaryText,
  });

  factory PlaceSuggestion.fromJson(Json json) => PlaceSuggestion(
    placeId: json['place_id'] as String,
    primaryText: json['primary_text'] as String,
    secondaryText: json['secondary_text'] as String?,
  );

  final String placeId;

  /// "GOR Bintaro".
  final String primaryText;

  /// "Jl. Bintaro Utama 3A, Pondok Aren, Tangerang Selatan".
  final String? secondaryText;
}

/// GET /places/{place_id}: the venue, its pin and its area.
class PlaceDetails {
  const PlaceDetails({
    required this.placeId,
    required this.name,
    required this.address,
    required this.location,
    this.googleMapsUri,
    this.area,
    this.nearbyAreas = const [],
  });

  factory PlaceDetails.fromJson(Json json) => PlaceDetails(
    placeId: json['place_id'] as String,
    name: json['name'] as String? ?? '',
    address: json['address'] as String? ?? '',
    location: geoPointFromJson(asJson(json['location'])),
    googleMapsUri: json['google_maps_uri'] as String?,
    area: json['area'] == null ? null : Area.fromJson(asJson(json['area'])),
    nearbyAreas: _areas(json['nearby_areas']),
  );

  final String placeId;
  final String name;
  final String address;
  final GeoPoint location;
  final String? googleMapsUri;

  /// The kelurahan the place lies in, or null outside every one: the host
  /// then picks one of [nearbyAreas].
  final Area? area;

  /// The 6 areas nearest [location].
  final List<Area> nearbyAreas;
}

/// GET /places/reverse-geocode: the address and area for a dropped pin.
class PinLookup {
  const PinLookup({this.address, this.area, this.nearbyAreas = const []});

  factory PinLookup.fromJson(Json json) => PinLookup(
    address: json['address'] as String?,
    area: json['area'] == null ? null : Area.fromJson(asJson(json['area'])),
    nearbyAreas: _areas(json['nearby_areas']),
  );

  /// Null where there is no address (e.g. a pin at sea).
  final String? address;

  /// The kelurahan the pin lies in, or null outside every one.
  final Area? area;
  final List<Area> nearbyAreas;
}
