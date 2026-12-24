import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;

import '../clock.dart';
import '../models/chat_message.dart' show reactionEmojis;
import '../models/notification_setting.dart' show notificationDefaults;
import '../models/place.dart' show GeoPoint, geoPointToJson;
import 'api_client.dart' show apiErrorCopy;
import 'media_uploader.dart' show maxVideoSeconds;
import 'tikum_api.dart' show TikumApiException;

part 'sample_chats.dart';
part 'sample_social.dart';

typedef _Row = Map<String, Object?>;

/// Error text when a new start time is less than 1 hour away (create,
/// edit, reschedule): the API's `start_time ≥ now + 1 h` (sessions.md).
const String startTooSoonMessage =
    'Pick a start time at least 1 hour from now.';

/// Session form errors that Create, Edit and the host's sheet share, so a
/// rule reads the same on each (sessions.md § Validation).
const String sessionNameTooLongMessage = 'Use 80 characters or fewer.';
const String activityTooLongMessage = 'Use 30 characters or fewer.';
const String endBeforeStartMessage =
    'The end time must be after the start time.';
const String minTooLowMessage = 'The minimum must be at least 2.';
const String maxRequiredMessage = 'Enter the maximum number of people.';
const String maxTooHighMessage = 'The maximum is 100.';
const String minAboveMaxMessage = "The minimum can't be more than the maximum.";
const String reservedRequiredMessage = 'Enter a number of spots, or 0.';
const String priceTooLowMessage = 'Enter a price of at least Rp1.000.';

/// The deadline is picked as hours before the start, so a shorter one is
/// later.
const String deadlinePassedMessage =
    'The confirmation deadline has already passed. Pick a shorter one.';

/// [start] is less than 1 hour from now, so the API rejects it.
bool isStartTooSoon(DateTime start) =>
    start.isBefore(tikumNow().add(const Duration(hours: 1)));

/// The `sessions` columns a host may send in POST /sessions and
/// PATCH /sessions/{id} (host_id, status bookkeeping and created_at are set
/// by the API).
const List<String> _bodyColumns = [
  'category_id',
  'custom_category',
  'area_id',
  'name',
  'description',
  'cover_photo_path',
  'start_time',
  'end_time',
  'place_name',
  'address',
  'location_note',
  'place_id',
  'location',
  'fee_type',
  'fee_amount',
  'min_participants',
  'max_participants',
  'reserved_slots',
  'privacy',
  'auto_cancel',
  'confirmation_deadline',
];

const Set<String> _timeColumns = {
  'start_time',
  'end_time',
  'confirmation_deadline',
};

const Set<String> _intColumns = {
  'category_id',
  'area_id',
  'fee_amount',
  'min_participants',
  'max_participants',
  'reserved_slots',
};

/// Edits of an existing session that are saved in place (Figma 10a), unless
/// a number moves the important way (`_importantColumns`).
const Set<String> _inPlaceColumns = {
  'name',
  'description',
  'custom_category',
  'cover_photo_path',
  'location_note',
  'fee_amount',
  'min_participants',
  'max_participants',
  'reserved_slots',
  'auto_cancel',
  'confirmation_deadline',
};

/// Edits that need a new session (POST /sessions/{id}/reschedule), except
/// switching fee_type to `free`, which is saved in place.
const Set<String> _newSessionColumns = {
  'category_id',
  'area_id',
  'place_name',
  'address',
  'start_time',
  'end_time',
  'fee_type',
  'privacy',
};

/// Columns compared for `replacement_changes`, named and ordered as the API
/// names them (api/src/sessions/data/session.query.ts; the sample rows have
/// no place_id or location).
const List<String> _comparedColumns = [
  'name',
  'description',
  'category_id',
  'custom_category',
  'start_time',
  'end_time',
  'confirmation_deadline',
  'place_name',
  'address',
  'location_note',
  'area_id',
  'fee_type',
  'fee_amount',
  'min_participants',
  'max_participants',
  'reserved_slots',
  'privacy',
  'auto_cancel',
];

/// Sample venues for GET /places.
///
/// The real app does NOT get places from the Tikum API: the location picker
/// searches Google Places on the device, and the API only receives the
/// chosen place_name, address and coordinates (from which PostGIS picks the
/// nearest area). This list exists so the sample location picker works.
/// Every venue used by a sample session is added to it at runtime.
const List<Map<String, Object?>> _samplePlaces = [
  {
    'name': 'Leo Sport Hall Futsal & Badminton',
    'address':
        'Jl. Raya Kby. Lama No.182, RT.4/RW.3, Cipulir, Kec. Kebayoran Lama, '
        'Kota Jakarta Selatan',
    'secondary_text':
        'Jl. Raya Kby. Lama No.182, Cipulir, Kota Jakarta Selatan',
    'area_id': 13,
  },
  {
    'name': 'Leo Sport Futsal',
    'address': 'Pondok Kacang Timur, Kota Tangerang Selatan',
    'secondary_text': null,
    'area_id': 19,
  },
  {
    'name': 'Leo Sport Center',
    'address': 'Kelapa Gading, Kota Jakarta Utara',
    'secondary_text': null,
    'area_id': 20,
  },
  {
    'name': 'Leo Sports Badminton',
    'address': 'Sudimara Barat, Kota Tangerang',
    'secondary_text': null,
    'area_id': 21,
  },
];

/// The thesis columns of `sessions` that are sent as they are (the foreign
/// keys host_id, category_id and area_id are sent as embedded objects).
const List<String> _sessionColumns = [
  'custom_category',
  'name',
  'description',
  'cover_photo_path',
  'start_time',
  'end_time',
  'place_name',
  'address',
  'location_note',
  'place_id',
  'location',
  'fee_type',
  'fee_amount',
  'min_participants',
  'max_participants',
  'reserved_slots',
  'privacy',
  'auto_cancel',
  'confirmation_deadline',
  'status',
  'cancel_reason',
  'rescheduled_from_id',
  'created_at',
];

/// In-memory stand-in for the Tikum API (milestones 2 and 3).
///
/// Loads the thesis-shaped fixtures in `assets/sample/` once, answers the
/// routes of Tabel 3.38 that the app needs, computes the derived fields
/// (joined_count, my_participation_status, friends_going, is_friend, ...)
/// from the rows, and applies join / leave / invitation and host mutations
/// (create, edit, reschedule, cancel, approve, attendance, invite, drafts)
/// in memory.
///
/// Sample-only row fields: `distance_km` (stands in for PostGIS),
/// `variant_of` (a Figma state variant such as "s4-full", hidden from every
/// list), `sample_now` (the "now" of a variant) and `near_ids` on areas.
/// GET /places and GET /areas are
/// sample-only routes for the location picker. Every route the app reads
/// session data from answers in the API's JSON shape (docs/backend/api).
class SampleBackend {
  SampleBackend({Future<String> Function(String key)? loadAsset})
    : _loadAsset = loadAsset ?? rootBundle.loadString;

  /// The sample data is written around one fixed moment: Friday 14 November
  /// 2025, 19:30 Asia/Jakarta = 12:30 UTC (the Figma calendar shows "Today,
  /// Fri 14 Nov"). Sample mode (main.dart) and the tests
  /// (flutter_test_config.dart) set [tikumClock] to it; live mode, which
  /// also builds this class, keeps the device clock.
  static final DateTime sampleNow = DateTime.utc(2025, 11, 14, 12, 30);

  final Future<String> Function(String key) _loadAsset;
  Future<void>? _loading;

  late _Row _me;
  String? _email;
  late List<int> _interestIds;
  late List<_Row> _people;
  late List<_Row> _categories;
  late List<_Row> _districts;
  late List<_Row> _areas;
  late List<_Row> _sessions;
  late List<_Row> _participations;
  late List<_Row> _invitations;
  late List<_Row> _friendships;
  late _ChatStore _chats;
  late _SocialStore _social;
  int _nextId = 1;

  // ------------------------------------------------------------ loading

  Future<void> _load() async {
    Future<Object?> read(String name) async =>
        jsonDecode(await _loadAsset('assets/sample/$name.json'));
    List<_Row> rows(Object? value) => (value as List<Object?>)
        .map((e) => Map<String, Object?>.from(e as Map))
        .toList();

    // me.json is the API's Me object; kept as a `profiles` row plus the
    // interests. `joined_count` holds attendance_recorded_count, as on the
    // people rows.
    final me = Map<String, Object?>.from(await read('me') as Map);
    final home = me['home_district'] as Map?;
    _me = {
      'id': me['id'],
      'username': me['username'],
      'name': me['name'],
      'photo_path': me['photo_path'],
      'home_district_code': home?['code'],
      'message_permission': me['message_permission'],
      'created_at': me['created_at'],
      'attended_count': me['attended_count'],
      'joined_count': me['attendance_recorded_count'],
      'hosted_count': me['hosted_count'],
      'friends_count': me['friends_count'],
    };
    _email = me['email'] as String?;
    _interestIds = [
      for (final c in rows(me['interests'])) (c['id'] as num).toInt(),
    ];

    _people = rows(await read('people'));
    _categories = rows(await read('categories'));
    _districts = rows(await read('districts'));
    _areas = rows(await read('areas'));
    _sessions = rows(await read('sessions'));
    _participations = rows(await read('participations'));
    _invitations = rows(await read('invitations'));
    _friendships = rows(await read('friendships'));
    _chats = _ChatStore(
      this,
      rooms: rows(await read('chat_rooms')),
      members: rows(await read('chat_members')),
      messages: rows(await read('messages')),
      attachments: rows(await read('message_attachments')),
    );
    // Milestone-5 fixtures. A missing file (e.g. a test with its own asset
    // loader) is treated as an empty list.
    Future<List<_Row>> optional(String name) async {
      try {
        return rows(await read(name));
      } catch (_) {
        return <_Row>[];
      }
    }

    _social = _SocialStore(
      this,
      notifications: await optional('notifications'),
      settings: await optional('notification_settings'),
      blocks: await optional('blocks'),
      reports: await optional('reports'),
      userInterests: await optional('user_interests'),
      suggestions: await optional('friend_suggestions'),
    );
  }

