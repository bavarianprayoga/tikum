import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../clock.dart';
import '../format.dart'
    show dayLabel, dayTimeLabel, daysFromToday, shortDateLabel;
import 'tikum_api.dart' show TikumApiException;

part 'sample_chats.dart';
part 'sample_social.dart';

typedef _Row = Map<String, Object?>;

/// Error text when a new start time is not after now (create, reschedule).
const String pastTimeMessage =
    'This time has already passed. Pick a time after now.';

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

/// Edits of an existing session that are saved in place (Figma 10a).
const Set<String> _inPlaceColumns = {
  'name',
  'description',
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
  'custom_category',
  'area_id',
  'place_name',
  'address',
  'start_time',
  'end_time',
  'fee_type',
  'privacy',
};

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
/// routes of Tabel 3.37 that the app needs, computes the derived fields
/// (joined_count, my_participation_status, friends_going, is_friend, ...)
/// from the rows, and applies join / leave / invitation and host mutations
/// (create, edit, reschedule, cancel, approve, attendance, invite, drafts)
/// in memory.
///
/// Sample-only row fields: `distance_km` (stands in for PostGIS),
/// `replace_note`, `variant_of` (a Figma state variant such as "s4-full",
/// hidden from every list), `sample_now` (the "now" of a variant),
/// `edited_at` (last save of a draft), `next_session_label` on people and
/// `near_ids` on areas. GET /places and GET /areas are sample-only routes
/// for the location picker.
class SampleBackend {
  SampleBackend({Future<String> Function(String key)? loadAsset})
    : _loadAsset = loadAsset ?? rootBundle.loadString {
    // ponytail: global pin; it goes away with this class when the real API
    // client replaces it, and the app falls back to the device clock.
    tikumClock = () => sampleNow;
  }

  /// The sample data is written around one fixed moment: Friday 14 November
  /// 2025, 19:30 Asia/Jakarta = 12:30 UTC (the Figma calendar shows "Today,
  /// Fri 14 Nov").
  static final DateTime sampleNow = DateTime.utc(2025, 11, 14, 12, 30);

  final Future<String> Function(String key) _loadAsset;
  Future<void>? _loading;

  late _Row _me;
  String? _email;
  late List<int> _interestIds;
  late List<_Row> _people;
  late List<_Row> _categories;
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

    final me = Map<String, Object?>.from(await read('me') as Map);
    _me = Map<String, Object?>.from(me['profile'] as Map);
    _email = me['email'] as String?;
    _interestIds = [
      for (final r in rows(me['user_interests']))
        (r['category_id'] as num).toInt(),
    ];

    _people = rows(await read('people'));
    _categories = rows(await read('categories'));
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
      case ('GET', ['me']):
        return _meJson();
      case ('PATCH', ['me']):
        return _patchMe(data);
      case ('GET', ['me', 'sessions']):
        return params['status'] == 'draft' ? _drafts() : _mySessions();
      case ('GET', ['categories']):
        return _categories.map(_categoryJson).toList();
      case ('GET', ['home']):
        return _home();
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
        return _leave(id);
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
        return params['requests'] == 'true'
            ? _social.friendRequests()
            : _friends(params);
      case ('POST', ['friends']):
        return _social.sendFriendRequest(data);
      case ('PATCH', ['friends', final id]):
        return _social.patchFriendship(id, data);
      case ('DELETE', ['friends', final id]):
        return _social.deleteFriendship(id);
      case ('GET', ['users']):
        return _social.searchUsers(params);
      case ('GET', ['users', 'suggestions']):
        return _social.suggestionList();
      case ('GET', ['users', final id]):
        return _social.userProfile(id);
      case ('GET', ['notifications']):
        return _social.notificationsTab(params);
      case ('PATCH', ['notifications', final id]):
        return _social.patchNotification(id, data);
      case ('GET', ['me', 'notification-settings']):
        return _social.settingsJson();
      case ('PUT', ['me', 'notification-settings']):
        return _social.putSettings(
          body is List ? <String, Object?>{'settings': body} : data,
        );
      case ('POST', ['me', 'password']):
        return _social.changePassword(data);
      case ('DELETE', ['me']):
        return _social.deleteAccount();
      case ('GET', ['blocks']):
        return _social.blockList();
      case ('POST', ['blocks']):
        return _social.block(data);
      case ('DELETE', ['blocks', final userId]):
        return _social.unblock(userId);
      case ('POST', ['reports']):
        return _social.createReport(data);
      case ('POST', ['feedback']):
        return {'ok': true}; // Sample: accepted, not stored.
      case ('GET', ['places']):
        return _places(params);
      case ('GET', ['areas']):
        return _areasNear(params);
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

