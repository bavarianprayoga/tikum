import '../clock.dart';

/// A decoded JSON object as the API returns it.
typedef Json = Map<String, Object?>;

Json asJson(Object? value) => value as Json;

List<Json> asJsonList(Object? value) =>
    (value as List<Object?>? ?? const []).map((e) => e as Json).toList();

DateTime parseTime(Object? value) => DateTime.parse(value as String);

DateTime? parseTimeOrNull(Object? value) =>
    value == null ? null : DateTime.parse(value as String);

String? timeToJson(DateTime? value) => value == null ? null : jakartaIso(value);

int? intOrNull(Object? value) => (value as num?)?.toInt();

double? doubleOrNull(Object? value) => (value as num?)?.toDouble();