  // ------------------------------------------------------------ routing

  Future<Object?> handle(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    await (_loading ??= _load());
    final uri = Uri.parse(path);
    final params = <String, String>{...uri.queryParameters, ...?query};
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final data = body is Map
        ? Map<String, Object?>.from(body)
        : const <String, Object?>{};

    if (segments.isNotEmpty && segments.first == 'chats') {
      return _chats.handle(method, path, segments, params, data);
    }

    switch ((method, segments)) {
      case ('POST', ['accounts', 'lookup']):
        return _lookupAccount(data);
      case ('GET', ['me']):
        return _meJson();
      case ('POST', ['me']):
        return _createMe(data);
      case ('PATCH', ['me']):
        return _patchMe(data);
      case ('GET', ['me', 'sessions']):
        return _mySessions(params);
      case ('GET', ['categories']):
        return <String, Object?>{
          'items': _categories.map(_categoryJson).toList(),
        };
      case ('GET', ['areas', 'districts']):
        return <String, Object?>{'items': _districtList(params)};
      case ('GET', ['home']):
        return _home(params);
      case ('GET', ['sessions']):
        return _search(params);
      case ('POST', ['sessions']):
        return _create(data);
      case ('GET', ['sessions', final id]):
        return _sessionJson(_sessionRow(id));
      case ('PATCH', ['sessions', final id]):
        return _patchSession(id, data);
      case ('DELETE', ['sessions', final id]):
        return _deleteDraft(id);
      case ('POST', ['sessions', final id, 'join']):
        return _join(id);
      case ('POST', ['sessions', final id, 'leave']):
        return _leave(id, data);
      case ('POST', ['sessions', final id, 'reschedule']):
        return _reschedule(id, data);
      case ('POST', ['sessions', final id, 'cancel']):
        return _cancel(id, data);
      case ('GET', ['sessions', final id, 'participants']):
        return _participantsJson(_sessionRow(id));
      case ('PATCH', ['sessions', final id, 'participants', final userId]):
        return _respondToRequest(id, userId, data);
      case ('PUT', ['sessions', final id, 'attendance']):
        return _saveAttendance(id, data);
      case ('POST', ['sessions', final id, 'invitations']):
        return _invite(id, data);
      case ('PATCH', ['invitations', final id]):
        return _patchInvitation(id, data);
      case ('GET', ['friends']):
        return _social.friendsList(params);
      case ('POST', ['friends']):
        return _social.sendFriendRequest(data);
      case ('PATCH', ['friends', final id]):
        return _social.patchFriendship(id, data);
      case ('DELETE', ['friends', final id]):
        return _social.deleteFriendship(id, params);
      case ('GET', ['users']):
        return _social.searchUsers(params);
      case ('GET', ['users', 'suggestions']):
        return _social.suggestionList(params);
      case ('GET', ['users', final id]):
        return _social.userProfile(id);
      case ('GET', ['users', final id, 'friends']):
        return _social.userFriends(id, params);
      case ('GET', ['users', final id, 'sessions']):
        return _social.userSessions(id, params);
      case ('GET', ['notifications']):
        return _social.notificationsPage(params);
      case ('PATCH', ['notifications', final id]):
        return _social.patchNotification(id, data);
      case ('POST', ['notifications', 'read']):
        return _social.markTabRead(body == null ? null : data);
      case ('GET', ['me', 'notification-settings']):
        return _social.settingsJson();
      case ('PUT', ['me', 'notification-settings']):
        return _social.putSettings(data);
      case ('DELETE', ['me']):
        return null; // Sample: 204, nothing is removed.
      case ('PUT', ['me', 'device-token']):
      case ('DELETE', ['me', 'device-token', _]):
        return null; // Sample: 204, no push on sample data.
      case ('GET', ['blocks']):
        return _social.blockList(params);
      case ('POST', ['blocks']):
        return _social.block(data);
      case ('DELETE', ['blocks', final userId]):
        return _social.unblock(userId);
      case ('POST', ['reports']):
        return _social.createReport(data);
      case ('GET', ['places', 'autocomplete']):
        return _placeAutocomplete(params);
      case ('GET', ['places', 'reverse-geocode']):
        return _reverseGeocode(params);
      case ('GET', ['places', final placeId]):
        return _placeDetails(placeId);
      case ('GET', ['areas', 'nearby']):
        return {'items': _nearbyAreas(_pointParam(params), params['limit'])};
    }
    throw TikumApiException(404, 'Not found: $path');
  }

  // ------------------------------------------------------------ lookups

  String get _meId => _me['id'] as String;

  DateTime _t(Object? value) => DateTime.parse(value as String);

  DateTime _now(_Row session) =>
      session['sample_now'] == null ? tikumNow() : _t(session['sample_now']);

  _Row? _person(String id) =>
      id == _meId ? _me : _people.where((p) => p['id'] == id).firstOrNull;

  bool _isFriend(String userId) {
    if (userId == _meId) return false;
    return _friendships.any(
      (f) =>
          f['status'] == 'accepted' &&
          ((f['requester_id'] == _meId && f['addressee_id'] == userId) ||
              (f['addressee_id'] == _meId && f['requester_id'] == userId)),
    );
  }

  _Row _categoryById(Object? id) => _categories.firstWhere(
    (c) => c['id'] == id,
    orElse: () => throw TikumApiException(500, 'Unknown category $id'),
  );

  _Row _areaById(Object? id) => _areas.firstWhere(
    (a) => a['id'] == id,
    orElse: () => throw TikumApiException(500, 'Unknown area $id'),
  );

  _Row? _findSession(String id) =>
      _sessions.where((s) => s['id'] == id).firstOrNull;

  _Row _sessionRow(String id) =>
      _findSession(id) ??
      (throw TikumApiException(404, 'Not found: /sessions/$id'));

  _Row? _myParticipation(String sessionId) => _participations
      .where((p) => p['session_id'] == sessionId && p['user_id'] == _meId)
      .firstOrNull;

  List<String> _joinedUserIds(String sessionId) => [
    for (final p in _participations)
      if (p['session_id'] == sessionId && p['status'] == 'joined')
        p['user_id'] as String,
  ];

  bool _isVariant(_Row s) => s['variant_of'] != null;

  bool _isInactive(_Row s) =>
      s['status'] == 'cancelled' ||
      s['status'] == 'rescheduled' ||
      s['status'] == 'draft';

  bool _isEnded(_Row s) {
    if (s['status'] == 'finished') return true;
    if (_isInactive(s)) return false;
    return !_now(s).isBefore(_t(s['end_time']));
  }

  bool _isOngoing(_Row s) {
    if (_isInactive(s) || s['status'] == 'finished') return false;
    final now = _now(s);
    return !now.isBefore(_t(s['start_time'])) &&
        now.isBefore(_t(s['end_time']));
  }

  bool _isPastDeadline(_Row s) =>
      !_now(s).isBefore(_t(s['confirmation_deadline']));

  bool _isFull(_Row s) {
    final taken =
        _joinedUserIds(s['id'] as String).length +
        ((s['reserved_slots'] as num?)?.toInt() ?? 0);
    return taken >= (s['max_participants'] as num).toInt();
  }

  int _byStart(_Row a, _Row b) =>
      _t(a['start_time']).compareTo(_t(b['start_time']));

  // ------------------------------------------------------------ JSON

  _Row _categoryJson(_Row c) => {
    'id': c['id'],
    'name': c['name'],
    'slug': c['slug'],
  };

  /// Area (objects.md § Area).
  _Row _areaJson(_Row a) => {
    'id': a['id'],
    'name': a['name'],
    'district': a['district'],
    'district_code': a['district_code'],
    'city': a['city'],
    'city_label': a['city_label'],
  };

  /// District (objects.md § District).
  _Row _districtJson(_Row d) => {
    'code': d['code'],
    'name': d['name'],
    'city': d['city'],
    'city_label': d['city_label'],
  };

  _Row? _districtByCode(Object? code) =>
      _districts.where((d) => d['code'] == code).firstOrNull;

  /// GET /areas/districts (?q= prefix of the name): by name, then city.
  List<_Row> _districtList(Map<String, String> params) {
    final q = params['q']?.trim().toLowerCase();
    if (params.containsKey('q') && (q == null || q.isEmpty)) {
      throw const TikumApiException(
        400,
        'q must not be empty.',
        code: 'VALIDATION_FAILED',
      );
    }
    final rows =
        _districts
            .where(
              (d) =>
                  q == null ||
                  (d['name'] as String).toLowerCase().startsWith(q),
            )
            .toList()
          ..sort((a, b) {
            final byName = (a['name'] as String).compareTo(b['name'] as String);
            return byName != 0
                ? byName
                : (a['city'] as String).compareTo(b['city'] as String);
          });
    return rows.map(_districtJson).toList();
  }