  /// Per-person fee range in rupiah: (low, high).
  (int, int) _feeRange(_Row s) {
    final amount = (s['fee_amount'] as num?)?.toInt() ?? 0;
    switch (s['fee_type']) {
      case 'free':
        return (0, 0);
      case 'split_total':
        final max = (s['max_participants'] as num).toInt();
        final min = (s['min_participants'] as num).toInt();
        return (
          max > 0 ? amount ~/ max : amount,
          min > 0 ? amount ~/ min : amount,
        );
      default:
        return (amount, amount);
    }
  }

  int _byStart(_Row a, _Row b) =>
      _t(a['start_time']).compareTo(_t(b['start_time']));

  // ------------------------------------------------------------ JSON

  _Row _categoryJson(_Row c) => Map<String, Object?>.of(c);

  _Row _areaJson(_Row a) => {
    'id': a['id'],
    'name': a['name'],
    'district': a['district'],
    'city': a['city'],
  };

  _Row _profileJson(String id) {
    final p = _person(id);
    if (p == null) {
      return {
        'id': id,
        'name': 'Unknown',
        'username': 'unknown',
        'photo_path': null,
        'is_friend': false,
      };
    }
    return {
      'id': p['id'],
      'name': p['name'],
      'username': p['username'],
      'photo_path': p['photo_path'],
      'is_friend': _isFriend(id),
      'attended_count': p['attended_count'],
      'joined_count': p['joined_count'],
      'hosted_count': p['hosted_count'],
    };
  }

  String _firstName(String userId) {
    final name = (_person(userId)?['name'] as String?) ?? '';
    return name.trim().split(RegExp(r'\s+')).first;
  }

  _Row _invitationJson(_Row inv, _Row session) => {
    'id': inv['id'],
    'session_id': inv['session_id'],
    'source': inv['source'],
    'status': inv['status'],
    'sent_at': inv['sent_at'],
    'valid_until': session['confirmation_deadline'],
    'invited_by': inv['source'] == 'friend'
        ? _profileJson(session['host_id'] as String)
        : null,
  };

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

    final friendsGoing = [
      for (final u in joinedIds)
        if (u != _meId && u != hostId && _isFriend(u)) _firstName(u),
    ];

    final invitation = _invitations
        .where((i) => i['session_id'] == id && i['user_id'] == _meId)
        .lastOrNull;

    final toRow = _sessions
        .where((s) => s['rescheduled_from_id'] == id && !_isVariant(s))
        .firstOrNull;
    final fromId = row['rescheduled_from_id'] as String?;
    final fromRow = fromId == null ? null : _findSession(fromId);

