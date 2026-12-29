import '../clock.dart';
import 'area.dart';
import 'category.dart';
import 'invitation.dart';
import 'json.dart';
import 'place.dart';
import 'profile_summary.dart';
import 'session_summary.dart' show attendanceOpen, attendanceWindow;

/// A link to another session in a reschedule chain: {id, start_time}.
class SessionLink {
  const SessionLink({required this.id, required this.startTime});

  factory SessionLink.fromJson(Json json) => SessionLink(
    id: json['id'] as String,
    startTime: parseTime(json['start_time']),
  );

  final String id;
  final DateTime startTime;

  Json toJson() => {'id': id, 'start_time': timeToJson(startTime)};
}

/// Why POST /sessions/{id}/join would refuse me (objects.md § Session,
/// `join_error`).
enum JoinError {
  notJoinable('SESSION_NOT_JOINABLE'),
  deadlinePassed('DEADLINE_PASSED'),
  friendsOnly('NOT_FRIEND_OF_HOST'),
  rejected('REQUEST_REJECTED'),
  full('SESSION_FULL');

  const JoinError(this.code);

  static JoinError? fromJson(Object? code) =>
      values.where((error) => error.code == code).firstOrNull;

  final String code;
}

/// `fee_per_person` of a Session: what one participant pays, in rupiah.
/// For `split_total`: [min] with the maximum participants, [max] with the
/// minimum, [current] with the people joined now (objects.md § Session).
class FeePerPerson {
  const FeePerPerson({
    required this.min,
    required this.max,
    required this.current,
  });

  factory FeePerPerson.fromJson(Json json) => FeePerPerson(
    min: (json['min'] as num).toInt(),
    max: (json['max'] as num).toInt(),
    current: (json['current'] as num).toInt(),
  );

  final int min;
  final int max;
  final int current;

  Json toJson() => {'min': min, 'max': max, 'current': current};
}

/// The API's Session (objects.md § Session): the `sessions` row with
/// embedded host, category and area, plus the computed fields.
class Session {
  const Session({
    required this.id,
    required this.host,
    required this.category,
    required this.area,
    required this.name,
    required this.description,
    required this.startTime,
    required this.endTime,
    required this.placeName,
    required this.address,
    required this.feeType,
    required this.feeAmount,
    required this.minParticipants,
    required this.maxParticipants,
    required this.privacy,
    required this.confirmationDeadline,
    required this.status,
    required this.createdAt,
    this.customCategory,
    this.coverPhotoPath,
    this.coverPhotoUrl,
    this.locationNote,
    this.placeId,
    this.location,
    this.chatRoomId,
    this.reservedSlots = 0,
    this.autoCancel = false,
    this.cancelReason,
    this.rescheduledFromId,
    this.updatedAt,
    this.distanceKm,
    this.joinedCount = 0,
    this.availableSlots,
    this.feePerPerson,
    this.myParticipationStatus,
    this.joinError,
    this.isHost = false,
    this.friendsGoing = const [],
    this.friendsGoingCount = 0,
    this.participantsPreview = const [],
    this.myInvitation,
    this.rescheduledTo,
    this.rescheduledFrom,
    this.replacementChanges,
    this.sampleNow,
  });