  /// ProfileSummary (objects.md § ProfileSummary). On sample data the photo
  /// is an asset path, sent as both `photo_path` and `photo_url`.
  _Row _summaryJson(String id) {
    final p = _person(id);
    return {
      'id': id,
      'username': p?['username'] ?? 'unknown',
      'name': p?['name'] ?? 'Unknown',
      'photo_path': p?['photo_path'],
      'photo_url': p?['photo_path'],
      'relationship': _social.relationshipTo(id),
    };
  }

  /// [_summaryJson] plus the attendance record and hosted count: the
  /// Session `host`, and people on the other sample routes.
  _Row _profileJson(String id) {
    final p = _person(id);
    if (p == null) return _summaryJson(id);
    return {
      ..._summaryJson(id),
      'attendance': {
        'attended_count': p['attended_count'],
        'recorded_count': p['joined_count'],
      },
      'hosted_count': p['hosted_count'],
    };
  }

  _Row _invitationJson(_Row inv, _Row session) => {
    'id': inv['id'],
    'session_id': inv['session_id'],
    'source': inv['source'],
    'status': inv['status'],
    'sent_at': inv['sent_at'],
    'valid_until': session['confirmation_deadline'],
    'invited_by': inv['source'] == 'friend'
        ? _summaryJson(session['host_id'] as String)
        : null,
  };

  DateTime _joinedAt(_Row p) =>
      p['joined_at'] == null ? DateTime.utc(2000) : _t(p['joined_at']);

  /// `fee_per_person` (objects.md § Session): shares rounded up, the
  /// current one with [joined] people plus the reserved spots.
  _Row? _feePerPerson(_Row s, int joined) {
    final fee = _int(s['fee_amount']);
    switch (s['fee_type']) {
      case 'free':
        return {'min': 0, 'max': 0, 'current': 0};
      case 'per_person':
        return {'min': fee, 'max': fee, 'current': fee};
      case 'split_total':
        final min = (s['min_participants'] as num?)?.toInt();
        final max = (s['max_participants'] as num?)?.toInt();
        if (min == null || max == null || min <= 0 || max <= 0) return null;
        int share(int divisor) => (fee + divisor - 1) ~/ divisor;
        final taken = joined + _int(s['reserved_slots']);
        return {
          'min': share(max),
          'max': share(min),
          'current': share(taken > min ? taken : min),
        };
    }
    return null;
  }

  /// `replacement_changes`: the [_comparedColumns] that differ between
  /// [other] and [row], in that order.
  List<String> _changedColumns(_Row other, _Row row) => [
    for (final c in _comparedColumns)
      if (!_same(c, _normalizeStored(c, other[c]), _normalizeStored(c, row[c])))
        c,
  ];

  Object? _normalizeStored(String key, Object? value) =>
      _intColumns.contains(key) && value is num ? value.toInt() : value;

  /// Session (objects.md § Session) as the caller sees it.
  _Row _sessionJson(_Row row) {
    final id = row['id'] as String;
    final hostId = row['host_id'] as String;
    final joinedIds = _joinedUserIds(id);
    final mine = _myParticipation(id);

    final previewIds = <String>[
      if (joinedIds.contains(_meId)) _meId,
      if (hostId != _meId && joinedIds.contains(hostId)) hostId,
      ...joinedIds.where((u) => u != _meId && u != hostId),
    ].take(6);

    // My friends who joined (the host included), by joined_at.
    final joinedRows =
        _participations
            .where((p) => p['session_id'] == id && p['status'] == 'joined')
            .toList()
          ..sort((a, b) => _joinedAt(a).compareTo(_joinedAt(b)));
    final friendIds = [
      for (final p in joinedRows)
        if (_isFriend(p['user_id'] as String)) p['user_id'] as String,
    ];

    final invitation = _invitations
        .where((i) => i['session_id'] == id && i['user_id'] == _meId)
        .lastOrNull;

    final toRow = _sessions
        .where((s) => s['rescheduled_from_id'] == id && !_isVariant(s))
        .firstOrNull;
    final fromId = row['rescheduled_from_id'] as String?;
    final fromRow = fromId == null ? null : _findSession(fromId);
    final compared = toRow ?? fromRow;

    // A draft whose start has passed reads without its times.
    final start = row['start_time'];
    final timesCleared =
        row['status'] == 'draft' &&
        start != null &&
        !_t(start).isAfter(tikumNow());

    final max = (row['max_participants'] as num?)?.toInt();
    final available = max == null
        ? null
        : max - joinedIds.length - _int(row['reserved_slots']);

    return {
      'id': id,
      'host': _profileJson(hostId),
      'category': row['category_id'] == null
          ? null
          : _categoryJson(_categoryById(row['category_id'])),
      'area': row['area_id'] == null
          ? null
          : _areaJson(_areaById(row['area_id'])),
      for (final c in _sessionColumns)
        c: timesCleared && _timeColumns.contains(c) ? null : row[c],
      // Sample covers are asset paths, shown as they are.
      'cover_photo_url': row['cover_photo_path'],
      'chat_room_id': _chats.roomIdForSession(row),
      'updated_at': row['updated_at'] ?? row['created_at'],
      'distance_km': row['distance_km'],
      'joined_count': joinedIds.length,
      'available_slots': available == null
          ? null
          : (available < 0 ? 0 : available),
      'fee_per_person': _feePerPerson(row, joinedIds.length),
      'my_participation_status': mine?['status'],
      'join_error': _joinError(row),
      'is_host': hostId == _meId,
      'friends_going': friendIds.take(3).map(_summaryJson).toList(),
      'friends_going_count': friendIds.length,
      'participants_preview': previewIds.map(_summaryJson).toList(),
      'my_invitation': invitation == null
          ? null
          : _invitationJson(invitation, row),
      'rescheduled_to': toRow == null
          ? null
          : {'id': toRow['id'], 'start_time': toRow['start_time']},
      'rescheduled_from': fromRow == null
          ? null
          : {'id': fromRow['id'], 'start_time': fromRow['start_time']},
      'replacement_changes': compared == null
          ? null
          : _changedColumns(compared, row),
      'sample_now': row['sample_now'],
    };
  }

  /// Me (objects.md § Me).
  _Row _meJson() {
    final district = _districtByCode(_me['home_district_code']);
    return {
      'id': _me['id'],
      'username': _me['username'],
      'name': _me['name'],
      'email': _email,
      'photo_path': _me['photo_path'],
      'photo_url': _me['photo_path'],
      'home_district': district == null ? null : _districtJson(district),
      'message_permission': _me['message_permission'],
      'friends_visibility': _me['friends_visibility'] ?? 'friends',
      'last_seen_visibility': _me['last_seen_visibility'] ?? 'everyone',
      'interests': [
        for (final c in _categories)
          if (_interestIds.contains(c['id'])) _categoryJson(c),
      ],
      'created_at': _me['created_at'],
      'hosted_count': _me['hosted_count'],
      'attended_count': _me['attended_count'],
      'attendance_recorded_count': _me['joined_count'],
      'friends_count': _social.friendsCount(_meId),
      'unread_notification_count': _social.unreadTotal(),
      'unread_chat_count': _chats.unreadChatCount(),
      'message_request_count': _chats.messageRequestCount(),
    };
  }

  // ------------------------------------------------------------ routes

  static const Map<String, List<String>> _profileChoices = {
    'message_permission': ['everyone', 'friends', 'nobody'],
    'friends_visibility': ['everyone', 'friends', 'nobody'],
    'last_seen_visibility': ['everyone', 'friends', 'nobody'],
  };

  /// PATCH /me {name, username, photo_path, home_district_code,
  /// message_permission, friends_visibility, last_seen_visibility,
  /// interest_category_ids} (me.md § PATCH /me).
  /// Everything is checked before anything is saved; a username that
  /// someone else has is a `409 USERNAME_TAKEN` with [usernameTakenError].
  _Row _patchMe(_Row body) {
    String? name;
    if (body.containsKey('name')) {
      final value = body['name'];
      name = value is String ? value.trim() : '';
      if (name.isEmpty) {
        throw const TikumApiException(422, 'Enter your name.');
      }
    }
    String? username;
    if (body.containsKey('username')) {
      username = _checkUsername(body['username']);
    }
    final choices = <String, String>{};
    for (final entry in _profileChoices.entries) {
      if (!body.containsKey(entry.key)) continue;
      final value = body[entry.key];
      if (value is! String || !entry.value.contains(value)) {
        throw TikumApiException(
          422,
          '${entry.key} must be one of ${entry.value.join(', ')}.',
        );
      }
      choices[entry.key] = value;
    }
    String? districtCode;
    final clearsDistrict =
        body.containsKey('home_district_code') &&
        body['home_district_code'] == null;
    if (body['home_district_code'] != null) {
      districtCode = _checkDistrict(body['home_district_code']);
    }
    final photo = body['photo_path'];
    if (body.containsKey('photo_path') && photo != null && photo is! String) {
      throw const TikumApiException(422, 'photo_path must be text or null.');
    }
    final interestIds = body.containsKey('interest_category_ids')
        ? _checkInterests(body['interest_category_ids'])
        : null;

    if (interestIds != null) _interestIds = interestIds;
    if (name != null) _me['name'] = name;
    if (username != null) _me['username'] = username;
    _me.addAll(choices);
    if (districtCode != null) _me['home_district_code'] = districtCode;
    if (clearsDistrict) _me['home_district_code'] = null;
    if (body.containsKey('photo_path')) {
      final path = photo is String ? photo.trim() : '';
      _me['photo_path'] = path.isEmpty ? null : path;
    }
    return _meJson();
  }

