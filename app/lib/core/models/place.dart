import 'area.dart';
import 'json.dart';

/// A venue for the location picker.
///
/// In the real app places come from Google Places on the device; the sample
/// backend answers GET /places so the picker works offline.
class Place {
  const Place({
    required this.name,
    required this.address,
    required this.area,
    this.secondaryText,
  });

  factory Place.fromJson(Json json) => Place(
    name: json['name'] as String,
    address: json['address'] as String? ?? '',
    area: Area.fromJson(asJson(json['area'])),
    secondaryText: json['secondary_text'] as String?,
  );

  /// "Leo Sport Hall Futsal & Badminton".
  final String name;

  /// Full address, stored in `sessions.address`.
  final String address;

  /// Nearest area, stored in `sessions.area_id`.
  final Area area;

  /// Shorter address line for search results (Google's `secondary_text`),
  /// e.g. "Jl. Raya Kby. Lama No.182, Cipulir, Kota Jakarta Selatan".
  final String? secondaryText;

  /// Search result subtitle: [secondaryText] or the full [address].
  String get subtitle => secondaryText ?? address;

  Json toJson() => {
    'name': name,
    'address': address,
    'area': area.toJson(),
    'secondary_text': secondaryText,
  };
}
