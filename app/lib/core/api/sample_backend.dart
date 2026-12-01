import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../clock.dart';
import 'tikum_api.dart' show TikumApiException;

typedef _Row = Map<String, Object?>;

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

/// In-memory stand-in for the Tikum API (milestone 2).
///
/// Loads the thesis-shaped fixtures in `assets/sample/` once, answers the
/// routes of Tabel 3.37 that M2 needs, computes the derived fields
/// (joined_count, my_participation_status, friends_going, is_friend, ...)
/// from the rows, and applies join / leave / invitation mutations in memory.
///
/// Sample-only row fields: `distance_km` (stands in for PostGIS),
/// `replace_note`, `variant_of` (a Figma state variant such as "s4-full",
/// hidden from every list) and `sample_now` (the "now" of a variant).
class SampleBackend {
  SampleBackend({Future<String> Function(String key)? loadAsset})
    : _loadAsset = loadAsset ?? rootBundle.loadString;

  final Future<String> Function(String key) _loadAsset;
  Future<void>? _loading;

  late _Row _me;
  String? _email;
  late List<int> _interestIds;
  int _unread = 0;
  late List<_Row> _people;
  late List<_Row> _categories;
  late List<_Row> _areas;
  late List<_Row> _sessions;
  late List<_Row> _participations;
  late List<_Row> _invitations;
  late List<_Row> _friendships;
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
    _unread = (me['unread_notifications'] as num?)?.toInt() ?? 0;

    _people = rows(await read('people'));
    _categories = rows(await read('categories'));
    _areas = rows(await read('areas'));
    _sessions = rows(await read('sessions'));
    _participations = rows(await read('participations'));
    _invitations = rows(await read('invitations'));
    _friendships = rows(await read('friendships'));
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

    switch ((method, segments)) {
      case ('GET', ['me']):
        return _meJson();
      case ('PATCH', ['me']):
        return _patchMe(data);
      case ('GET', ['me', 'sessions']):
        return _mySessions();
      case ('GET', ['categories']):
        return _categories.map(_categoryJson).toList();
      case ('GET', ['home']):
        return _home();
      case ('GET', ['sessions']):
        return _search(params);
      case ('GET', ['sessions', final id]):
        return _sessionJson(_sessionRow(id));
      case ('POST', ['sessions', final id, 'join']):
        return _join(id);
      case ('POST', ['sessions', final id, 'leave']):
        return _leave(id);
      case ('PATCH', ['invitations', final id]):
        return _patchInvitation(id, data);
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
      'category': _categoryJson(_categoryById(row['category_id'])),
      'area': _areaJson(_areaById(row['area_id'])),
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
      'unread_notifications': _unread,
      'attended_count': _me['attended_count'],
      'joined_count': _me['joined_count'],
      'hosted_count': _me['hosted_count'],
    };
  }

  // ------------------------------------------------------------ routes

  _Row _patchMe(_Row body) {
    final slugs = body['interest_slugs'];
    if (slugs is List) {
      _interestIds = [
        for (final c in _categories)
          if (slugs.contains(c['slug'])) (c['id'] as num).toInt(),
      ];
    }
    for (final key in const [
      'name',
      'username',
      'language',
      'text_size',
      'theme',
      'message_permission',
    ]) {
      final value = body[key];
      if (value is String) _me[key] = value;
    }
    final areaId = body['home_area_id'];
    if (areaId is int) _me['home_area_id'] = areaId;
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
        if (_findSession(id) case final row?) _sessionJson(row),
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
}
