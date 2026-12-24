/// Display helpers. Every time is shown in Asia/Jakarta (UTC+7), whatever the
/// device time zone is, and money is integer rupiah.
library;

import 'clock.dart';
import 'config.dart';
import 'models/session.dart';

/// The invite link of [session]; the id keeps it unique and stable when
/// the session is renamed. Against the API it's on the API's own host, which
/// serves the page behind it (architecture.md § Invite links and deep links).
String inviteLink(Session session) => '$_inviteOrigin/s/${session.id}';

/// The link to a person's profile, on the same host as [inviteLink].
String profileLink(String userId) => '$_inviteOrigin/u/$userId';

String get _inviteOrigin => Env.live ? Env.apiUrl : 'https://tikum.app';

/// The session id in an [inviteLink], or null when [uri] is any other
/// address (another host or port, or another path).
String? inviteLinkSessionId(Uri uri) => _linkId(uri, 's');

/// The user id in a [profileLink], or null when [uri] is any other address.
String? profileLinkUserId(Uri uri) => _linkId(uri, 'u');

/// The id in `<origin>/<kind>/<id>`.
String? _linkId(Uri uri, String kind) {
  final origin = Uri.parse(_inviteOrigin);
  if (uri.scheme != origin.scheme ||
      uri.host.toLowerCase() != origin.host.toLowerCase() ||
      uri.port != origin.port) {
    return null;
  }
  List<String> parts(Uri u) => [
    for (final s in u.pathSegments)
      if (s.isNotEmpty) s,
  ];
  final base = parts(origin);
  final path = parts(uri);
  if (path.length != base.length + 2 || path[base.length] != kind) return null;
  for (var i = 0; i < base.length; i++) {
    if (path[i] != base[i]) return null;
  }
  return path.last;
}

const List<String> _weekdays = [
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];
const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _two(int v) => v.toString().padLeft(2, '0');

// ---------------------------------------------------------------- money

/// 50000 -> "Rp50k", 62500 -> "Rp62.5k", 71429 -> "Rp71.5k",
/// 1250000 -> "Rp1.3jt", 0 -> "Rp0", 500 -> "Rp500". Thousands and millions
/// keep one decimal, rounded up to the next 100 or 100,000, so a share never
/// shows less than it is; notifications write amounts the same way
/// (notifications.md § Content templates).
String formatRupiahShort(int amount) => 'Rp${_shortNumber(amount)}';

String _shortNumber(int amount) {
  final sign = amount < 0 ? '-' : '';
  final a = amount.abs();
  if (a < 1000) return '$sign$a';
  final hundreds = (a + 99) ~/ 100;
  if (hundreds < 10000) return '$sign${_tenths(hundreds)}k';
  return '$sign${_tenths((a + 99999) ~/ 100000)}jt';
}

/// 625 -> "62.5", 500 -> "50".
String _tenths(int tenths) =>
    tenths % 10 == 0 ? '${tenths ~/ 10}' : '${tenths ~/ 10}.${tenths % 10}';

/// `⌈fee / divisor⌉`, as the API rounds shares (objects.md § Session).
int _share(int fee, int divisor) =>
    divisor <= 0 ? fee : (fee + divisor - 1) ~/ divisor;

/// Per-person range for a split-total fee: `fee_per_person` min .. max
/// from the API, else fee / max .. fee / min. Returns (low, high) in rupiah.
(int, int) splitRange(Session s) {
  final api = s.feePerPerson;
  if (api != null) return (api.min, api.max);
  final low = s.maxParticipants > 0
      ? _share(s.feeAmount, s.maxParticipants)
      : 0;
  final high = s.minParticipants > 0
      ? _share(s.feeAmount, s.minParticipants)
      : low;
  return (low, high);
}

/// Fee without the "/ person" tail: "Free", "Rp40k", "Rp50k–100k".
String feeShort(Session s) {
  switch (s.feeType) {
    case 'free':
      return 'Free';
    case 'split_total':
      final (low, high) = splitRange(s);
      if (low == high) return formatRupiahShort(low);
      return '${formatRupiahShort(low)}–${_shortNumber(high)}';
    default:
      return formatRupiahShort(s.feeAmount);
  }
}

