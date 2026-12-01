import 'json.dart';

/// Row of `areas` (the `center` point is not sent to the app).
class Area {
  const Area({
    required this.id,
    required this.name,
    required this.district,
    required this.city,
  });

  factory Area.fromJson(Json json) => Area(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    district: json['district'] as String,
    city: json['city'] as String,
  );

  /// Stand-in for "no location yet" (a draft). Check [Session.hasLocation].
  static const Area none = Area(id: 0, name: '', district: '', city: '');

  final int id;

  /// Kelurahan, e.g. "Pondok Aren".
  final String name;

  /// Kecamatan.
  final String district;

  /// e.g. "South Tangerang".
  final String city;

  /// "Pondok Aren, South Tangerang".
  String get nameWithCity => '$name, $city';

  Json toJson() => {'id': id, 'name': name, 'district': district, 'city': city};

  @override
  bool operator ==(Object other) => other is Area && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