  /// POST /accounts/lookup {email} (me.md): the sample profile's email
  /// (alvin@mail.com) has a password, [sampleGoogleEmail] only Google, any
  /// other none.
  _Row _lookupAccount(_Row body) {
    final email = body['email'];
    final address = email is String ? email.trim().toLowerCase() : '';
    final account = address == _email?.toLowerCase()
        ? 'password'
        : address == sampleGoogleEmail
        ? 'google'
        : 'none';
    return {'account': account};
  }

  /// A username for POST / PATCH /me, lowercase without "@"; `409
  /// USERNAME_TAKEN` when someone else has it, with a suggestion (the
  /// username plus 42) for POST /me ([suggest]).
  String _checkUsername(Object? value, {bool suggest = false}) {
    var text = value is String ? value.trim().toLowerCase() : '';
    if (text.startsWith('@')) text = text.substring(1);
    if (text.isEmpty) {
      throw const TikumApiException(422, 'Choose a username.');
    }
    final taken = _people.any(
      (p) =>
          p['id'] != _meId && (p['username'] as String?)?.toLowerCase() == text,
    );
    if (taken) {
      throw TikumApiException(
        409,
        usernameTakenError,
        code: 'USERNAME_TAKEN',
        suggestion: suggest ? '${text}42' : null,
      );
    }
    return text;
  }

  /// An existing `districts.code`.
  String _checkDistrict(Object? value) {
    if (value is! String || _districtByCode(value) == null) {
      throw const TikumApiException(
        400,
        'Choose a home area.',
        code: 'VALIDATION_FAILED',
      );
    }
    return value;
  }

  /// Existing category ids, no duplicates.
  List<int> _checkInterests(Object? value) {
    final ids = value is List ? value : const <Object?>[];
    if (value is! List ||
        ids.any((id) => id is! num || !_categories.any((c) => c['id'] == id)) ||
        ids.toSet().length != ids.length) {
      throw const TikumApiException(
        400,
        'interest_category_ids must be existing category ids.',
        code: 'VALIDATION_FAILED',
      );
    }
    return [for (final id in ids) (id as num).toInt()];
  }

  /// POST /me {username, name, home_district_code, interest_category_ids}
  /// (me.md § POST /me): creates the sample profile, or replaces it (a new
  /// sample sign-up), with the defaults of a new profile.
  _Row _createMe(_Row body) {
    final rawName = body['name'];
    final name = rawName is String ? rawName.trim() : '';
    if (name.isEmpty) {
      throw const TikumApiException(
        400,
        'Enter your name.',
        code: 'VALIDATION_FAILED',
      );
    }
    final username = _checkUsername(body['username'], suggest: true);
    final districtCode = body['home_district_code'] == null
        ? null
        : _checkDistrict(body['home_district_code']);
    final interestIds = body.containsKey('interest_category_ids')
        ? _checkInterests(body['interest_category_ids'])
        : <int>[];
    _me
      ..['username'] = username
      ..['name'] = name
      ..['home_district_code'] = districtCode
      ..['message_permission'] = 'everyone';
    _interestIds = interestIds;
    return _meJson();
  }

  /// Non-draft sessions I host, joined or requested (me.md § GET
  /// /me/sessions), by start time.
  List<_Row> _mySessionRows() {
    final rows = _sessions.where((s) {
      if (_isVariant(s) || s['status'] == 'draft') return false;
      if (s['host_id'] == _meId) return true;
      final status = _myParticipation(s['id'] as String)?['status'];
      return status == 'joined' || status == 'pending';
    }).toList()..sort(_byStart);
    return rows;
  }

  /// GET /me/sessions?scope=upcoming|past|drafts: `{items, next_cursor}`
  /// in one page. Upcoming: from the start of today (Asia/Jakarta), by
  /// start time; past: before it, latest first; drafts: last edited first.
  _Row _mySessions(Map<String, String> params) {
    final scope = params['scope'] ?? 'upcoming';
    final List<_Row> rows;
    switch (scope) {
      case 'drafts':
        rows = _draftRows();
      case 'upcoming' || 'past':
        final j = toJakarta(tikumNow());
        final todayStart = DateTime.utc(
          j.year,
          j.month,
          j.day,
        ).subtract(jakartaOffset);
        final upcoming = scope == 'upcoming';
        rows = _mySessionRows()
            .where((s) => _t(s['start_time']).isBefore(todayStart) != upcoming)
            .toList();
        if (!upcoming) rows.sort((a, b) => _byStart(b, a));
      default:
        throw const TikumApiException(
          400,
          'scope must be upcoming, past or drafts.',
          code: 'VALIDATION_FAILED',
        );
    }
    return {'items': rows.map(_sessionJson).toList(), 'next_cursor': null};
  }

  _Row _home(Map<String, String> query) {
    final happening = _mySessionRows()
        .where((s) => s['status'] == 'confirmed' && _isOngoing(s))
        .firstOrNull;
    List<_Row> list(List<String> ids) => [
      for (final id in ids)
        if (_findSession(id) case final row?
            when !_social.hiddenSessionIds.contains(id))
          _sessionJson(row),
    ];

    // Titles and subtitles are app copy (HomeSection.title).
    return {
      'happening_now': happening == null ? null : _sessionJson(happening),
      'near_district': switch (_districtByCode(_me['home_district_code'])) {
        final district? when query['lat'] == null => _districtJson(district),
        _ => null,
      },
      'sections': [
        if (_interestIds.isNotEmpty)
          {
            'key': 'recommended',
            'items': list(const ['s2', 's3']),
          },
        // After recommended it leaves out recommended's items.
        {
          'key': 'popular_nearby',
          'items': list(
            _interestIds.isNotEmpty ? const ['s10'] : const ['s2', 's10'],
          ),
        },
        {
          'key': 'friends',
          'items': list(const ['s4', 's6']),
        },
        {
          'key': 'hosts_joined',
          'items': list(const ['s7', 's8']),
        },
      ],
    };
  }

  int? _minutes(String? hhmm) {
    if (hhmm == null || hhmm.isEmpty) return null;
    final parts = hhmm.split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return h * 60 + m;
  }

  String _dateKey(DateTime jakarta) =>
      '${jakarta.year.toString().padLeft(4, '0')}-'
      '${jakarta.month.toString().padLeft(2, '0')}-'
      '${jakarta.day.toString().padLeft(2, '0')}';

  /// The GET /sessions query parameters (sessions.md § GET /sessions); any
  /// other is `400 VALIDATION_FAILED`, as on the API.
  static const Set<String> _searchParams = {
    'q',
    'category_id',
    'date',
    'time_from',
    'time_to',
    'max_distance_km',
    'district_code',
    'fee_min',
    'fee_max',
    'has_slots',
    'lat',
    'lng',
    'sort',
    'offset',
    'limit',
  };