/// "Free", "Rp40k / person", "Rp50k–100k / person".
String feeLine(Session s) => s.isFree ? 'Free' : '${feeShort(s)} / person';

/// What each person pays now for a split-total fee: `fee_per_person.current`
/// from the API, or with [joinedCount] (e.g. after one leaves)
/// ⌈fee_amount / max(joined + reserved, min_participants)⌉.
int currentSplitShare(Session s, {int? joinedCount}) {
  final api = s.feePerPerson;
  if (joinedCount == null && api != null) return api.current;
  final taken = (joinedCount ?? s.joinedCount) + s.reservedSlots;
  final divisor = taken > s.minParticipants ? taken : s.minParticipants;
  return _share(s.feeAmount, divisor);
}

/// Amount the user pays now: 0, the per-person fee or the current split share.
int currentFeePerPerson(Session s) => switch (s.feeType) {
  'free' => 0,
  'split_total' => currentSplitShare(s),
  _ => s.feeAmount,
};

/// FeeSummary label: "Split the total", else "Fee" (the amount already says
/// "/ person").
String feeSummaryLabel(Session s) =>
    s.feeType == 'split_total' ? 'Split the total' : 'Fee';

/// FeeSummary amount: "Rp62.5k / person", "Rp25k / person", "Free".
String feeSummaryAmount(Session s) =>
    s.isFree ? 'Free' : '${formatRupiahShort(currentFeePerPerson(s))} / person';

/// FeeSummary detail: "Rp50k–100k for 5–10 people" /
/// "Everyone pays the same" / "No fee for this session" /
/// "The session didn't take place" (cancelled or rescheduled).
String feeSummaryDetail(Session s) {
  if (s.isInactive) return "The session didn't take place";
  return switch (s.feeType) {
    'split_total' =>
      '${feeShort(s)} for ${s.minParticipants}–${s.maxParticipants} people',
    'per_person' => 'Everyone pays the same',
    _ => 'No fee for this session',
  };
}

/// Join button text: "Join for free", "Join for Rp25k".
String joinButtonLabel(Session s) =>
    s.isFree ? 'Join for free' : 'Join for ${feeShort(s)}';

// ---------------------------------------------------------------- dates

/// The Asia/Jakarta calendar day of [time], as a UTC midnight [DateTime].
DateTime jakartaDay(DateTime time) {
  final j = toJakarta(time);
  return DateTime.utc(j.year, j.month, j.day);
}

/// Whole days from today (Jakarta) to [time]'s day: 0 today, 1 tomorrow,
/// -1 yesterday.
int daysFromToday(DateTime time, {DateTime? now}) {
  final today = jakartaDay(now ?? tikumNow());
  return jakartaDay(time).difference(today).inDays;
}

bool isToday(DateTime time) => daysFromToday(time) == 0;

/// "19:00".
String timeLabel(DateTime time) {
  final j = toJakarta(time);
  return '${_two(j.hour)}:${_two(j.minute)}';
}

/// "Sat 15 Nov".
String dayLabel(DateTime time) {
  final j = toJakarta(time);
  return '${_weekdays[j.weekday - 1]} ${j.day} ${_months[j.month - 1]}';
}

/// "Nov 2026": a month header over past sessions.
String monthLabel(DateTime time) {
  final j = toJakarta(time);
  return '${_months[j.month - 1]} ${j.year}';
}

/// "15 Nov".
String shortDateLabel(DateTime time) {
  final j = toJakarta(time);
  return '${j.day} ${_months[j.month - 1]}';
}

/// Ticket stub: "Sat 15 Nov · 19:00".
String ticketWhenLabel(DateTime time) =>
    '${dayLabel(time)} · ${timeLabel(time)}';

/// Card stub: "15 Nov, 16:00".
String cardWhenLabel(DateTime time) =>
    '${shortDateLabel(time)}, ${timeLabel(time)}';

