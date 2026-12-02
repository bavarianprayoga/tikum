import '../clock.dart';

/// A decoded JSON object as the API returns it.
typedef Json = Map<String, Object?>;

Json asJson(Object? value) => value as Json;

List<Json> asJsonList(Object? value) =>
    (value as List<Object?>? ?? const []).map((e) => e as Json).toList();

/// The `items` of an API collection (`{ items, next_cursor }` or, for
/// `GET /sessions`, `{ items, total }`; conventions.md § Collections and
/// pagination). Sample routes still answer bare lists, read with
/// [asJsonList].
List<Json> asItems(Object? value) => asJsonList(asJson(value)['items']);

/// The cursor of the next page of a collection, `null` on the last page.
String? nextCursorOf(Object? value) => asJson(value)['next_cursor'] as String?;

DateTime parseTime(Object? value) => DateTime.parse(value as String);

DateTime? parseTimeOrNull(Object? value) =>
    value == null ? null : DateTime.parse(value as String);

String? timeToJson(DateTime? value) => value == null ? null : jakartaIso(value);

int? intOrNull(Object? value) => (value as num?)?.toInt();

double? doubleOrNull(Object? value) => (value as num?)?.toDouble();