  factory Session.fromJson(Json json) => Session(
    id: json['id'] as String,
    host: SessionHost.fromJson(asJson(json['host'])),
    category: json['category'] == null
        ? Category.none
        : Category.fromJson(asJson(json['category'])),
    customCategory: json['custom_category'] as String?,
    area: json['area'] == null
        ? Area.none
        : Area.fromJson(asJson(json['area'])),
    name: json['name'] as String? ?? '',
    description: json['description'] as String? ?? '',
    coverPhotoPath: json['cover_photo_path'] as String?,
    coverPhotoUrl: json['cover_photo_url'] as String?,
    startTime: _timeOrNone(json['start_time']),
    endTime: _timeOrNone(json['end_time']),
    placeName: json['place_name'] as String? ?? '',
    address: json['address'] as String? ?? '',
    locationNote: json['location_note'] as String?,
    placeId: json['place_id'] as String?,
    location: json['location'] == null
        ? null
        : geoPointFromJson(asJson(json['location'])),
    chatRoomId: json['chat_room_id'] as String?,
    // A draft may be saved before these are chosen.
    feeType: json['fee_type'] as String? ?? 'free',
    feeAmount: intOrNull(json['fee_amount']) ?? 0,
    minParticipants: intOrNull(json['min_participants']) ?? 0,
    maxParticipants: intOrNull(json['max_participants']) ?? 0,
    reservedSlots: intOrNull(json['reserved_slots']) ?? 0,
    privacy: json['privacy'] as String? ?? 'open',
    autoCancel: json['auto_cancel'] as bool? ?? false,
    confirmationDeadline: _timeOrNone(json['confirmation_deadline']),
    status: json['status'] as String,
    cancelReason: json['cancel_reason'] as String?,
    rescheduledFromId: json['rescheduled_from_id'] as String?,
    createdAt: parseTime(json['created_at']),
    updatedAt: parseTimeOrNull(json['updated_at']),
    distanceKm: doubleOrNull(json['distance_km']),
    joinedCount: intOrNull(json['joined_count']) ?? 0,
    availableSlots: intOrNull(json['available_slots']),
    feePerPerson: json['fee_per_person'] == null
        ? null
        : FeePerPerson.fromJson(asJson(json['fee_per_person'])),
    myParticipationStatus: json['my_participation_status'] as String?,
    joinError: JoinError.fromJson(json['join_error']),
    isHost: json['is_host'] as bool? ?? false,
    friendsGoing: asJsonList(json['friends_going'])
        .map(ProfileSummary.fromJson)
        .toList(),
    friendsGoingCount: intOrNull(json['friends_going_count']) ?? 0,
    participantsPreview: asJsonList(json['participants_preview'])
        .map(ProfileSummary.fromJson)
        .toList(),
    myInvitation: json['my_invitation'] == null
        ? null
        : Invitation.fromJson(asJson(json['my_invitation'])),
    rescheduledTo: json['rescheduled_to'] == null
        ? null
        : SessionLink.fromJson(asJson(json['rescheduled_to'])),
    rescheduledFrom: json['rescheduled_from'] == null
        ? null
        : SessionLink.fromJson(asJson(json['rescheduled_from'])),
    replacementChanges: (json['replacement_changes'] as List<Object?>?)
        ?.map((e) => e as String)
        .toList(),
    sampleNow: parseTimeOrNull(json['sample_now']),
  );

  /// Stand-in for "no time yet": a draft saved before its times were
  /// chosen, or whose start has passed (the API then sends `null`). Check
  /// [hasTime].
  static final DateTime noTime = DateTime.fromMillisecondsSinceEpoch(
    0,
    isUtc: true,
  );

  static DateTime _timeOrNone(Object? value) =>
      value == null ? noTime : parseTime(value);

  // Stored fields.
  final String id;
  final SessionHost host;
  final Category category;

  /// Set when the category is "Others", e.g. "Volunteering".
  final String? customCategory;
  final Area area;
  final String name;
  final String description;

  /// Path in the `session-covers` bucket (not displayable; see
  /// [coverImage]).
  final String? coverPhotoPath;

  /// Public URL of the cover, or an asset path on sample data; null without
  /// a cover.
  final String? coverPhotoUrl;

  /// [noTime] on a draft without times ([hasTime]).
  final DateTime startTime;
  final DateTime endTime;
  final String placeName;
  final String address;
  final String? locationNote;

  /// Google place id; null for a dropped pin.
  final String? placeId;

  /// The pin; null on a draft without a location.
  final GeoPoint? location;

  /// The session chat, when the caller is the host or joined.
  final String? chatRoomId;

  /// `free`, `per_person` or `split_total`.
  final String feeType;

  /// Rupiah: per person for `per_person`, total for `split_total`.
  final int feeAmount;

  /// 0 on a draft without a minimum (the API sends `null`).
  final int minParticipants;

  /// 0 on a draft without a maximum (the API sends `null`).
  final int maxParticipants;

  /// Spots held for people outside the app.
  final int reservedSlots;

  /// `open`, `request` or `friend_only`.
  final String privacy;
  final bool autoCancel;
  final DateTime confirmationDeadline;

  /// `draft`, `open`, `confirmed`, `cancelled`, `rescheduled` or `finished`.
  final String status;
  final String? cancelReason;
  final String? rescheduledFromId;
  final DateTime createdAt;

  /// Last change ("Edited Thu 13 Nov" on a draft).
  final DateTime? updatedAt;

  // Computed fields.
  final double? distanceKm;

  /// Participations with status `joined` (host included, reserved slots
  /// not included; see [takenCount]).
  final int joinedCount;

  /// `max(0, max − joined − reserved)`; null for a draft without a maximum.
  final int? availableSlots;

  /// The per-person price from the API; null for a draft without a fee.
  final FeePerPerson? feePerPerson;