/// "Sat 15 Nov, 18:00" (deadlines, "Was Thu 20 Nov, 20:00").
String dayTimeLabel(DateTime time) => '${dayLabel(time)}, ${timeLabel(time)}';

/// "19:00–21:00".
String timeRangeLabel(DateTime start, DateTime end) =>
    '${timeLabel(start)}–${timeLabel(end)}';

/// "Sat 15 Nov, 19:00–21:00", or both days when it ends on another day:
/// "Sat 15 Nov, 23:00 – Sun 16 Nov, 01:00".
String dateRangeLabel(DateTime start, DateTime end) =>
    isSameJakartaDay(start, end)
    ? '${dayLabel(start)}, ${timeRangeLabel(start, end)}'
    : '${dayTimeLabel(start)} – ${dayTimeLabel(end)}';

/// "Sat 15 Nov, 19:00–21:00" for a session.
String sessionRangeLabel(Session s) => dateRangeLabel(s.startTime, s.endTime);

/// DateHeader title: "Today", "Tomorrow", "Yesterday", else "Sun 16 Nov".
String relativeDayTitle(DateTime time, {DateTime? now}) {
  switch (daysFromToday(time, now: now)) {
    case 0:
      return 'Today';
    case 1:
      return 'Tomorrow';
    case -1:
      return 'Yesterday';
    default:
      return dayLabel(time);
  }
}

/// DateHeader date beside the title: "Fri 14 Nov" for Today / Tomorrow /
/// Yesterday, null otherwise (the title already is the date).
String? relativeDaySubtitle(DateTime time, {DateTime? now}) {
  final d = daysFromToday(time, now: now);
  return (d >= -1 && d <= 1) ? dayLabel(time) : null;
}

/// "Today, Fri 14 Nov" / "Tomorrow, Sat 15 Nov" / "Sun 16 Nov".
String relativeDayLabel(DateTime time, {DateTime? now}) {
  final sub = relativeDaySubtitle(time, now: now);
  final title = relativeDayTitle(time, now: now);
  return sub == null ? title : '$title, $sub';
}

/// Query value for `date`: "2025-11-15".
String dateParam(DateTime time) {
  final j = toJakarta(time);
  return '${j.year.toString().padLeft(4, '0')}-${_two(j.month)}-${_two(j.day)}';
}

/// "Good morning, Alvin" (05:00–10:59), "Good afternoon, Alvin"
/// (11:00–17:59), "Good evening, Alvin" (otherwise), from [tikumNow].
/// Afternoon starts at 11:00, when Indonesian moves from "pagi" to "siang".
String greeting(String name, {DateTime? now}) {
  final hour = toJakarta(now ?? tikumNow()).hour;
  final part = (hour >= 5 && hour < 11)
      ? 'morning'
      : (hour >= 11 && hour < 18)
      ? 'afternoon'
      : 'evening';
  return 'Good $part, $name';
}

// ---------------------------------------------------------------- other

/// "3.2 km" (one decimal; "0.8 km").
String distanceLabel(double km) => '${km.toStringAsFixed(1)} km';

/// The place as an address: "GOR Bintaro, Pondok Aren".
String sessionPlaceLabel(Session s) => '${s.placeName}, ${s.area.district}';

/// Slot counts for the ticket, including reserved spots when present.
List<String> slotFacts(Session s) => [
  '${s.takenCount}/${s.maxParticipants} spots taken',
  if (s.reservedSlots > 0) 'incl. ${s.reservedSlots} reserved',
  'min ${s.minParticipants}',
];

/// "Hosted by Raka" / "Hosted by you".
String hostedByLabel(Session s) =>
    s.isHost ? 'Hosted by you' : 'Hosted by ${s.host.firstName}';

/// "Attended 18 of 18, hosted 6" (null when the counts were not sent).
String? hostStatsLabel(Session s) {
  final h = s.host;
  if (h.attendedCount == null || h.recordedCount == null) return null;
  final hosted = h.hostedCount == null ? '' : ', hosted ${h.hostedCount}';
  return 'Attended ${h.attendedCount} of ${h.recordedCount}$hosted';
}