  /// GET /sessions: `{items, total}`.
  _Row _search(Map<String, String> params) {
    for (final key in params.keys) {
      if (!_searchParams.contains(key)) {
        throw TikumApiException(
          400,
          'Unknown parameter: $key',
          code: 'VALIDATION_FAILED',
        );
      }
    }
    String? param(String key) {
      final v = params[key]?.trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    final q = param('q')?.toLowerCase();
    final categoryId = int.tryParse(param('category_id') ?? '');
    final date = param('date');
    final fromMin = _minutes(param('time_from'));
    final toMin = _minutes(param('time_to'));
    final maxKm = double.tryParse(param('max_distance_km') ?? '');
    final districtCode = param('district_code');
    final feeMin = int.tryParse(param('fee_min') ?? '');
    final feeMax = int.tryParse(param('fee_max') ?? '');
    final hasSlots = param('has_slots') == 'true';

    final rows = _sessions.where((s) {
      if (_isVariant(s) || s['host_id'] == _meId) return false;
      if (_isInactive(s) || _isEnded(s)) return false;
      if (_social.hiddenSessionIds.contains(s['id'])) return false;

      final category = _categoryById(s['category_id']);
      if (categoryId != null && category['id'] != categoryId) return false;
      final area = _areaById(s['area_id']);
      if (q != null) {
        final fields = [
          s['name'],
          category['name'],
          s['custom_category'],
          s['place_name'],
          area['name'],
          area['district'],
        ].whereType<String>().map((f) => f.toLowerCase());
        if (!fields.any((f) => f.contains(q))) return false;
      }

      final start = toJakarta(_t(s['start_time']));
      if (date != null && _dateKey(start) != date) return false;
      final startMinute = start.hour * 60 + start.minute;
      if (fromMin != null && startMinute < fromMin) return false;
      // time_to bounds the end, on the start date.
      if (toMin != null) {
        final end = toJakarta(_t(s['end_time']));
        if (_dateKey(end) != _dateKey(start)) return false;
        if (end.hour * 60 + end.minute > toMin) return false;
      }

      final km = (s['distance_km'] as num?)?.toDouble();
      if (maxKm != null && (km == null || km > maxKm)) return false;
      if (districtCode != null && area['district_code'] != districtCode) {
        return false;
      }

      final fee = _feePerPerson(s, _joinedUserIds(s['id'] as String).length);
      if (feeMin != null && (fee == null || _int(fee['max']) < feeMin)) {
        return false;
      }
      if (feeMax != null && (fee == null || _int(fee['min']) > feeMax)) {
        return false;
      }

      if (hasSlots && _isFull(s)) return false;
      return true;
    }).toList()..sort(_byStart);

    return {'items': rows.map(_sessionJson).toList(), 'total': rows.length};
  }

  /// `join_error` (objects.md § Session): the first failed check of
  /// POST /sessions/{id}/join. A pending invitation skips two of them.
  String? _joinError(_Row s, {bool accepting = false}) {
    final id = s['id'] as String;
    final status = _myParticipation(id)?['status'];
    if (s['host_id'] == _meId || status == 'joined' || status == 'pending') {
      return null;
    }
    if (_isInactive(s) ||
        s['status'] == 'finished' ||
        !_now(s).isBefore(_t(s['start_time']))) {
      return 'SESSION_NOT_JOINABLE';
    }
    if (_isPastDeadline(s)) return 'DEADLINE_PASSED';
    final invited =
        accepting ||
        _invitations.any(
          (i) =>
              i['session_id'] == id &&
              i['user_id'] == _meId &&
              i['status'] == 'pending',
        );
    if (!invited) {
      if (s['privacy'] == 'friend_only' && !_isFriend(s['host_id'] as String)) {
        return 'NOT_FRIEND_OF_HOST';
      }
      if (status == 'rejected') return 'REQUEST_REJECTED';
    }
    return _isFull(s) ? 'SESSION_FULL' : null;
  }

  void _checkJoinable(_Row s, {bool accepting = false}) {
    final code = _joinError(s, accepting: accepting);
    if (code != null) {
      throw TikumApiException(409, apiErrorCopy[code]!, code: code);
    }
  }

  void _setParticipation(String sessionId, _Row? existing, String status) {
    final now = jakartaIso(tikumNow());
    if (existing != null) {
      existing['status'] = status;
      existing['joined_at'] = now;
      return;
    }
    _participations.add({
      'id': 'p-new-${_nextId++}',
      'session_id': sessionId,
      'user_id': _meId,
      'status': status,
      'joined_at': now,
      'attended': null,
    });
  }

  _Row _join(String id) {
    final row = _sessionRow(id);
    final hostId = row['host_id'] as String;
    if (hostId == _meId) {
      throw const TikumApiException(409, 'You host this session.');
    }
    final mine = _myParticipation(id);
    final current = mine?['status'];
    if (current == 'joined' || current == 'pending') {
      throw const TikumApiException(409, 'You already joined or requested.');
    }
    // A pending invitation joins as Accept & join does, past the friend
    // and rejected checks (participation.md § POST /sessions/{id}/join).
    final invitation = _invitations
        .where(
          (i) =>
              i['session_id'] == id &&
              i['user_id'] == _meId &&
              i['status'] == 'pending',
        )
        .firstOrNull;
    if (invitation != null) {
      return _patchInvitation(invitation['id'] as String, const {
        'status': 'accepted',
      });
    }
    _checkJoinable(row);
    _setParticipation(
      id,
      mine,
      row['privacy'] == 'request' ? 'pending' : 'joined',
    );
    return _sessionJson(row);
  }

  /// Joined: needs a reason and is allowed until the start, the deadline
  /// included (participation.md § POST /sessions/{id}/leave). Pending: the
  /// request is withdrawn.
  _Row _leave(String id, _Row body) {
    final row = _sessionRow(id);
    if (row['host_id'] == _meId) {
      throw const TikumApiException(409, 'The host cannot leave.');
    }
    final mine = _myParticipation(id);
    final current = mine?['status'];
    if (mine == null || (current != 'joined' && current != 'pending')) {
      throw const TikumApiException(409, 'You are not in this session.');
    }
    if (current == 'joined') {
      final reason = (body['reason'] as String?)?.trim() ?? '';
      if (reason.isEmpty || reason.length > 300) {
        throw const TikumApiException(
          400,
          'Add a reason for the host.',
          code: 'VALIDATION_FAILED',
        );
      }
      if (_isInactive(row) || _isOngoing(row) || _isEnded(row)) {
        throw const TikumApiException(
          409,
          'Leaving is closed once the session starts.',
        );
      }
      mine['status'] = 'left';
    } else {
      // A pending request is cancelled: no participation is left.
      _participations.remove(mine);
    }
    return _sessionJson(row);
  }

  _Row _patchInvitation(String id, _Row body) {
    final inv =
        _invitations
            .where((i) => i['id'] == id && i['user_id'] == _meId)
            .firstOrNull ??
        (throw TikumApiException(404, 'Not found: /invitations/$id'));
    final current = inv['status'];
    final session = _sessionRow(inv['session_id'] as String);
    final sessionId = session['id'] as String;

    switch (body['status']) {
      case 'accepted':
        if (current != 'pending' && current != 'declined') {
          throw const TikumApiException(
            409,
            'This invitation is no longer valid.',
          );
        }
        final mine = _myParticipation(sessionId);
        if (mine?['status'] != 'joined') {
          _checkJoinable(session, accepting: true);
          // An invitation lets the user in directly, even for request
          // sessions.
          _setParticipation(sessionId, mine, 'joined');
        }
        inv['status'] = 'accepted';
      case 'declined':
        if (current != 'pending') {
          throw const TikumApiException(
            409,
            'Only a pending invitation can be declined.',
          );
        }
        inv['status'] = 'declined';
      case 'pending':
        // Undo of a decline.
        if (current != 'declined') {
          throw const TikumApiException(
            409,
            'Only a declined invitation can be restored.',
          );
        }
        inv['status'] = 'pending';
      default:
        throw const TikumApiException(
          400,
          'status must be accepted, declined or pending.',
        );
    }
    return _sessionJson(session);
  }

  // ------------------------------------------------------------ host helpers

  int _int(Object? value) => (value as num?)?.toInt() ?? 0;

  /// One body value as it is stored: times as ISO 8601 with +07:00, numbers
  /// as int, blank text as null.
  Object? _normalize(String key, Object? value) {
    if (value == null) return null;
    if (_timeColumns.contains(key)) {
      final time = value is DateTime ? value : DateTime.tryParse('$value');
      if (time == null) {
        throw TikumApiException(422, 'Invalid time for $key.');
      }
      return jakartaIso(time);
    }
    if (_intColumns.contains(key)) {
      final number = value is num ? value.toInt() : int.tryParse('$value');
      if (number == null) {
        throw TikumApiException(422, 'Invalid number for $key.');
      }
      return number;
    }
    if (key == 'auto_cancel') {
      if (value is bool) return value;
      throw const TikumApiException(422, 'auto_cancel must be true or false.');
    }
    if (value is String) {
      final text = value.trim();
      return text.isEmpty ? null : text;
    }
    return value;
  }

  bool _same(String key, Object? a, Object? b) {
    if (a == null || b == null) return a == b;
    if (_timeColumns.contains(key)) return _t(a).isAtSameMomentAs(_t(b));
    return a == b;
  }

  /// Copies the known columns of [body] into [row]. A new start time without
  /// a new deadline (or with an end before it) lets [_fillDefaults] derive
  /// them again.
  void _applyBody(_Row row, _Row body) {
    for (final key in _bodyColumns) {
      if (body.containsKey(key)) row[key] = _normalize(key, body[key]);
    }
    if (body['start_time'] != null) {
      final start = _t(row['start_time']);
      if (body['confirmation_deadline'] == null) {
        row['confirmation_deadline'] = null;
      }
      final end = row['end_time'];
      if (body['end_time'] == null && end != null && !_t(end).isAfter(start)) {
        row['end_time'] = null;
      }
    }
  }

  /// Form defaults for missing values (drafts may be saved half-filled).
  void _fillDefaults(_Row row) {
    row['fee_type'] ??= 'free';
    if (row['fee_type'] == 'free') {
      row['fee_amount'] = 0;
    } else {
      row['fee_amount'] ??= 0;
    }
    // A draft keeps them null, and its deadline, as on the API.
    final isDraft = row['status'] == 'draft';
    if (!isDraft) {
      row['min_participants'] ??= 4;
      row['max_participants'] ??= 8;
    }
    row['reserved_slots'] ??= 0;
    row['privacy'] ??= 'open';
    row['auto_cancel'] ??= false;
    if (row['start_time'] == null) {
      // Tomorrow 19:00 in Asia/Jakarta.
      final j = toJakarta(tikumNow());
      final start = DateTime.utc(
        j.year,
        j.month,
        j.day + 1,
        19,
      ).subtract(jakartaOffset);
      row['start_time'] = jakartaIso(start);
    }
    final start = _t(row['start_time']);
    row['end_time'] ??= jakartaIso(start.add(const Duration(hours: 2)));
    if (!isDraft) {
      row['confirmation_deadline'] ??= jakartaIso(
        start.subtract(const Duration(hours: 1)),
      );
    }
  }

  void _checkDeadline(_Row row) {
    final start = _t(row['start_time']);
    final deadline = _t(row['confirmation_deadline']);
    if (deadline.isAfter(start.subtract(const Duration(hours: 1)))) {
      throw const TikumApiException(
        422,
        'The confirmation deadline must be at least 1 hour before the start.',
      );
    }
    if (!deadline.isAfter(tikumNow())) {
      throw const TikumApiException(422, deadlinePassedMessage);
    }
  }

  /// The checks of the create form (Figma 6a) for a session that is
  /// published (status open), in the order of the form.
  void _validateForPublish(_Row row) {
    _checkName(row);
    final categoryId = row['category_id'];
    if (categoryId == null || !_categories.any((c) => c['id'] == categoryId)) {
      throw const TikumApiException(
        422,
        'Choose a category so people can find it',
      );
    }
    _checkCustomCategory(row);
    final areaId = row['area_id'];
    if (row['place_name'] == null ||
        areaId == null ||
        !_areas.any((a) => a['id'] == areaId)) {
      throw const TikumApiException(422, 'Add where the session happens');
    }
    final start = _t(row['start_time']);
    if (isStartTooSoon(start)) {
      throw const TikumApiException(422, startTooSoonMessage);
    }
    if (!_t(row['end_time']).isAfter(start)) {
      throw const TikumApiException(
        422,
        'The end time must be after the start time.',
      );
    }
    _checkMinMax(row);
    final max = _int(row['max_participants']);
    final reserved = _int(row['reserved_slots']);
    if (reserved < 0 || reserved >= max) {
      throw const TikumApiException(
        422,
        'Reserved spots must leave room for you and other participants.',
      );
    }
    final feeType = row['fee_type'];
    if (feeType != 'free' &&
        feeType != 'per_person' &&
        feeType != 'split_total') {
      throw const TikumApiException(
        422,
        'fee_type must be free, per_person or split_total.',
      );
    }
    _checkFee(row);
    if (!const ['open', 'request', 'friend_only'].contains(row['privacy'])) {
      throw const TikumApiException(
        422,
        'privacy must be open, request or friend_only.',
      );
    }
    _checkDeadline(row);
  }

  // The `open` rules that also hold for an edit (sessions.md § Validation).

  void _checkName(_Row row) {
    final name = row['name'] as String?;
    if (name == null || name.isEmpty) {
      throw const TikumApiException(422, 'Give your session a name');
    }
    if (name.length > 80) {
      throw const TikumApiException(422, 'Use 80 characters or fewer.');
    }
  }

  /// Required (1–30 characters) for Others, null for any other category.
  void _checkCustomCategory(_Row row) {
    final others = _categories.any(
      (c) => c['id'] == row['category_id'] && c['slug'] == 'others',
    );
    final custom = row['custom_category'] as String?;
    if (others && (custom == null || custom.isEmpty || custom.length > 30)) {
      throw const TikumApiException(
        422,
        'Name the activity in 1 to 30 characters.',
      );
    }
    if (!others && custom != null) {
      throw const TikumApiException(
        422,
        'custom_category is only for the Others category.',
      );
    }
  }

  /// 2 ≤ min ≤ max ≤ 100.
  void _checkMinMax(_Row row) {
    final min = _int(row['min_participants']);
    final max = _int(row['max_participants']);
    if (min < 2) {
      throw const TikumApiException(422, 'The minimum must be at least 2.');
    }
    if (max > 100) {
      throw const TikumApiException(422, 'The maximum is 100.');
    }
    if (min > max) {
      throw const TikumApiException(
        422,
        "The minimum can't be more than the maximum.",
      );
    }
  }

  /// Free ⇒ 0, otherwise at least Rp1.000.
  void _checkFee(_Row row) {
    final fee = _int(row['fee_amount']);
    if (row['fee_type'] == 'free') {
      if (fee != 0) {
        throw const TikumApiException(
          422,
          'fee_amount must be 0 for a free session.',
        );
      }
    } else if (fee < 1000) {
      throw const TikumApiException(422, 'Enter a price of at least Rp1.000.');
    }
  }

  _Row _hostRow(String id) {
    final row = _sessionRow(id);
    if (row['host_id'] != _meId) {
      throw const TikumApiException(403, 'Only the host can do this.');
    }
    return row;
  }

  /// The session is published and has not ended, been cancelled or been
  /// rescheduled.
  void _checkActive(_Row row) {
    if (row['status'] == 'draft') {
      throw const TikumApiException(409, 'This session is still a draft.');
    }
    if (_isInactive(row) || _isEnded(row)) {
      throw const TikumApiException(
        409,
        'This session has ended, was cancelled or was rescheduled.',
      );
    }
  }

  /// The host is a joined participant of their own session.
  void _addHostParticipation(_Row row) {
    final id = row['id'] as String;
    if (_myParticipation(id) != null) return;
    _participations.add({
      'id': 'p-new-${_nextId++}',
      'session_id': id,
      'user_id': _meId,
      'status': 'joined',
      'joined_at': jakartaIso(tikumNow()),
      'attended': null,
    });
  }

  _Row? _participationOf(String sessionId, String userId) => _participations
      .where((p) => p['session_id'] == sessionId && p['user_id'] == userId)
      .firstOrNull;

  bool _inSession(_Row session, String userId) {
    if (session['host_id'] == userId) return true;
    final status = _participationOf(session['id'] as String, userId)?['status'];
    return status == 'joined' || status == 'pending';
  }

  void _expirePendingInvitations(String sessionId) {
    for (final inv in _invitations) {
      if (inv['session_id'] == sessionId && inv['status'] == 'pending') {
        inv['status'] = 'expired';
      }
    }
  }

  // ------------------------------------------------------------ host routes

  /// POST /sessions. Body = `sessions` columns; `status: draft` saves a
  /// draft (no checks), anything else publishes with status open.
  _Row _create(_Row body) {
    final isDraft = body['status'] == 'draft';
    final now = jakartaIso(tikumNow());
    final row = <String, Object?>{
      'id': body['id'] ?? 's-new-${_nextId++}',
      'host_id': _meId,
      for (final c in _bodyColumns) c: null,
      'status': isDraft ? 'draft' : 'open',
      'cancel_reason': null,
      'rescheduled_from_id': null,
      'created_at': now,
      // A restored draft keeps its "Edited ..." time.
      'updated_at': isDraft && body['updated_at'] is String
          ? body['updated_at']
          : now,
      'distance_km': null,
    };
    _applyBody(row, body);
    _fillDefaults(row);
    if (!isDraft) _validateForPublish(row);
    _sessions.add(row);
    if (!isDraft) _addHostParticipation(row);
    return _sessionJson(row);
  }

  /// My drafts, last edited first (scope=drafts).
  List<_Row> _draftRows() {
    DateTime edited(_Row s) => _t(s['updated_at'] ?? s['created_at']);
    return _sessions
        .where((s) => s['host_id'] == _meId && s['status'] == 'draft')
        .toList()
      ..sort((a, b) => edited(b).compareTo(edited(a)));
  }

  /// PATCH /sessions/{id}.
  ///
  /// Draft: any column; `status: open` publishes it (with the create
  /// checks); any other `status` is a 400 (sessions.md § Drafts).
  /// Published: an important change (`_isImportant`) saves nothing and is a
  /// 409 IMPORTANT_CHANGE (use reschedule); regular edits are saved in place
  /// after the `open` checks.
  _Row _patchSession(String id, _Row body) {
    final row = _hostRow(id);
    final now = jakartaIso(tikumNow());

    if (row['status'] == 'draft') {
      final copy = Map<String, Object?>.of(row);
      _applyBody(copy, body);
      _fillDefaults(copy);
      copy['updated_at'] = now;
      final status = body['status'];
      if (status != null && status != 'open') {
        throw const TikumApiException(
          400,
          'status can only be "open" on a draft.',
          code: 'VALIDATION_FAILED',
        );
      }
      final publish = status == 'open';
      if (publish) {
        _validateForPublish(copy);
        copy['status'] = 'open';
        copy['created_at'] = now;
      }
      row.addAll(copy);
      if (publish) _addHostParticipation(row);
      return _sessionJson(row);
    }

    _checkActive(row);
    final copy = Map<String, Object?>.of(row);
    for (final key in body.keys) {
      if (key == 'status') {
        if (body[key] != row['status']) {
          throw const TikumApiException(
            422,
            'Use cancel or reschedule to change the status.',
          );
        }
        continue;
      }
      if (_newSessionColumns.contains(key) || _inPlaceColumns.contains(key)) {
        copy[key] = _normalize(key, body[key]);
      }
    }
    for (final key in const [
      'fee_amount',
      'min_participants',
      'max_participants',
      'reserved_slots',
      'auto_cancel',
      'confirmation_deadline',
    ]) {
      copy[key] ??= row[key];
    }
    if (body.keys.any((key) => _isImportant(key, copy, row))) {
      throw const TikumApiException(
        409,
        'These changes create a new session.',
        code: 'IMPORTANT_CHANGE',
      );
    }

    _checkName(copy);
    _checkCustomCategory(copy);
    _checkFee(copy);
    _checkMinMax(copy);
    final max = _int(copy['max_participants']);
    final reserved = _int(copy['reserved_slots']);
    if (_joinedUserIds(id).length + reserved > max) {
      throw const TikumApiException(
        422,
        'Not enough free spots for that many reserved spots.',
      );
    }
    if (!_same(
      'confirmation_deadline',
      copy['confirmation_deadline'],
      row['confirmation_deadline'],
    )) {
      _checkDeadline(copy);
    }

    row.addAll(copy);
    row['updated_at'] = now;
    return _sessionJson(row);
  }

  /// A change participants didn't agree to (sessions.md § Published
  /// sessions, api/src/sessions/domain/session.ts). A field sent with its
  /// current value is unchanged.
  bool _isImportant(String key, _Row after, _Row before) {
    if (_same(key, after[key], before[key])) return false;
    int n(_Row r) => _int(r[key]);
    return switch (key) {
      'fee_type' => after[key] != 'free',
      'fee_amount' => n(after) > n(before),
      'max_participants' || 'reserved_slots' => n(after) < n(before),
      'min_participants' =>
        n(after) > n(before) || after['fee_type'] == 'split_total',
      'confirmation_deadline' => _t(after[key]).isBefore(_t(before[key])),
      _ => _newSessionColumns.contains(key),
    };
  }

  /// DELETE /sessions/{id}: drafts only. Returns the POST /sessions body
  /// that restores the draft (Undo).
  Object? _deleteDraft(String id) {
    final row = _hostRow(id);
    if (row['status'] != 'draft') {
      throw const TikumApiException(
        409,
        'Only drafts can be deleted. Cancel the session instead.',
      );
    }
    _sessions.remove(row);
    return null; // 204
  }

  /// POST /sessions/{id}/reschedule {start_time, end_time,
  /// confirmation_deadline, auto_cancel, ...any other column to change}.
  ///
  /// Creates a new session copied from the old one with
  /// rescheduled_from_id, marks the old one rescheduled, and invites every
  /// previous participant except the host, and every pending invitee
  /// (source reschedule).
  _Row _reschedule(String id, _Row body) {
    final old = _hostRow(id);
    _checkActive(old);
    final startValue = _normalize('start_time', body['start_time']);
    if (startValue == null) {
      throw const TikumApiException(422, 'Pick a new start time.');
    }
    final start = _t(startValue);
    if (isStartTooSoon(start)) {
      throw const TikumApiException(422, startTooSoonMessage);
    }
    final duration = _t(old['end_time']).difference(_t(old['start_time']));
    final now = jakartaIso(tikumNow());

    final row = Map<String, Object?>.of(old)
      ..remove('variant_of')
      ..remove('sample_now');
    for (final key in _bodyColumns) {
      if (body.containsKey(key)) row[key] = _normalize(key, body[key]);
    }
    if (body['end_time'] == null) {
      row['end_time'] = jakartaIso(start.add(duration));
    }
    if (body['confirmation_deadline'] == null) {
      row['confirmation_deadline'] = jakartaIso(
        start.subtract(const Duration(hours: 1)),
      );
    }
    row['auto_cancel'] ??= old['auto_cancel'] ?? false;
    row.addAll({
      'id': 's-new-${_nextId++}',
      'status': 'open',
      'cancel_reason': null,
      'rescheduled_from_id': id,
      'created_at': now,
      'updated_at': now,
    });
    _fillDefaults(row);
    _validateForPublish(row);

    old['status'] = 'rescheduled';
    final pending = [
      for (final inv in _invitations)
        if (inv['session_id'] == id && inv['status'] == 'pending')
          inv['user_id'] as String,
    ];
    _expirePendingInvitations(id);
    _sessions.add(row);
    _addHostParticipation(row);
    final newId = row['id'] as String;
    for (final userId in {..._joinedUserIds(id), ...pending}) {
      if (userId == old['host_id']) continue;
      _invitations.add({
        'id': 'inv-new-${_nextId++}',
        'session_id': newId,
        'user_id': userId,
        'source': 'reschedule',
        'status': 'pending',
        'sent_at': now,
      });
    }
    return _sessionJson(row);
  }

  /// POST /sessions/{id}/cancel {reason} (required).
  _Row _cancel(String id, _Row body) {
    final row = _hostRow(id);
    _checkActive(row);
    final raw = body['reason'];
    final reason = raw is String ? raw.trim() : '';
    if (reason.isEmpty) {
      throw const TikumApiException(422, 'Add a reason for the participants.');
    }
    row['status'] = 'cancelled';
    row['cancel_reason'] = reason;
    _expirePendingInvitations(id);
    return _sessionJson(row);
  }

  /// PATCH /sessions/{id}/participants/{user_id} {status}: `joined`
  /// approves a pending request (409 when full or after the deadline),
  /// `rejected` declines it. Answers the Participant.
  _Row _respondToRequest(String id, String userId, _Row body) {
    final row = _hostRow(id);
    final p =
        _participationOf(id, userId) ??
        (throw TikumApiException(
          404,
          'Not found: /sessions/$id/participants/$userId',
        ));
    final current = p['status'];
    switch (body['status']) {
      case 'joined':
        if (current != 'pending') {
          throw const TikumApiException(
            409,
            'This request was already answered.',
          );
        }
        _checkActive(row);
        if (_isFull(row)) {
          throw const TikumApiException(
            409,
            "Session is full, so you can't approve requests.",
          );
        }
        if (_isPastDeadline(row)) {
          throw const TikumApiException(
            409,
            'The confirmation deadline has passed.',
          );
        }
        p['status'] = 'joined';
        p['joined_at'] = jakartaIso(tikumNow());
      case 'rejected':
        if (current != 'pending') {
          throw const TikumApiException(
            409,
            'Only a pending request can be declined.',
          );
        }
        p['status'] = 'rejected';
      default:
        throw const TikumApiException(
          400,
          'status must be joined or rejected.',
        );
    }
    return _participantJson(p, row['host_id'] as String);
  }

  /// PUT /sessions/{id}/attendance {attended: {user_id: bool}}. Allowed from
  /// the start until 48 hours after the end (the session's own "now").
  _Row _saveAttendance(String id, _Row body) {
    final row = _hostRow(id);
    final list = body['attendance'];
    if (list is! List) {
      throw const TikumApiException(
        400,
        'attendance must be a list of {user_id, attended}.',
        code: 'VALIDATION_FAILED',
      );
    }
    if (row['status'] != 'confirmed' && row['status'] != 'finished') {
      throw const TikumApiException(
        409,
        "This session didn't take place.",
        code: 'ATTENDANCE_WINDOW_CLOSED',
      );
    }
    final now = _now(row);
    final closes = _t(row['end_time']).add(const Duration(hours: 48));
    if (now.isBefore(_t(row['start_time'])) || now.isAfter(closes)) {
      throw const TikumApiException(
        409,
        'Attendance can only be changed from the start until 48 hours after '
        'the end.',
        code: 'ATTENDANCE_WINDOW_CLOSED',
      );
    }
    final updates = <(_Row, bool?)>[];
    for (final entry in list) {
      final e = entry is Map ? entry : const {};
      final value = e['attended'];
      final p = _participationOf(id, '${e['user_id']}');
      if ((value != null && value is! bool) ||
          p == null ||
          p['status'] != 'joined' ||
          e['user_id'] == row['host_id']) {
        throw TikumApiException(
          400,
          'Only joined participants can be marked: ${e['user_id']}.',
          code: 'VALIDATION_FAILED',
        );
      }
      updates.add((p, value as bool?));
    }
    for (final (p, value) in updates) {
      p['attended'] = value;
    }
    final hostId = row['host_id'] as String;
    return {
      'items': [for (final (p, _) in updates) _participantJson(p, hostId)],
    };
  }

  /// POST /sessions/{id}/invitations {user_ids}: the host invites friends
  /// (source friend). People already in the session or already invited
  /// are skipped; answers the invitations created.
  _Row _invite(String id, _Row body) {
    final row = _hostRow(id);
    final ids = body['user_ids'];
    if (ids is! List ||
        ids.isEmpty ||
        ids.length > 20 ||
        ids.toSet().length != ids.length) {
      throw const TikumApiException(
        400,
        'user_ids must be 1-20 distinct ids.',
        code: 'VALIDATION_FAILED',
      );
    }
    _checkActive(row);
    final notFriends = [
      for (final u in ids)
        if (u == _meId || !_isFriend('$u')) '$u',
    ];
    if (notFriends.isNotEmpty) {
      throw const TikumApiException(
        403,
        'You can only invite your friends.',
        code: 'NOT_FRIENDS',
      );
    }
    final created = <_Row>[];
    for (final u in ids) {
      final userId = '$u';
      final pending = _invitations.any(
        (i) =>
            i['session_id'] == id &&
            i['user_id'] == userId &&
            i['status'] == 'pending',
      );
      if (pending || _inSession(row, userId)) continue;
      final inv = <String, Object?>{
        'id': 'inv-new-${_nextId++}',
        'session_id': id,
        'user_id': userId,
        'source': 'friend',
        'status': 'pending',
        'sent_at': jakartaIso(tikumNow()),
      };
      _invitations.add(inv);
      created.add(inv);
    }
    return {
      'items': [for (final inv in created) _invitationJson(inv, row)],
    };
  }

  // ------------------------------------------------------------ people lists

  bool _areFriends(String a, String b) => _friendships.any(
    (f) =>
        f['status'] == 'accepted' &&
        ((f['requester_id'] == a && f['addressee_id'] == b) ||
            (f['requester_id'] == b && f['addressee_id'] == a)),
  );

  /// My friends who are also [userId]'s friends.
  List<_Row> _mutualFriends(String userId) => _people
      .where(
        (p) =>
            p['id'] != userId &&
            _isFriend(p['id'] as String) &&
            _areFriends(p['id'] as String, userId),
      )
      .toList();

  int _mutualFriendCount(String userId) => _mutualFriends(userId).length;

  /// GET /sessions/{id}/participants (participation.md): {joined,
  /// requests, invited, reserved_slots, max_participants, joined_count}.
  /// Requests and invitations are only sent to the host.
  /// Participant (objects.md § Participant) of participation [p].
  _Row _participantJson(_Row p, String hostId) {
    final userId = p['user_id'] as String;
    final person = _person(userId);
    return {
      'user': _summaryJson(userId),
      'status': p['status'],
      'joined_at': p['joined_at'],
      'attended': p['attended'],
      'is_host': userId == hostId,
      'attendance': {
        'attended_count': _int(person?['attended_count']),
        'recorded_count': _int(person?['joined_count']),
      },
      'mutual_friends_count': userId == _meId ? 0 : _mutualFriendCount(userId),
    };
  }

  _Row _participantsJson(_Row row) {
    final id = row['id'] as String;
    final hostId = row['host_id'] as String;
    final isHost = hostId == _meId;
    DateTime at(_Row p) => _t(p['joined_at'] ?? row['created_at']);
    final rows = _participations.where((p) => p['session_id'] == id).toList()
      ..sort((a, b) => at(a).compareTo(at(b)));
    _Row entry(_Row p) => _participantJson(p, hostId);

    final joined = rows.where((p) => p['status'] == 'joined').toList();
    return {
      'joined': [
        for (final p in joined)
          if (p['user_id'] == hostId) entry(p),
        for (final p in joined)
          if (p['user_id'] != hostId) entry(p),
      ],
      'requests': isHost
          ? [
              for (final p in rows)
                if (p['status'] == 'pending') entry(p),
            ]
          : <_Row>[],
      'invited': isHost
          ? [
              for (final inv in _invitations)
                if (inv['session_id'] == id && inv['status'] == 'pending')
                  {
                    'invitation': _invitationJson(inv, row),
                    'user': _summaryJson(inv['user_id'] as String),
                  },
            ]
          : <_Row>[],
      'reserved_slots': _int(row['reserved_slots']),
      'max_participants': _int(row['max_participants']),
      'joined_count': joined.length,
    };
  }

  /// SessionSummary (objects.md § SessionSummary). Sample covers are asset
  /// paths, shown as they are.
  _Row _sessionSummaryJson(_Row row) => {
    'id': row['id'],
    'name': row['name'],
    'status': row['status'],
    'category': row['category_id'] == null
        ? null
        : _categoryJson(_categoryById(row['category_id'])),
    'custom_category': row['custom_category'],
    'start_time': row['start_time'],
    'end_time': row['end_time'],
    'place_name': row['place_name'],
    'area': row['area_id'] == null
        ? null
        : _areaJson(_areaById(row['area_id'])),
    'cover_photo_url': row['cover_photo_path'],
  };

  /// An `open` or `confirmed` session starting after now, not a variant.
  bool _isUpcoming(_Row s) =>
      !_isVariant(s) &&
      (s['status'] == 'open' || s['status'] == 'confirmed') &&
      _t(s['start_time']).isAfter(tikumNow());

  /// The soonest upcoming session [userId] hosts or joined (Friendship
  /// `next_session`), or null.
  _Row? _nextSessionOf(String userId) {
    final rows =
        _sessions
            .where(
              (s) =>
                  _isUpcoming(s) &&
                  (s['host_id'] == userId ||
                      _joinedUserIds(s['id'] as String).contains(userId)),
            )
            .toList()
          ..sort(_byStart);
    return rows.firstOrNull;
  }

  // ------------------------------------------------------------ location

  /// Approximate kecamatan centres for the sample geo answers (the API uses
  /// PostGIS on `areas.center`).
  static const Map<String, GeoPoint> _districtCenters = {
    '31.74.06': (lat: -6.2900, lng: 106.7930),
    '36.71.06': (lat: -6.2290, lng: 106.7110),
    '36.03.23': (lat: -6.3300, lng: 106.6300),
    '31.74.07': (lat: -6.2440, lng: 106.8000),
    '31.74.05': (lat: -6.2450, lng: 106.7780),
    '36.03.28': (lat: -6.2360, lng: 106.6140),
    '31.74.03': (lat: -6.2430, lng: 106.8280),
    '36.74.03': (lat: -6.2650, lng: 106.7100),
    '36.74.01': (lat: -6.3100, lng: 106.6800),
    '36.74.02': (lat: -6.2450, lng: 106.6600),
    '31.71.07': (lat: -6.2050, lng: 106.8150),
    '31.74.01': (lat: -6.2260, lng: 106.8530),
    '36.74.04': (lat: -6.3080, lng: 106.7450),
    '31.74.10': (lat: -6.2550, lng: 106.7550),
    '31.72.06': (lat: -6.1600, lng: 106.9050),
  };

  /// A sample area's centre: its kecamatan centre, nudged by its id so the
  /// areas of one kecamatan don't share a point.
  GeoPoint _areaCenter(_Row a) {
    final c =
        _districtCenters[a['district_code']] ?? (lat: -6.2615, lng: 106.8106);
    final id = _int(a['id']);
    return (
      lat: c.lat + ((id % 5) - 2) * 0.004,
      lng: c.lng + ((id % 3) - 1) * 0.004,
    );
  }

  /// Distance in km (equirectangular; fine at city scale).
  static double _km(GeoPoint a, GeoPoint b) {
    final x =
        (b.lng - a.lng) *
        math.pi /
        180 *
        math.cos((a.lat + b.lat) / 2 * math.pi / 180);
    final y = (b.lat - a.lat) * math.pi / 180;
    return math.sqrt(x * x + y * y) * 6371;
  }

  /// The required `lat`/`lng` params (400 when missing or out of range).
  GeoPoint _pointParam(Map<String, String> params) {
    final lat = double.tryParse(params['lat'] ?? '');
    final lng = double.tryParse(params['lng'] ?? '');
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
      throw const TikumApiException(400, 'lat and lng are required.');
    }
    return (lat: lat, lng: lng);
  }

