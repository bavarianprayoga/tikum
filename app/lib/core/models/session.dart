import '../clock.dart';
import 'area.dart';
import 'category.dart';
import 'invitation.dart';
import 'json.dart';
import 'profile_summary.dart';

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

/// Row of `sessions` with embedded host, category and area, plus the
/// computed fields the API sends.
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
    this.locationNote,
    this.reservedSlots = 0,
    this.autoCancel = false,
    this.cancelReason,
    this.rescheduledFromId,
    this.distanceKm,
    this.joinedCount = 0,
    this.myParticipationStatus,
    this.isHost = false,
    this.friendsGoing = const [],
    this.participantsPreview = const [],
    this.myInvitation,
    this.rescheduledTo,
    this.rescheduledFrom,
    this.replaceNote,
    this.sampleNow,
    this.editedAt,
  });

  factory Session.fromJson(Json json) => Session(
    id: json['id'] as String,
    host: ProfileSummary.fromJson(asJson(json['host'])),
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
    startTime: parseTime(json['start_time']),
    endTime: parseTime(json['end_time']),
    placeName: json['place_name'] as String? ?? '',
    address: json['address'] as String? ?? '',
    locationNote: json['location_note'] as String?,
    feeType: json['fee_type'] as String,
    feeAmount: intOrNull(json['fee_amount']) ?? 0,
    minParticipants: intOrNull(json['min_participants']) ?? 2,
    maxParticipants: (json['max_participants'] as num).toInt(),
    reservedSlots: intOrNull(json['reserved_slots']) ?? 0,
    privacy: json['privacy'] as String,
    autoCancel: json['auto_cancel'] as bool? ?? false,
    confirmationDeadline: parseTime(json['confirmation_deadline']),
    status: json['status'] as String,
    cancelReason: json['cancel_reason'] as String?,
    rescheduledFromId: json['rescheduled_from_id'] as String?,
    createdAt: parseTime(json['created_at']),
    distanceKm: doubleOrNull(json['distance_km']),
    joinedCount: intOrNull(json['joined_count']) ?? 0,
    myParticipationStatus: json['my_participation_status'] as String?,
    isHost: json['is_host'] as bool? ?? false,
    friendsGoing: (json['friends_going'] as List<Object?>? ?? const [])
        .map((e) => e as String)
        .toList(),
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
    replaceNote: json['replace_note'] as String?,
    sampleNow: parseTimeOrNull(json['sample_now']),
    editedAt: parseTimeOrNull(json['edited_at']),
  );

  // Columns of `sessions`.
  final String id;
  final ProfileSummary host;
  final Category category;

  /// Set when the category is "Others", e.g. "Volunteering".
  final String? customCategory;
  final Area area;
  final String name;
  final String description;

  /// Asset path in sample mode, or null (use [coverImage]).
  final String? coverPhotoPath;
  final DateTime startTime;
  final DateTime endTime;
  final String placeName;
  final String address;
  final String? locationNote;

  /// `free`, `per_person` or `split_total`.
  final String feeType;

  /// Rupiah: per person for `per_person`, total for `split_total`.
  final int feeAmount;
  final int minParticipants;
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

  // Computed fields.
  final double? distanceKm;

  /// Participations with status `joined` (host included, reserved slots
  /// not included; see [takenCount]).
  final int joinedCount;

  /// `pending`, `joined`, `left`, `rejected`, `expired` or null.
  final String? myParticipationStatus;
  final bool isHost;

  /// First names of friends who joined (host and me excluded).
  final List<String> friendsGoing;

  /// Up to 6 joined people; the current user first when joined.
  final List<ProfileSummary> participantsPreview;
  final Invitation? myInvitation;
  final SessionLink? rescheduledTo;
  final SessionLink? rescheduledFrom;

  /// Sample-only: why an old session was replaced, e.g.
  /// "Dimas changed the venue to GOR Cilandak.".
  final String? replaceNote;

  /// Sample-only: the "now" of a Figma state variant (e.g. the after-deadline
  /// frame). Null for normal sessions, which use [tikumNow].
  final DateTime? sampleNow;

  /// Sample-only: when a draft was last saved ("Edited Thu 13 Nov"). The
  /// real API would need an `updated_at` column for this.
  final DateTime? editedAt;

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

  /// Old session replaced because the host changed an important detail.
  bool get isReplaced => isRescheduled && replaceNote != null;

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

  /// A pending invitation for me.
  bool get isInvited => myInvitation?.isPending ?? false;

  /// I can still leave (or cancel my request).
  bool get canLeave => (isJoined || isPending) && !isPastDeadline && !isEnded;

  /// I could press "Join" / "Request to join" now.
  bool get canJoin =>
      !isHost &&
      !isJoined &&
      !isPending &&
      !isInactive &&
      !isEnded &&
      !isPastDeadline &&
      !isFull;

  /// "Volunteering" for Others with a custom category, else "Sports".
  String get categoryLabel =>
      (customCategory != null && customCategory!.isNotEmpty)
      ? customCategory!
      : category.name;

  /// Cover photo, or the category image when there is none.
  String get coverImage => coverPhotoPath ?? category.imagePath;

  /// The `sessions` columns as a POST /sessions body (host again, restoring
  /// a deleted draft). Times are ISO 8601 with +07:00.
  Json toBody() => {
    'category_id': hasCategory ? category.id : null,
    'custom_category': customCategory,
    'area_id': area.id == Area.none.id ? null : area.id,
    'name': name.isEmpty ? null : name,
    'description': description.isEmpty ? null : description,
    'cover_photo_path': coverPhotoPath,
    'start_time': timeToJson(startTime),
    'end_time': timeToJson(endTime),
    'place_name': placeName.isEmpty ? null : placeName,
    'address': address.isEmpty ? null : address,
    'location_note': locationNote,
    'fee_type': feeType,
    'fee_amount': feeAmount,
    'min_participants': minParticipants,
    'max_participants': maxParticipants,
    'reserved_slots': reservedSlots,
    'privacy': privacy,
    'auto_cancel': autoCancel,
    'confirmation_deadline': timeToJson(confirmationDeadline),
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
    'start_time': timeToJson(startTime),
    'end_time': timeToJson(endTime),
    'place_name': placeName,
    'address': address,
    'location_note': locationNote,
    'fee_type': feeType,
    'fee_amount': feeAmount,
    'min_participants': minParticipants,
    'max_participants': maxParticipants,
    'reserved_slots': reservedSlots,
    'privacy': privacy,
    'auto_cancel': autoCancel,
    'confirmation_deadline': timeToJson(confirmationDeadline),
    'status': status,
    'cancel_reason': cancelReason,
    'rescheduled_from_id': rescheduledFromId,
    'created_at': timeToJson(createdAt),
    'distance_km': distanceKm,
    'joined_count': joinedCount,
    'my_participation_status': myParticipationStatus,
    'is_host': isHost,
    'friends_going': friendsGoing,
    'participants_preview': participantsPreview.map((p) => p.toJson()).toList(),
    'my_invitation': myInvitation?.toJson(),
    'rescheduled_to': rescheduledTo?.toJson(),
    'rescheduled_from': rescheduledFrom?.toJson(),
    'replace_note': replaceNote,
    'sample_now': timeToJson(sampleNow),
    'edited_at': timeToJson(editedAt),
  };
}