  /// `pending`, `joined`, `left`, `rejected`, `expired` or null.
  final String? myParticipationStatus;

  /// Why I can't join; null when I can, and once I joined or asked.
  final JoinError? joinError;
  final bool isHost;

  /// Up to 3 friends who joined (the host included), by join time.
  final List<ProfileSummary> friendsGoing;

  /// All friends who joined; [friendsGoing] holds up to 3 of them.
  final int friendsGoingCount;

  /// Up to 6 joined people; the current user first when joined.
  final List<ProfileSummary> participantsPreview;
  final Invitation? myInvitation;
  final SessionLink? rescheduledTo;
  final SessionLink? rescheduledFrom;

  /// The fields that differ from the replacement ([rescheduledTo]) or, for
  /// a replacement, from the session it replaced, named as in the
  /// POST /sessions body (`place_name`, `fee_amount`, ...). Null without a
  /// reschedule link.
  final List<String>? replacementChanges;

  /// Sample-only: the "now" of a Figma state variant (e.g. the after-deadline
  /// frame). Null for normal sessions, which use [tikumNow].
  final DateTime? sampleNow;

  // Convenience getters.

  /// The moment the getters below compare against.
  DateTime get now => sampleNow ?? tikumNow();

  bool get isDraft => status == 'draft';

  /// False for a draft saved before a category was chosen ([category] is
  /// then [Category.none]).
  bool get hasCategory => category.id != Category.none.id;

  /// False for a draft saved before a location was chosen ([area] is then
  /// [Area.none] and [placeName] is empty).
  bool get hasLocation => area.id != Area.none.id && placeName.isNotEmpty;

  /// False for a draft without a start time (none chosen yet, or it has
  /// passed): [startTime], [endTime] and [confirmationDeadline] are then
  /// [noTime].
  bool get hasTime => !startTime.isAtSameMomentAs(noTime);

  /// [name], or "Untitled session" for a draft without a name.
  String get displayName => name.trim().isEmpty ? 'Untitled session' : name;

  bool get isFree => feeType == 'free';
  bool get isPerPerson => feeType == 'per_person';
  bool get isSplitTotal => feeType == 'split_total';

  bool get isOpenPrivacy => privacy == 'open';
  bool get isRequestPrivacy => privacy == 'request';
  bool get isFriendOnly => privacy == 'friend_only';

  bool get isCancelled => status == 'cancelled';
  bool get isRescheduled => status == 'rescheduled';
  bool get isConfirmed => status == 'confirmed';

  /// Old session replaced by a new one at the same start time (the host
  /// changed the venue, fee, ...). A new start time is "rescheduled"
  /// (app-structure.md § Rescheduled or replaced).
  bool get isReplaced {
    final to = rescheduledTo;
    return isRescheduled &&
        to != null &&
        to.startTime.isAtSameMomentAs(startTime);
  }

  /// New session that replaces an earlier one at the same start time.
  bool get isReplacement {
    final from = rescheduledFrom;
    return from != null && from.startTime.isAtSameMomentAs(startTime);
  }

  /// Cancelled or rescheduled: the session will not take place.
  bool get isInactive => isCancelled || isRescheduled;

  bool get isOngoing =>
      !isInactive &&
      status != 'finished' &&
      !now.isBefore(startTime) &&
      now.isBefore(endTime);

  bool get isEnded =>
      status == 'finished' || (!isInactive && !now.isBefore(endTime));

  bool get isUpcoming =>
      !isInactive && status != 'finished' && now.isBefore(startTime);

  bool get isPastDeadline => !now.isBefore(confirmationDeadline);

  /// People can still join: until the confirmation deadline, unless it was
  /// cancelled or moved. Only then can the host invite and answer requests
  /// (participation.md).
  bool get takesPeople => isUpcoming && !isPastDeadline;

  /// The host can mark attendance now ([attendanceOpen]).
  bool get isAttendanceOpen =>
      attendanceOpen(status: status, start: startTime, end: endTime, now: now);

  /// The last moment the host can mark attendance.
  DateTime get attendanceClosesAt => endTime.add(attendanceWindow);

  /// Joined participants plus reserved spots: the number shown as "7/20".
  int get takenCount => joinedCount + reservedSlots;

  int get spotsLeft {
    final left = maxParticipants - takenCount;
    return left < 0 ? 0 : left;
  }

  bool get isFull => takenCount >= maxParticipants;

  bool get isJoined => myParticipationStatus == 'joined';
  bool get isPending => myParticipationStatus == 'pending';
  bool get hasLeft => myParticipationStatus == 'left';

