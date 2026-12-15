import 'json.dart';

/// Row of `areas`, one per kelurahan (objects.md § Area; the `center` point
/// is not sent to the app).
class Area {
  const Area({
    required this.id,
    required this.name,
    required this.district,
    required this.city,
    this.districtCode = '',
  });

  factory Area.fromJson(Json json) => Area(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    district: json['district'] as String,
    districtCode: json['district_code'] as String? ?? '',
    city: json['city_label'] as String,
  );

  /// Stand-in for "no location yet" (a draft). Check [Session.hasLocation].
  static const Area none = Area(id: 0, name: '', district: '', city: '');

  final int id;

  /// Kelurahan, e.g. "Pondok Karya".
  final String name;

  /// Kecamatan, e.g. "Pondok Aren".
  final String district;

  /// Kemendagri kecamatan code, e.g. "36.74.03" ([District.code]).
  final String districtCode;

  /// English city label (`city_label`), e.g. "South Tangerang".
  final String city;

  /// "Pondok Aren, South Tangerang": the kecamatan, as sessions show places
  /// (app-structure.md § Places).
  String get nameWithCity => '$district, $city';

  Json toJson() => {
    'id': id,
    'name': name,
    'district': district,
    'district_code': districtCode,
    'city_label': city,
  };

  @override
  bool operator ==(Object other) => other is Area && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Row of `districts`, one per kecamatan (objects.md § District): the level
/// of the Home area and the Discover Area filter.
class District {
  const District({required this.code, required this.name, required this.city});

  factory District.fromJson(Json json) => District(
    code: json['code'] as String,
    name: json['name'] as String,
    city: json['city_label'] as String,
  );

  /// Kemendagri kecamatan code, e.g. "36.74.03".
  final String code;

  /// Kecamatan, e.g. "Pondok Aren".
  final String name;

  /// English city label (`city_label`), e.g. "South Tangerang".
  final String city;

  /// "Pondok Aren, South Tangerang".
  String get nameWithCity => '$name, $city';

  Json toJson() => {'code': code, 'name': name, 'city_label': city};

  @override
  bool operator ==(Object other) => other is District && other.code == code;

  @override
  int get hashCode => code.hashCode;
}