/// `cancel_reason` in words: the reserved values `under_minimum` (system
/// cancellation), `account_deleted` and `removed` (Tikum removed it, or its
/// host was suspended or banned; objects.md § Session), else the host's own
/// text. Null when there is none.
String? cancelReasonLabel(Session s) => switch (s.cancelReason) {
  null || '' => null,
  'under_minimum' => 'Too few people joined',
  'account_deleted' => 'The host deleted their account',
  'removed' => 'Removed by Tikum',
  final reason => reason,
};

/// Shows the reason as written, including any punctuation.
String reasonLine(String reason) => 'Reason: $reason';

/// A rescheduled session's line: "Replaced by a new session" when the new
/// one keeps the start time, else "Rescheduled to Sun 16 Nov"
/// (app-structure.md § Rescheduled or replaced).
String rescheduledLabel(Session s) {
  if (s.isReplaced) return 'Replaced by a new session';
  final to = s.rescheduledTo;
  return to == null
      ? 'Rescheduled'
      : 'Rescheduled to ${dayLabel(to.startTime)}';
}

/// Avatar initials: "Alvin Wijaya" -> "AW"; one word -> first letter plus the
/// next consonant, as in the Figma avatars ("Raka" -> "RK", "Lina" -> "LN").
String initialsOf(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length > 1) return (parts[0][0] + parts[1][0]).toUpperCase();
  final word = parts.first;
  final consonant = RegExp(
    r'[^aeiou\W\d_]',
    caseSensitive: false,
  ).firstMatch(word.substring(1));
  return (word[0] + (consonant?.group(0) ?? (word.length > 1 ? word[1] : '')))
      .toUpperCase();
}

/// DraftRow meta: "Sports · Thu 20 Nov, 20:00 · Edited Thu 13 Nov", or
/// "Sat 15 Nov, 19:00 · Edited Fri 14 Nov" for a draft without a category
/// (and without the time when the draft has none).
List<String> draftMetaFacts(Session s) => [
  if (s.hasCategory) s.categoryLabel,
  if (s.hasTime) dayTimeLabel(s.startTime),
  if (s.updatedAt != null) 'Edited ${dayLabel(s.updatedAt!)}',
];

/// "a", "a and b", "a, b and c".
String _joinAnd(List<String> parts) => parts.length <= 1
    ? parts.join()
    : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';

/// What a replacement changed, from `replacement_changes` ([changes]) and
/// the new session's values ([replacement], null while it loads):
/// "Dimas changed the venue to GOR Cilandak" (app-structure.md §
/// Rescheduled or replaced).
String replacementNote(
  String host,
  List<String>? changes,
  Session? replacement,
) {
  final fields = changes ?? const <String>[];
  bool any(List<String> names) => names.any(fields.contains);
  final s = replacement;
  final parts = <String>[
    if (any(const ['category_id', 'custom_category']))
      s == null ? 'the category' : 'the category to ${s.categoryLabel}',
    if (any(const ['start_time', 'end_time']))
      s == null || !s.hasTime
          ? 'the time'
          : 'the time to ${dateRangeLabel(s.startTime, s.endTime)}',
    if (any(const ['place_id', 'place_name', 'address', 'location', 'area_id']))
      s == null || s.placeName.isEmpty
          ? 'the venue'
          : 'the venue to ${s.placeName}',
    if (any(const ['fee_type', 'fee_amount']))
      s == null ? 'the fee' : 'the fee to ${feeLine(s)}',
    if (any(const ['min_participants', 'max_participants', 'reserved_slots']))
      'the number of spots',
    if (any(const ['privacy'])) 'who can join',
  ];
  if (parts.isEmpty) return '$host changed the details of this session';
  return '$host changed ${_joinAnd(parts)}';
}

// ---------------------------------------------------------------- chat

/// Inbox / request time: "now", "5m", "1h", "1d" (whole units, rounded
/// down), then "8 Nov" from a week ago (and for times after now).
String chatAgoLabel(DateTime time, {DateTime? now}) {
  final diff = (now ?? tikumNow()).difference(time);
  if (diff.isNegative) return shortDateLabel(time);
  if (diff.inMinutes < 1) return 'now';
  if (diff.inHours < 1) return '${diff.inMinutes}m';
  if (diff.inDays < 1) return '${diff.inHours}h';
  if (diff.inDays < 7) return '${diff.inDays}d';
  return shortDateLabel(time);
}