    return {
      'id': id,
      'host': _profileJson(hostId),
      'category': row['category_id'] == null
          ? null
          : _categoryJson(_categoryById(row['category_id'])),
      'area': row['area_id'] == null
          ? null
          : _areaJson(_areaById(row['area_id'])),
      for (final c in _sessionColumns) c: row[c],
      'distance_km': row['distance_km'],
      'joined_count': joinedIds.length,
      'my_participation_status': mine?['status'],
      'is_host': hostId == _meId,
      'friends_going': friendsGoing,
      'participants_preview': previewIds.map(_profileJson).toList(),
      'my_invitation': invitation == null
          ? null
          : _invitationJson(invitation, row),
      'rescheduled_to': toRow == null
          ? null
          : {'id': toRow['id'], 'start_time': toRow['start_time']},
      'rescheduled_from': fromRow == null
          ? null
          : {'id': fromRow['id'], 'start_time': fromRow['start_time']},
      'replace_note': row['replace_note'],
      'sample_now': row['sample_now'],
      'edited_at': row['edited_at'],
    };
  }

  _Row _meJson() {
    final areaId = _me['home_area_id'];
    return {
      'id': _me['id'],
      'username': _me['username'],
      'name': _me['name'],
      'email': _email,
      'photo_path': _me['photo_path'],
      'home_area': areaId == null ? null : _areaJson(_areaById(areaId)),
      'language': _me['language'],
      'text_size': _me['text_size'],
      'theme': _me['theme'],
      'message_permission': _me['message_permission'],
      'interests': [
        for (final c in _categories)
          if (_interestIds.contains(c['id'])) _categoryJson(c),
      ],
      'unread_notifications': _social.unreadTotal(),
      'attended_count': _me['attended_count'],
      'joined_count': _me['joined_count'],
      'hosted_count': _me['hosted_count'],
      'friends_count': _social.friendsCount(_meId),
    };
  }

  // ------------------------------------------------------------ routes

  static const Map<String, List<String>> _profileChoices = {
    'language': ['en', 'id'],
    'text_size': ['small', 'default', 'large', 'extra_large'],
    'theme': ['dark', 'light', 'system'],
    'message_permission': ['everyone', 'friends', 'nobody'],
  };

  /// PATCH /me {name, username, photo_path, interest_slugs, home_area_id,
  /// language, text_size, theme, message_permission}. Everything is checked
  /// before anything is saved; a username that someone else has is a 422
  /// with [usernameTakenError].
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
      final value = body['username'];
      var text = value is String ? value.trim().toLowerCase() : '';
      if (text.startsWith('@')) text = text.substring(1);
      if (text.isEmpty) {
        throw const TikumApiException(422, 'Choose a username.');
      }
      final taken = _people.any(
        (p) =>
            p['id'] != _meId &&
            (p['username'] as String?)?.toLowerCase() == text,
      );
      if (taken) throw const TikumApiException(422, usernameTakenError);
      username = text;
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
    int? areaId;
    if (body.containsKey('home_area_id')) {
      final value = body['home_area_id'];
      areaId = value is num ? value.toInt() : null;
      if (areaId == null || !_areas.any((a) => a['id'] == areaId)) {
        throw const TikumApiException(422, 'Choose a home area.');
      }
    }
    final photo = body['photo_path'];
    if (body.containsKey('photo_path') && photo != null && photo is! String) {
      throw const TikumApiException(422, 'photo_path must be text or null.');
    }

    final slugs = body['interest_slugs'];
    if (slugs is List) {
      _interestIds = [
        for (final c in _categories)
          if (slugs.contains(c['slug'])) (c['id'] as num).toInt(),
      ];
    }
    if (name != null) _me['name'] = name;
    if (username != null) _me['username'] = username;
    _me.addAll(choices);
    if (areaId != null) _me['home_area_id'] = areaId;
    if (body.containsKey('photo_path')) {
      final path = photo is String ? photo.trim() : '';
      _me['photo_path'] = path.isEmpty ? null : path;
    }
    return _meJson();
  }

  List<_Row> _mySessionRows() {
    final rows = _sessions.where((s) {
      if (_isVariant(s) || s['status'] == 'draft') return false;
      if (s['host_id'] == _meId) return true;
      return _myParticipation(s['id'] as String)?['status'] == 'joined';
    }).toList()..sort(_byStart);
    return rows;
  }

  List<_Row> _mySessions() => _mySessionRows().map(_sessionJson).toList();

  _Row _home() {
    final happening = _mySessionRows().where(_isOngoing).firstOrNull;
    List<_Row> list(List<String> ids) => [
      for (final id in ids)
        if (_findSession(id) case final row?
            when !_social.hiddenSessionIds.contains(id))
          _sessionJson(row),
    ];
    final homeAreaId = _me['home_area_id'];
    final homeArea = homeAreaId == null
        ? 'you'
        : _areaById(homeAreaId)['name'] as String;

    return {
      'happening_now': happening == null ? null : _sessionJson(happening),
      'sections': [
        if (_interestIds.isNotEmpty)
          {
            'key': 'recommended',
            'title': 'Recommended for you',
            'subtitle': null,
            'sessions': list(const ['s2', 's3']),
          }
        else
          {
            'key': 'popular_near_you',
            'title': 'Popular near you',
            'subtitle': 'Sessions near $homeArea',
            'sessions': list(const ['s2', 's10']),
          },
        {
          'key': 'friends',
          'title': "Friends' sessions",
          'subtitle': null,
          'sessions': list(const ['s4', 's6']),
        },
        {
          'key': 'hosts_joined',
          'title': "From hosts you've joined",
          'subtitle': null,
          'sessions': list(const ['s7', 's8']),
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

  _Row _search(Map<String, String> params) {
    String? param(String key) {
      final v = params[key]?.trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    final q = param('q')?.toLowerCase();
    final categorySlug = param('category');
    final date = param('date');
    final startMin = _minutes(param('start_time'));
    final endMin = _minutes(param('end_time'));
    final maxKm = double.tryParse(param('max_distance_km') ?? '');
    final areaId = int.tryParse(param('area_id') ?? '');
    final minFee = int.tryParse(param('min_fee') ?? '');
    final maxFee = int.tryParse(param('max_fee') ?? '');
    final hasSlots = param('has_slots') == 'true';

    final rows = _sessions.where((s) {
      if (_isVariant(s) || s['host_id'] == _meId) return false;
      if (_isInactive(s) || _isEnded(s)) return false;
      if (_social.hiddenSessionIds.contains(s['id'])) return false;

      final category = _categoryById(s['category_id']);
      if (categorySlug != null && category['slug'] != categorySlug) {
        return false;
      }
      if (q != null) {
        final area = _areaById(s['area_id']);
        final fields = [
          s['name'],
          category['name'],
          s['custom_category'],
          s['place_name'],
          area['name'],
        ].whereType<String>().map((f) => f.toLowerCase());
        if (!fields.any((f) => f.contains(q))) return false;
      }

      final start = toJakarta(_t(s['start_time']));
      if (date != null && _dateKey(start) != date) return false;
      final minuteOfDay = start.hour * 60 + start.minute;
      if (startMin != null && minuteOfDay < startMin) return false;
      if (endMin != null && minuteOfDay > endMin) return false;

      final km = (s['distance_km'] as num?)?.toDouble();
      if (maxKm != null && (km == null || km > maxKm)) return false;
      if (areaId != null && (s['area_id'] as num?)?.toInt() != areaId) {
        return false;
      }

      final (low, high) = _feeRange(s);
      if (minFee != null && high < minFee) return false;
      if (maxFee != null && low > maxFee) return false;

      if (hasSlots && _isFull(s)) return false;
      return true;
    }).toList()..sort(_byStart);

    return {'total': rows.length, 'sessions': rows.map(_sessionJson).toList()};
  }

  void _checkJoinable(_Row s) {
    if (_isInactive(s)) {
      throw const TikumApiException(409, 'This session is not taking place.');
    }
    if (_isEnded(s)) {
      throw const TikumApiException(409, 'This session has ended.');
    }
    if (_isPastDeadline(s)) {
      throw const TikumApiException(
        409,
        'The confirmation deadline has passed.',
      );
    }
    if (_isFull(s)) {
      throw const TikumApiException(409, 'This session is full.');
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
    _checkJoinable(row);

    final String status;
    switch (row['privacy']) {
      case 'request':
        status = 'pending';
      case 'friend_only':
        if (!_isFriend(hostId)) {
          throw const TikumApiException(
            403,
            'Only friends of the host can join.',
          );
        }
        status = 'joined';
      default:
        status = 'joined';
    }
    _setParticipation(id, mine, status);
    return _sessionJson(row);
  }

  _Row _leave(String id) {
    final row = _sessionRow(id);
    if (row['host_id'] == _meId) {
      throw const TikumApiException(409, 'The host cannot leave.');
    }
    final mine = _myParticipation(id);
    final current = mine?['status'];
    if (mine == null || (current != 'joined' && current != 'pending')) {
      throw const TikumApiException(409, 'You are not in this session.');
    }
    if (_isPastDeadline(row) || _isEnded(row)) {
      throw const TikumApiException(
        409,
        'Leaving is closed after the confirmation deadline.',
      );
    }
    if (current == 'joined') {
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
          _checkJoinable(session);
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
    row['min_participants'] ??= 4;
    row['max_participants'] ??= 8;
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
    row['confirmation_deadline'] ??= jakartaIso(
      start.subtract(const Duration(hours: 1)),
    );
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
      throw const TikumApiException(
        422,
        'The confirmation deadline has already passed. Pick a later time.',
      );
    }
  }

  /// The checks of the create form (Figma 6a) for a session that is
  /// published (status open), in the order of the form.
  void _validateForPublish(_Row row) {
    if (row['name'] == null) {
      throw const TikumApiException(422, 'Give your session a name');
    }
    final categoryId = row['category_id'];
    if (categoryId == null || !_categories.any((c) => c['id'] == categoryId)) {
      throw const TikumApiException(
        422,
        'Choose a category so people can find it',
      );
    }
    final areaId = row['area_id'];
    if (row['place_name'] == null ||
        areaId == null ||
        !_areas.any((a) => a['id'] == areaId)) {
      throw const TikumApiException(422, 'Add where the session happens');
    }
    final start = _t(row['start_time']);
    if (!start.isAfter(tikumNow())) {
      throw const TikumApiException(422, pastTimeMessage);
    }
    if (!_t(row['end_time']).isAfter(start)) {
      throw const TikumApiException(
        422,
        'The end time must be after the start time.',
      );
    }
    final min = _int(row['min_participants']);
    final max = _int(row['max_participants']);
    if (min < 1) {
      throw const TikumApiException(422, 'The minimum must be at least 1.');
    }
    if (min > max) {
      throw const TikumApiException(
        422,
        "The minimum can't be more than the maximum.",
      );
    }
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
    if (feeType != 'free' && _int(row['fee_amount']) <= 0) {
      throw const TikumApiException(422, 'Enter a price above Rp0.');
    }
    if (!const ['open', 'request', 'friend_only'].contains(row['privacy'])) {
      throw const TikumApiException(
        422,
        'privacy must be open, request or friend_only.',
      );
    }
    _checkDeadline(row);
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
      'id': 's-new-${_nextId++}',
      'host_id': _meId,
      for (final c in _bodyColumns) c: null,
      'status': isDraft ? 'draft' : 'open',
      'cancel_reason': null,
      'rescheduled_from_id': null,
      'created_at': now,
      // A restored draft keeps its "Edited ..." time.
      'edited_at': isDraft && body['edited_at'] is String
          ? body['edited_at']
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

  /// GET /me/sessions?status=draft: my drafts, last edited first.
  List<_Row> _drafts() {
    DateTime edited(_Row s) => _t(s['edited_at'] ?? s['created_at']);
    final rows =
        _sessions
            .where((s) => s['host_id'] == _meId && s['status'] == 'draft')
            .toList()
          ..sort((a, b) => edited(b).compareTo(edited(a)));
    return rows.map(_sessionJson).toList();
  }

  /// PATCH /sessions/{id}.
  ///
  /// Draft: any column; it is published (status open, with the create
  /// checks) unless the body says `status: draft`.
  /// Published: only the in-place edits of Figma 10a. The price and the
  /// minimum can only decrease, the maximum and reserved spots can only
  /// increase. Changing a "NEW SESSION" field is a 422 (use reschedule),
  /// except switching the fee type to free.
  _Row _patchSession(String id, _Row body) {
    final row = _hostRow(id);
    final now = jakartaIso(tikumNow());

    if (row['status'] == 'draft') {
      final copy = Map<String, Object?>.of(row);
      _applyBody(copy, body);
      _fillDefaults(copy);
      copy['edited_at'] = now;
      final publish = body['status'] != 'draft';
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
      if (_newSessionColumns.contains(key)) {
        final value = _normalize(key, body[key]);
        if (_same(key, value, row[key])) continue;
        if (key == 'fee_type' && value == 'free') {
          copy['fee_type'] = 'free';
          continue;
        }
        throw const TikumApiException(
          422,
          'Changing the category, time, location, fee type or privacy '
          'creates a new session. Use reschedule.',
        );
      }
      if (_inPlaceColumns.contains(key)) {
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
    if (copy['fee_type'] == 'free') copy['fee_amount'] = 0;

    if (copy['name'] == null) {
      throw const TikumApiException(422, 'Give your session a name');
    }
    if (copy['fee_type'] != 'free') {
      final fee = _int(copy['fee_amount']);
      if (fee > _int(row['fee_amount'])) {
        throw const TikumApiException(422, 'The price can only decrease.');
      }
      if (fee <= 0) {
        throw const TikumApiException(
          422,
          'Enter a price above Rp0, or switch the fee type to Free.',
        );
      }
    }
    final min = _int(copy['min_participants']);
    final max = _int(copy['max_participants']);
    final reserved = _int(copy['reserved_slots']);
    if (min > _int(row['min_participants'])) {
      throw const TikumApiException(422, 'The minimum can only decrease.');
    }
    if (min < 1) {
      throw const TikumApiException(422, 'The minimum must be at least 1.');
    }
    if (max < _int(row['max_participants'])) {
      throw const TikumApiException(422, 'The maximum can only increase.');
    }
    if (reserved < _int(row['reserved_slots'])) {
      throw const TikumApiException(422, 'Reserved spots can only increase.');
    }
    if (min > max) {
      throw const TikumApiException(
        422,
        "The minimum can't be more than the maximum.",
      );
    }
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
    row['edited_at'] = now;
    return _sessionJson(row);
  }

  /// DELETE /sessions/{id}: drafts only. Returns the POST /sessions body
  /// that restores the draft (Undo).
  _Row _deleteDraft(String id) {
    final row = _hostRow(id);
    if (row['status'] != 'draft') {
      throw const TikumApiException(
        409,
        'Only drafts can be deleted. Cancel the session instead.',
      );
    }
    _sessions.remove(row);
    return {
      for (final c in _bodyColumns) c: row[c],
      'status': 'draft',
      'edited_at': row['edited_at'],
    };
  }

  /// POST /sessions/{id}/reschedule {start_time, end_time,
  /// confirmation_deadline, auto_cancel, ...any other column to change}.
  ///
  /// Creates a new session copied from the old one with
  /// rescheduled_from_id, marks the old one rescheduled, and invites every
  /// previous participant except the host (source reschedule).
  _Row _reschedule(String id, _Row body) {
    final old = _hostRow(id);
    _checkActive(old);
    final startValue = _normalize('start_time', body['start_time']);
    if (startValue == null) {
      throw const TikumApiException(422, 'Pick a new start time.');
    }
    final start = _t(startValue);
    if (!start.isAfter(tikumNow())) {
      throw const TikumApiException(422, pastTimeMessage);
    }
    final duration = _t(old['end_time']).difference(_t(old['start_time']));
    final now = jakartaIso(tikumNow());

    final row = Map<String, Object?>.of(old)
      ..remove('variant_of')
      ..remove('sample_now')
      ..remove('replace_note');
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
      'edited_at': now,
    });
    _fillDefaults(row);
    _validateForPublish(row);

    old['status'] = 'rescheduled';
    _expirePendingInvitations(id);
    _sessions.add(row);
    _addHostParticipation(row);
    final newId = row['id'] as String;
    for (final userId in _joinedUserIds(id)) {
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

  /// POST /sessions/{id}/cancel {cancel_reason} (reason required).
  _Row _cancel(String id, _Row body) {
    final row = _hostRow(id);
    _checkActive(row);
    final raw = body['cancel_reason'];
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
  /// `rejected` declines it, `pending` undoes a rejection.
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
      case 'pending':
        // Undo of a rejection.
        if (current != 'rejected') {
          throw const TikumApiException(
            409,
            'Only a declined request can be restored.',
          );
        }
        p['status'] = 'pending';
      default:
        throw const TikumApiException(
          400,
          'status must be joined, rejected or pending.',
        );
    }
    return _participantsJson(row);
  }

  /// PUT /sessions/{id}/attendance {attended: {user_id: bool}}. Allowed from
  /// the start until 48 hours after the end (the session's own "now").
  _Row _saveAttendance(String id, _Row body) {
    final row = _hostRow(id);
    final attended = body['attended'];
    if (attended is! Map) {
      throw const TikumApiException(
        400,
        'attended must be an object of user_id: true|false.',
      );
    }
    if (row['status'] == 'draft' || _isInactive(row)) {
      throw const TikumApiException(409, "This session didn't take place.");
    }
    final now = _now(row);
    if (now.isBefore(_t(row['start_time']))) {
      throw const TikumApiException(
        409,
        'Attendance opens when the session starts.',
      );
    }
    final closes = _t(row['end_time']).add(const Duration(hours: 48));
    if (now.isAfter(closes)) {
      throw const TikumApiException(
        409,
        'Attendance can only be changed for 48 hours after the session.',
      );
    }
    final updates = <(_Row, bool)>[];
    for (final entry in attended.entries) {
      final value = entry.value;
      final p = _participationOf(id, '${entry.key}');
      if (value is! bool || p == null || p['status'] != 'joined') {
        throw TikumApiException(
          422,
          'Only joined participants can be marked: ${entry.key}.',
        );
      }
      updates.add((p, value));
    }
    for (final (p, value) in updates) {
      p['attended'] = value;
    }
    return _participantsJson(row);
  }

  /// POST /sessions/{id}/invitations {user_id}: the host invites a friend
  /// (source friend). Inviting again returns the pending invitation.
  _Row _invite(String id, _Row body) {
    final row = _hostRow(id);
    final userId = body['user_id'];
    if (userId is! String || userId.isEmpty) {
      throw const TikumApiException(422, 'user_id is required.');
    }
    if (userId == _meId || _person(userId) == null) {
      throw TikumApiException(404, 'Not found: /users/$userId');
    }
    if (!_isFriend(userId)) {
      throw const TikumApiException(403, 'You can only invite your friends.');
    }
    _checkActive(row);
    if (_inSession(row, userId)) {
      throw const TikumApiException(
        409,
        'This person is already in the session.',
      );
    }
    final existing = _invitations
        .where(
          (i) =>
              i['session_id'] == id &&
              i['user_id'] == userId &&
              i['status'] == 'pending',
        )
        .firstOrNull;
    final inv =
        existing ??
        <String, Object?>{
          'id': 'inv-new-${_nextId++}',
          'session_id': id,
          'user_id': userId,
          'source': 'friend',
          'status': 'pending',
          'sent_at': jakartaIso(tikumNow()),
        };
    if (existing == null) _invitations.add(inv);
    return {...inv, 'valid_until': row['confirmation_deadline']};
  }

  // ------------------------------------------------------------ people lists

  bool _areFriends(String a, String b) => _friendships.any(
    (f) =>
        f['status'] == 'accepted' &&
        ((f['requester_id'] == a && f['addressee_id'] == b) ||
            (f['requester_id'] == b && f['addressee_id'] == a)),
  );

  int _mutualFriendCount(String userId) => _people
      .where(
        (p) =>
            p['id'] != userId &&
            _isFriend(p['id'] as String) &&
            _areFriends(p['id'] as String, userId),
      )
      .length;

  /// "Attended 12 of 13 · 2 mutual friends", "Attended 24 of 24" (me),
  /// "New to Tikum · no sessions yet".
  String _participantSubtitle(String userId) {
    final p = _person(userId);
    final attended = _int(p?['attended_count']);
    final joined = _int(p?['joined_count']);
    if (joined == 0) return 'New to Tikum · no sessions yet';
    final base = 'Attended $attended of $joined';
    if (userId == _meId) return base;
    final mutual = _mutualFriendCount(userId);
    if (mutual == 0) return base;
    return '$base · $mutual mutual ${mutual == 1 ? 'friend' : 'friends'}';
  }

  /// GET /sessions/{id}/participants: {session_id, requests, joined,
  /// invited, reserved_slots, max_participants}. Requests and invitations
  /// are only sent to the host.
  _Row _participantsJson(_Row row) {
    final id = row['id'] as String;
    final hostId = row['host_id'] as String;
    final isHost = hostId == _meId;
    DateTime at(_Row p) => _t(p['joined_at'] ?? row['created_at']);
    final rows = _participations.where((p) => p['session_id'] == id).toList()
      ..sort((a, b) => at(a).compareTo(at(b)));

    _Row entry(_Row p) {
      final userId = p['user_id'] as String;
      return {
        ..._profileJson(userId),
        'status': p['status'],
        'joined_at': p['joined_at'],
        'attended': p['attended'],
        'is_host': userId == hostId,
        'source': null,
        'subtitle': _participantSubtitle(userId),
      };
    }

    final joined = rows.where((p) => p['status'] == 'joined').toList();
    return {
      'session_id': id,
      'requests': isHost
          ? [
              for (final p in rows)
                if (p['status'] == 'pending') entry(p),
            ]
          : <_Row>[],
      'joined': [
        for (final p in joined)
          if (p['user_id'] == hostId) entry(p),
        for (final p in joined)
          if (p['user_id'] != hostId) entry(p),
      ],
      'invited': isHost
          ? [
              for (final inv in _invitations)
                if (inv['session_id'] == id)
                  {
                    ..._profileJson(inv['user_id'] as String),
                    'status': inv['status'],
                    'joined_at': null,
                    'attended': null,
                    'is_host': false,
                    'source': inv['source'],
                    'subtitle': _participantSubtitle(inv['user_id'] as String),
                  },
            ]
          : <_Row>[],
      'reserved_slots': _int(row['reserved_slots']),
      'max_participants': _int(row['max_participants']),
    };
  }

  /// "Hosting Badminton Doubles · Sat" (within a week) or
  /// "Going to Coffee Cupping · 22 Nov", from the next session the person
  /// hosts or joined. Fixture people may carry a fixed
  /// `next_session_label` matching the Figma frame instead.
  String? _nextSessionLabel(String userId) {
    final rows =
        _sessions
            .where(
              (s) =>
                  !_isVariant(s) &&
                  !_isInactive(s) &&
                  !_isEnded(s) &&
                  (s['host_id'] == userId ||
                      _joinedUserIds(s['id'] as String).contains(userId)),
            )
            .toList()
          ..sort(_byStart);
    final next = rows.firstOrNull;
    if (next == null) return null;
    final start = _t(next['start_time']);
    final when = daysFromToday(start) < 7
        ? dayLabel(start).split(' ').first
        : shortDateLabel(start);
    final verb = next['host_id'] == userId ? 'Hosting' : 'Going to';
    return '$verb ${next['name']} · $when';
  }

  /// GET /friends (?session_id=): my friends (oldest friendship first) with
  /// `next_session_label`, and with a session_id only those not in it
  /// (host, joined or pending), each with `invited` (a pending friend
  /// invitation to it).
  List<_Row> _friends(Map<String, String> params) {
    final sessionId = params['session_id'];
    final session = sessionId == null || sessionId.isEmpty
        ? null
        : _sessionRow(sessionId);
    final friends = _people.where((p) => _isFriend(p['id'] as String)).toList()
      ..sort(
        (a, b) => _social
            .friendSince(a['id'] as String)
            .compareTo(_social.friendSince(b['id'] as String)),
      );
    return [
      for (final p in friends)
        if (session == null || !_inSession(session, p['id'] as String))
          {
            ..._profileJson(p['id'] as String),
            'next_session_label':
                p['next_session_label'] as String? ??
                _nextSessionLabel(p['id'] as String),
            'invited':
                session != null &&
                _invitations.any(
                  (i) =>
                      i['session_id'] == sessionId &&
                      i['user_id'] == p['id'] &&
                      i['source'] == 'friend' &&
                      i['status'] == 'pending',
                ),
          },
    ];
  }

  // ------------------------------------------------------------ location

  /// GET /places?q= (sample-only, see [_samplePlaces]).
  List<_Row> _places(Map<String, String> params) {
    final q = (params['q'] ?? '').trim().toLowerCase();
    final seen = <String>{};
    final all = <_Row>[];
    void add(String name, String address, Object? secondary, Object? areaId) {
      final area = _areas.where((a) => a['id'] == areaId).firstOrNull;
      if (area == null || !seen.add(name.toLowerCase())) return;
      all.add({
        'name': name,
        'address': address,
        'secondary_text': secondary,
        'area': _areaJson(area),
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
    if (q.isEmpty) return all;
    return all.where((p) {
      final fields = [
        p['name'] as String,
        p['address'] as String,
        (p['area'] as Map)['name'] as String,
      ];
      return fields.any((f) => f.toLowerCase().contains(q));
    }).toList();
  }

  /// GET /areas (?near=area_id): all areas, or the areas around one (its
  /// sample `near_ids`, else the area and the others in its city). In the
  /// real API this is a PostGIS query around the pin.
  List<_Row> _areasNear(Map<String, String> params) {
    final nearId = int.tryParse(params['near'] ?? '');
    if (nearId == null) return _areas.map(_areaJson).toList();
    final center =
        _areas.where((a) => a['id'] == nearId).firstOrNull ??
        (throw TikumApiException(404, 'Not found: /areas/$nearId'));
    final nearIds = center['near_ids'];
    if (nearIds is List) {
      return [
        for (final id in nearIds)
          if (_areas.where((a) => a['id'] == id).firstOrNull case final a?)
            _areaJson(a),
      ];
    }
    return [
      _areaJson(center),
      for (final a in _areas)
        if (!identical(a, center) && a['city'] == center['city']) _areaJson(a),
    ];
  }
}