  /// GET /areas/nearby: the areas nearest [p] (1-6, default 6), each with
  /// `distance_km`.
  List<_Row> _nearbyAreas(GeoPoint p, [String? limit]) {
    final n = (int.tryParse(limit ?? '') ?? 6).clamp(1, 6);
    final sorted = [
      ..._areas,
    ]..sort((a, b) => _km(p, _areaCenter(a)).compareTo(_km(p, _areaCenter(b))));
    return [
      for (final a in sorted.take(n))
        {
          ..._areaJson(a),
          'distance_km': double.parse(
            _km(p, _areaCenter(a)).toStringAsFixed(1),
          ),
        },
    ];
  }

  /// The sample venues ([_samplePlaces] and every published session's
  /// venue), each with a sample place id; a venue's pin is its area centre.
  List<_Row> _venues() {
    final seen = <String>{};
    final all = <_Row>[];
    void add(String name, String address, Object? secondary, Object? areaId) {
      final area = _areas.where((a) => a['id'] == areaId).firstOrNull;
      if (area == null || !seen.add(name.toLowerCase())) return;
      all.add({
        'place_id': 'sample-place-${all.length + 1}',
        'name': name,
        'address': address,
        'secondary_text': secondary ?? address,
        'area': area,
      });
    }

    for (final p in _samplePlaces) {
      add(
        p['name'] as String,
        p['address'] as String,
        p['secondary_text'],
        p['area_id'],
      );
    }
    final venues =
        _sessions
            .where(
              (s) =>
                  !_isVariant(s) &&
                  s['status'] != 'draft' &&
                  s['place_name'] is String,
            )
            .toList()
          ..sort(
            (a, b) => (a['place_name'] as String).compareTo(
              b['place_name'] as String,
            ),
          );
    for (final s in venues) {
      add(
        s['place_name'] as String,
        s['address'] as String? ?? '',
        null,
        s['area_id'],
      );
    }
    return all;
  }