/// ChatDay label: "Today", "Yesterday", else "Wed 19 Nov".
String chatDayLabel(DateTime time, {DateTime? now}) {
  switch (daysFromToday(time, now: now)) {
    case 0:
      return 'Today';
    case -1:
      return 'Yesterday';
    default:
      return dayLabel(time);
  }
}

/// Both times fall on the same Asia/Jakarta day (ChatDay grouping).
bool isSameJakartaDay(DateTime a, DateTime b) => jakartaDay(a) == jakartaDay(b);

/// Media viewer subtitle: "Today, 14:02", "Yesterday, 20:14",
/// "Wed 19 Nov, 19:10".
String chatMediaTimeLabel(DateTime time, {DateTime? now}) =>
    '${chatDayLabel(time, now: now)}, ${timeLabel(time)}';

/// A direct chat's header status from `other_last_seen_at` (me.md § Last
/// seen): "online" under 2 minutes ago (or after now), "last seen today at
/// 08:15", "last seen yesterday at 21:03", "last seen 9 Dec", "last seen 9
/// Dec 2024" in another year. Null when [at] is null (hidden or unknown).
String? lastSeenLabel(DateTime? at, {DateTime? now}) {
  if (at == null) return null;
  final current = now ?? tikumNow();
  if (current.difference(at) < const Duration(minutes: 2)) return 'online';
  switch (daysFromToday(at, now: current)) {
    case 0:
      return 'last seen today at ${timeLabel(at)}';
    case -1:
      return 'last seen yesterday at ${timeLabel(at)}';
  }
  final sameYear = toJakarta(at).year == toJakarta(current).year;
  return sameYear
      ? 'last seen ${shortDateLabel(at)}'
      : 'last seen ${shortDateLabel(at)} ${toJakarta(at).year}';
}

/// Video length: 12 -> "0:12", 75 -> "1:15".
String durationLabel(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  return '${s ~/ 60}:${_two(s % 60)}';
}

// ---------------------------------------------------------------- milestone 5

/// Notification time: "now", "12m ago", "5h ago", "1d ago", "1w ago"
/// (whole units, rounded down); times after now show "now".
String notificationAgoLabel(DateTime time, {DateTime? now}) {
  final diff = (now ?? tikumNow()).difference(time);
  if (diff.inMinutes < 1) return 'now';
  if (diff.inHours < 1) return '${diff.inMinutes}m ago';
  if (diff.inDays < 1) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${diff.inDays ~/ 7}w ago';
}

/// Sent friend request time: "Sent just now", "Sent 12m ago",
/// "Sent 2d ago", "Sent 3w ago" ([notificationAgoLabel] after "Sent").
String sentAgoLabel(DateTime time, {DateTime? now}) {
  final ago = notificationAgoLabel(time, now: now);
  return ago == 'now' ? 'Sent just now' : 'Sent $ago';
}

/// "1 mutual friend", "2 mutual friends", or null for none.
String? mutualFriendsLabel(int count) {
  if (count <= 0) return null;
  return '$count mutual ${count == 1 ? 'friend' : 'friends'}';
}

/// "Blocked on 2 Nov".
String blockedOnLabel(DateTime time) => 'Blocked on ${shortDateLabel(time)}';

/// Text scale for a text size (Settings > Text size): small 0.9, default
/// 1.0, large 1.15, extra_large 1.3.
double textScaleFor(String textSize) => switch (textSize) {
  'small' => 0.9,
  'large' => 1.15,
  'extra_large' => 1.3,
  _ => 1.0,
};

/// Settings value for a text size: "Small", "Default", "Large",
/// "Extra large".
String textSizeLabel(String textSize) => switch (textSize) {
  'small' => 'Small',
  'large' => 'Large',
  'extra_large' => 'Extra large',
  _ => 'Default',
};