  /// The host rejected my request. Only an invitation lets me in then
  /// (participation.md § POST /sessions/{id}/join, check 6).
  bool get isRejected => myParticipationStatus == 'rejected';

  /// A pending invitation for me.
  bool get isInvited => myInvitation?.isPending ?? false;

  /// My invitation expired (at the deadline, or when the session filled).
  bool get hasExpiredInvitation => myInvitation?.isExpired ?? false;

  /// I can still leave (or cancel my request): until the start, the
  /// deadline included. A pending request expires at the deadline anyway.
  bool get canLeave => (isJoined || isPending) && isUpcoming;

  /// I could press "Join" / "Request to join" now. The deadline may have
  /// passed since the API answered [joinError].
  bool get canJoin =>
      !isJoined && !isPending && joinError == null && !isPastDeadline;

  /// "Volunteering" for Others with a custom category, else "Sports".
  String get categoryLabel =>
      (customCategory != null && customCategory!.isNotEmpty)
      ? customCategory!
      : category.name;

  /// Cover photo to show: [coverPhotoUrl], or the category image when there
  /// is none.
  String get coverImage => coverPhotoUrl ?? category.imagePath;

  /// The `sessions` columns as a POST /sessions body (host again, restoring
  /// a deleted draft). Times are ISO 8601 with +07:00, or null when the
  /// draft has none.
  Json toBody() => {
    'category_id': hasCategory ? category.id : null,
    'custom_category': customCategory,
    'area_id': area.id == Area.none.id ? null : area.id,
    'name': name.isEmpty ? null : name,
    'description': description.isEmpty ? null : description,
    'start_time': hasTime ? timeToJson(startTime) : null,
    'end_time': hasTime ? timeToJson(endTime) : null,
    'place_name': placeName.isEmpty ? null : placeName,
    'address': address.isEmpty ? null : address,
    'location_note': locationNote,
    'place_id': placeId,
    'location': location == null ? null : geoPointToJson(location!),
    'fee_type': feeType,
    'fee_amount': feeAmount,
    'min_participants': minParticipants == 0 ? null : minParticipants,
    'max_participants': maxParticipants == 0 ? null : maxParticipants,
    'reserved_slots': reservedSlots,
    'privacy': privacy,
    'auto_cancel': autoCancel,
    'confirmation_deadline': hasTime ? timeToJson(confirmationDeadline) : null,
  };

  Json toJson() => {
    'id': id,
    'host': host.toJson(),
    'category': hasCategory ? category.toJson() : null,
    'custom_category': customCategory,
    'area': area.id == Area.none.id ? null : area.toJson(),
    'name': name,
    'description': description,
    'cover_photo_path': coverPhotoPath,
    'cover_photo_url': coverPhotoUrl,
    'start_time': hasTime ? timeToJson(startTime) : null,
    'end_time': hasTime ? timeToJson(endTime) : null,
    'place_name': placeName,
    'address': address,
    'location_note': locationNote,
    'place_id': placeId,
    'location': location == null ? null : geoPointToJson(location!),
    'chat_room_id': chatRoomId,
    'fee_type': feeType,
    'fee_amount': feeAmount,
    'min_participants': minParticipants == 0 ? null : minParticipants,
    'max_participants': maxParticipants == 0 ? null : maxParticipants,
    'reserved_slots': reservedSlots,
    'privacy': privacy,
    'auto_cancel': autoCancel,
    'confirmation_deadline': hasTime ? timeToJson(confirmationDeadline) : null,
    'status': status,
    'cancel_reason': cancelReason,
    'rescheduled_from_id': rescheduledFromId,
    'created_at': timeToJson(createdAt),
    'updated_at': timeToJson(updatedAt),
    'distance_km': distanceKm,
    'joined_count': joinedCount,
    'available_slots': availableSlots,
    'fee_per_person': feePerPerson?.toJson(),
    'my_participation_status': myParticipationStatus,
    'join_error': joinError?.code,
    'is_host': isHost,
    'friends_going': friendsGoing.map((p) => p.toJson()).toList(),
    'friends_going_count': friendsGoingCount,
    'participants_preview': participantsPreview.map((p) => p.toJson()).toList(),
    'my_invitation': myInvitation?.toJson(),
    'rescheduled_to': rescheduledTo?.toJson(),
    'rescheduled_from': rescheduledFrom?.toJson(),
    'replacement_changes': replacementChanges,
    'sample_now': timeToJson(sampleNow),
  };
}