  /// GET /places/autocomplete?q=&session_token= (reference-data.md).
  _Row _placeAutocomplete(Map<String, String> params) {
    final q = (params['q'] ?? '').trim().toLowerCase();
    if (q.length < 3) {
      throw const TikumApiException(400, 'q needs at least 3 characters.');
    }
    if ((params['session_token'] ?? '').isEmpty) {
      throw const TikumApiException(400, 'session_token is required.');
    }
    bool matches(_Row v) => [
      v['name'] as String,
      v['address'] as String,
      (v['area'] as _Row)['name'] as String,
    ].any((f) => f.toLowerCase().contains(q));
    return {
      'items': [
        for (final v in _venues())
          if (matches(v))
            {
              'place_id': v['place_id'],
              'primary_text': v['name'],
              'secondary_text': v['secondary_text'],
            },
      ],
      'attribution': 'powered_by_google',
    };
  }

  /// GET /places/{place_id}: the venue, its pin and its area.
  _Row _placeDetails(String placeId) {
    final v =
        _venues().where((v) => v['place_id'] == placeId).firstOrNull ??
        (throw TikumApiException(404, 'Not found: /places/$placeId'));
    final area = v['area'] as _Row;
    final location = _areaCenter(area);
    return {
      'place_id': placeId,
      'name': v['name'],
      'address': v['address'],
      'location': geoPointToJson(location),
      'google_maps_uri':
          'https://maps.google.com/?q=${location.lat},${location.lng}',
      'area': _areaJson(area),
      'nearby_areas': _nearbyAreas(location),
    };
  }

  /// GET /places/reverse-geocode?lat=&lng=: the nearest sample area stands
  /// in for the geocoder's kelurahan.
  _Row _reverseGeocode(Map<String, String> params) {
    final nearby = _nearbyAreas(_pointParam(params));
    final area = nearby.firstOrNull;
    return {
      'address': area == null
          ? null
          : '${area['name']}, Kec. ${area['district']}, ${area['city']}',
      'area': area == null ? null : ({...area}..remove('distance_km')),
      'nearby_areas': nearby,
    };
  }
}
