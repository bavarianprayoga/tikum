/// Sample clock for milestone 2.
///
/// The sample data is written around one fixed moment: Friday 14 November
/// 2025, 19:30 in Asia/Jakarta (the Figma calendar shows "Today, Fri 14 Nov").
/// Every "now" in the data layer and the screens must come from [tikumNow].
library;

/// 2025-11-14 19:30 Asia/Jakarta (UTC+7) = 12:30 UTC.
final DateTime _sampleNow = DateTime.utc(2025, 11, 14, 12, 30);

/// Tests may set this to move the clock. Leave null in the app.
DateTime? debugTikumNowOverride;

/// The current moment (UTC [DateTime]).
DateTime tikumNow() => debugTikumNowOverride ?? _sampleNow;

/// Asia/Jakarta has no daylight saving time: always UTC+7.
const Duration jakartaOffset = Duration(hours: 7);

/// Returns a UTC [DateTime] whose fields (year, month, day, hour, ...) are the
/// wall-clock time in Asia/Jakarta, whatever the device time zone is.
DateTime toJakarta(DateTime time) => time.toUtc().add(jakartaOffset);

/// ISO 8601 text with the "+07:00" offset, e.g. "2025-11-15T19:00:00+07:00".
String jakartaIso(DateTime time) {
  final j = toJakarta(time);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${j.year.toString().padLeft(4, '0')}-${two(j.month)}-${two(j.day)}'
      'T${two(j.hour)}:${two(j.minute)}:${two(j.second)}+07:00';
}
