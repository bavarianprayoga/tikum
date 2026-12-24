part of 'sample_backend.dart';

/// PATCH /me: the username belongs to someone else (same text as sign-up).
const String usernameTakenError = 'This username is taken. Try another one.';

/// The email that only signs in with Google on sample data
/// (POST /accounts/lookup).
const String sampleGoogleEmail = 'google@mail.com';

/// POST /reports without exactly one of message_id, session_id, user_id.
const String reportTargetError =
    'A report needs exactly one message, session or user.';

/// The Notifications tab of each `notifications.type` (notifications.md §
/// Types).
const Map<String, String> _notificationTab = {
  'join_request': 'sessions',
  'participant_joined': 'sessions',
  'participant_left': 'sessions',
  'request_approved': 'sessions',
  'request_rejected': 'sessions',
  'request_expired': 'sessions',
  'session_updated': 'sessions',
  'price_changed': 'sessions',
  'session_cancelled': 'sessions',
  'under_minimum': 'sessions',
  'invitation': 'sessions',
  'session_reminder': 'sessions',
  'friend_request': 'friends',
  'friend_accepted': 'friends',
  'report_reviewed': 'system',
  'password_changed': 'system',
  'message_request_removed': 'system',
  'terms_updated': 'system',
  'account_warning': 'system',
};

const List<String> _notificationTabs = ['sessions', 'friends', 'system'];

/// The push toggles in the order GET /me/notification-settings lists them,
/// with their defaults (me.md § Notification settings).
const Map<String, bool> _settingDefaults = notificationDefaults;

/// `reason` codes per report target (social.md § POST /reports).
const Map<String, List<String>> _reportReasons = {
  'session_id': [
    'misleading_or_fake',
    'spam_or_advertising',
    'unsafe_or_illegal',
    'wrong_category',
    'something_else',
  ],
  'user_id': [
    'no_show',
    'asked_for_more_than_listed_fee',
    'harassment_or_unsafe_behaviour',
    'misleading_session_details',
    'something_else',
  ],
  'message_id': [
    'sexual_or_violent_content',
    'spam_or_scam',
    'harassment_or_unsafe_behaviour',
    'asks_for_personal_or_payment_details',
    'something_else',
  ],
};

/// The social part of [SampleBackend]: users and profiles, `friendships`,
/// `blocks`, `reports`, `notifications` and `notification_settings`, in the
/// API's shapes (docs/backend/api/social.md, notifications.md, me.md).
///
/// Sample-only data and shortcuts:
/// - `notifications.actor_id` is the API's column; `content` is the fixture
///   text as written.
/// - `profiles.friends_count` on people: fixed Figma numbers; without it the
///   accepted friendships are counted.
/// - `user_interests.json` holds the interests of other people (mine stay in
///   me.json).
/// - `friend_suggestions.json` lists "People from your sessions" with their
///   shared session count and last shared session, instead of deriving them
///   from participations.
/// - Hiding a session (POST /reports {hide_session: true}) only lives in
///   memory.
/// - Cursors are `{list}:{offset}` (the API's are opaque keyset cursors).
/// - Only my own blocks exist, so nobody has blocked me.
class _SocialStore {
  _SocialStore(
    this._b, {
    required this.notifications,
    required this.settings,
    required this.blocks,
    required this.reports,
    required this.userInterests,
    required this.suggestions,
  });

  final SampleBackend _b;
  final List<_Row> notifications;
  final List<_Row> settings;
  final List<_Row> blocks;
  final List<_Row> reports;
  final List<_Row> userInterests;
  final List<_Row> suggestions;

  /// Sessions hidden from Home and search (sample-only, in memory).
  final Set<String> hiddenSessionIds = {};

  String get _me => _b._meId;

  DateTime _t(Object? value) => DateTime.parse(value as String);

  String _nowIso() => jakartaIso(tikumNow());

  // ------------------------------------------------------------ helpers

  static TikumApiException _invalid(String message) =>
      TikumApiException(400, message, code: 'VALIDATION_FAILED');

  static TikumApiException _notFound(String what) =>
      TikumApiException(404, 'Not found: $what', code: 'NOT_FOUND');

  /// `400 VALIDATION_FAILED` for a key outside [allowed] (strict schemas,
  /// conventions.md § Requests).
  void _onlyKeys(Iterable<String> keys, Set<String> allowed) {
    for (final key in keys) {
      if (!allowed.contains(key)) throw _invalid('Unknown field: $key');
    }
  }

  /// `limit`: default 20, 1 to 50.
  int _limit(Map<String, String> params) {
    final raw = params['limit'];
    if (raw == null) return 20;
    final n = int.tryParse(raw);
    if (n == null || n < 1 || n > 50) throw _invalid('limit must be 1 to 50.');
    return n;
  }

  /// One page of [items] as `{items, next_cursor}`, the cursor being
  /// `{list}:{offset}`. A cursor of another [list] is
  /// `400 VALIDATION_FAILED`.
  _Row _page(List<_Row> items, Map<String, String> params, String list) {
    final limit = _limit(params);
    var start = 0;
    final cursor = params['cursor'];
    if (cursor != null) {
      final parts = cursor.split(':');
      final offset = parts.length == 2 && parts.first == list
          ? int.tryParse(parts.last)
          : null;
      if (offset == null || offset < 0) {
        throw _invalid('cursor is not a valid cursor');
      }
      start = offset;
    }
    final end = start + limit < items.length ? start + limit : items.length;
    return {
      'items': start >= items.length ? <_Row>[] : items.sublist(start, end),
      'next_cursor': end < items.length ? '$list:$end' : null,
    };
  }

  /// A user id from a `{user_id}` body: `400` for my own id, `404` for an
  /// unknown user.
  String _requireUserId(_Row body) {
    final userId = body['user_id'];
    if (userId is! String || userId.isEmpty) {
      throw _invalid('user_id is required.');
    }
    if (userId == _me) throw _invalid('user_id must not be your own id.');
    if (_b._person(userId) == null) throw _notFound('/users/$userId');
    return userId;
  }

  /// The name or username text `q` (GET /users, GET /friends): trimmed,
  /// one leading `@` removed, at least 2 characters; lowercase.
  String _queryText(String? raw) {
    var q = (raw ?? '').trim();
    if (q.startsWith('@')) q = q.substring(1);
    if (q.length < 2) throw _invalid('q must have at least 2 characters.');
    return q.toLowerCase();
  }

  bool _usernameMatches(_Row p, String q) =>
      (p['username'] as String).toLowerCase().startsWith(q);

  bool _nameMatches(_Row p, String q) =>
      (p['name'] as String).toLowerCase().contains(q);

  int _byName(_Row a, _Row b) {
    final byName = (a['name'] as String).compareTo(b['name'] as String);
    return byName != 0
        ? byName
        : (a['id'] as String).compareTo(b['id'] as String);
  }

  // ------------------------------------------------------------ friendships

  _Row? _friendshipWith(String userId) => _b._friendships
      .where(
        (f) =>
            (f['requester_id'] == _me && f['addressee_id'] == userId) ||
            (f['addressee_id'] == _me && f['requester_id'] == userId),
      )
      .firstOrNull;

  /// `relationship` (objects.md § ProfileSummary).
  String relationshipTo(String userId) {
    if (userId == _me) return 'none';
    final f = _friendshipWith(userId);
    if (f == null) return isBlocked(userId) ? 'blocked' : 'none';
    if (f['status'] == 'accepted') return 'friends';
    return f['requester_id'] == _me ? 'request_sent' : 'request_received';
  }

  String _otherOf(_Row f) =>
      (f['requester_id'] == _me ? f['addressee_id'] : f['requester_id'])
          as String;

  /// Friendship (objects.md § Friendship); `next_session` only on the
  /// accepted list.
  _Row _friendshipJson(_Row f, {bool withNextSession = false}) {
    final other = _otherOf(f);
    final next = withNextSession ? _b._nextSessionOf(other) : null;
    return {
      'id': f['id'],
      'status': f['status'],
      'direction': f['requester_id'] == _me ? 'outgoing' : 'incoming',
      'user': _b._summaryJson(other),
      'created_at': f['created_at'],
      if (withNextSession)
        'next_session': next == null ? null : _b._sessionSummaryJson(next),
    };
  }

  /// The sample `friends_count`, else the accepted friendships.
  int friendsCount(String userId) {
    final fixed = _b._person(userId)?['friends_count'];
    if (fixed is num) return fixed.toInt();
    return _b._friendships
        .where(
          (f) =>
              f['status'] == 'accepted' &&
              (f['requester_id'] == userId || f['addressee_id'] == userId),
        )
        .length;
  }

  void _adjustFriendsCount(_Row f, int delta) {
    for (final key in const ['requester_id', 'addressee_id']) {
      final p = _b._person(f[key] as String);
      final fixed = p?['friends_count'];
      if (p != null && fixed is num) p['friends_count'] = fixed.toInt() + delta;
    }
  }

  void _removeFriendship(_Row f) {
    _b._friendships.remove(f);
    if (f['status'] == 'accepted') _adjustFriendsCount(f, -1);
  }

  void _accept(_Row f) {
    f['status'] = 'accepted';
    _adjustFriendsCount(f, 1);
  }

  /// GET /friends {status, q, cursor, limit} (social.md § GET /friends):
  /// `accepted` by name with `next_session`, `incoming` / `outgoing`
  /// requests newest first.
  _Row friendsList(Map<String, String> params) {
    _onlyKeys(params.keys, const {'status', 'q', 'cursor', 'limit'});
    final status = params['status'] ?? 'accepted';
    if (!const {'accepted', 'incoming', 'outgoing'}.contains(status)) {
      throw _invalid('status must be accepted, incoming or outgoing.');
    }
    final q = params.containsKey('q') ? _queryText(params['q']) : null;
    final List<_Row> rows;
    if (status == 'accepted') {
      rows = [
        for (final f in _b._friendships)
          if (f['status'] == 'accepted' &&
              (f['requester_id'] == _me || f['addressee_id'] == _me))
            f,
      ];
      final people = {for (final f in rows) f: _b._person(_otherOf(f))!};
      if (q != null) {
        rows.removeWhere((f) {
          final p = people[f]!;
          return !_usernameMatches(p, q) && !_nameMatches(p, q);
        });
      }
      rows.sort((a, b) {
        final byName = (people[a]!['name'] as String).compareTo(
          people[b]!['name'] as String,
        );
        return byName != 0
            ? byName
            : (a['id'] as String).compareTo(b['id'] as String);
      });
    } else {
      final incoming = status == 'incoming';
      rows =
          [
            for (final f in _b._friendships)
              if (f['status'] == 'pending' &&
                  (incoming
                      ? f['addressee_id'] == _me
                      : f['requester_id'] == _me))
                f,
          ]..sort((a, b) {
            final byTime = _t(b['created_at']).compareTo(_t(a['created_at']));
            return byTime != 0
                ? byTime
                : (b['id'] as String).compareTo(a['id'] as String);
          });
    }
    final items = [
      for (final f in rows)
        _friendshipJson(f, withNextSession: status == 'accepted'),
    ];
    return _page(items, params, status);
  }

  /// POST /friends {user_id}: sends a request, or accepts theirs when they
  /// already asked me. `409 ALREADY_FRIENDS` for a friend; a block either
  /// way is `404`.
  _Row sendFriendRequest(_Row body) {
    _onlyKeys(body.keys, const {'user_id'});
    final userId = _requireUserId(body);
    if (isBlocked(userId)) throw _notFound('/users/$userId');
    final existing = _friendshipWith(userId);
    if (existing != null) {
      if (existing['status'] == 'accepted') {
        throw const TikumApiException(
          409,
          "You're already friends.",
          code: 'ALREADY_FRIENDS',
        );
      }
      if (existing['addressee_id'] == _me) _accept(existing);
      return _friendshipJson(existing);
    }
    final row = <String, Object?>{
      'id': 'f-new-${_b._nextId++}',
      'requester_id': _me,
      'addressee_id': userId,
      'status': 'pending',
      'created_at': _nowIso(),
    };
    _b._friendships.add(row);
    return _friendshipJson(row);
  }

  /// PATCH /friends/{id} {status: accepted}: accepts a request to me.
  /// `404` for anyone but the addressee, `409 REQUEST_NOT_PENDING` when
  /// already accepted.
  _Row patchFriendship(String id, _Row body) {
    _onlyKeys(body.keys, const {'status'});
    if (body['status'] != 'accepted') {
      throw _invalid('status must be accepted.');
    }
    final f =
        _b._friendships
            .where((x) => x['id'] == id && x['addressee_id'] == _me)
            .firstOrNull ??
        (throw _notFound('/friends/$id'));
    if (f['status'] == 'accepted') {
      throw const TikumApiException(
        409,
        'This request was already answered.',
        code: 'REQUEST_NOT_PENDING',
      );
    }
    _accept(f);
    return _friendshipJson(f);
  }

  /// DELETE /friends/{id}: declines a request to me, cancels mine, or
  /// unfriends (the row is deleted). `204`, or with `status=pending` `409`
  /// when we're friends.
  Object? deleteFriendship(String id, Map<String, String> params) {
    final f =
        _b._friendships
            .where(
              (x) =>
                  x['id'] == id &&
                  (x['requester_id'] == _me || x['addressee_id'] == _me),
            )
            .firstOrNull ??
        (throw _notFound('/friends/$id'));
    if (params['status'] == 'pending' && f['status'] != 'pending') {
      throw const TikumApiException(
        409,
        'This request was already answered',
        code: 'REQUEST_NOT_PENDING',
      );
    }
    _removeFriendship(f);
    return null;
  }

  // ------------------------------------------------------------ users

  List<int> _interestIdsOf(String userId) {
    if (userId == _me) return _b._interestIds;
    return [
      for (final r in userInterests)
        if (r['user_id'] == userId) (r['category_id'] as num).toInt(),
    ];
  }

  /// GET /users/{id}: Profile (objects.md § Profile).
  _Row userProfile(String id) {
    final p = _b._person(id) ?? (throw _notFound('/users/$id'));
    final isMe = id == _me;
    final blocked = !isMe && isBlocked(id);
    final hosting = blocked
        ? <_Row>[]
        : (_b._sessions
              .where((s) => s['host_id'] == id && _b._isUpcoming(s))
              .toList()
            ..sort(_b._byStart));
    final interestIds = _interestIdsOf(id);
    final f = isMe ? null : _friendshipWith(id);
    return {
      ..._b._summaryJson(id),
      'interests': [
        for (final c in _b._categories)
          if (interestIds.contains(c['id'])) _b._categoryJson(c),
      ],
      'hosted_count': p['hosted_count'],
      'attended_count': p['attended_count'],
      'attendance_recorded_count': p['joined_count'],
      'friends_count': friendsCount(id),
      'mutual_friends_count': isMe ? 0 : _b._mutualFriendCount(id),
      // Up to 3 by name, whatever their friends_visibility.
      'mutual_friends': isMe || blocked
          ? <_Row>[]
          : (_b._mutualFriends(id)..sort(_byName))
                .take(3)
                .map((u) => _b._summaryJson(u['id'] as String))
                .toList(),
      'friendship': f == null ? null : _friendshipJson(f),
      'can_see_friends': _canSeeFriends(id),
      'hosting_soon': hosting.take(5).map(_b._sessionSummaryJson).toList(),
      'created_at': p['created_at'] ?? '2025-08-01T10:00:00+07:00',
    };
  }

  /// Whether I may open [id]'s friends list (social.md § GET
  /// /users/{id}/friends): always mine; otherwise their
  /// `friends_visibility`, and never someone I blocked.
  bool _canSeeFriends(String id) {
    if (id == _me) return true;
    if (isBlocked(id)) return false;
    return switch (_b._person(id)?['friends_visibility'] ?? 'friends') {
      'everyone' => true,
      'friends' => _b._isFriend(id),
      _ => false,
    };
  }

  /// GET /users/{id}/friends {q, cursor, limit}: their friends, me first,
  /// then my friends, then the others, each by name. `403 FRIENDS_HIDDEN`
  /// when their `friends_visibility` shuts me out; nothing for someone I
  /// blocked.
  _Row userFriends(String id, Map<String, String> params) {
    _onlyKeys(params.keys, const {'q', 'cursor', 'limit'});
    if (_b._person(id) == null) throw _notFound('/users/$id');
    if (id != _me && isBlocked(id)) {
      return _page([], params, 'user-friends');
    }
    if (!_canSeeFriends(id)) {
      throw const TikumApiException(
        403,
        "This user's friends list is hidden",
        code: 'FRIENDS_HIDDEN',
      );
    }
    final q = params['q'] == null ? null : _queryText(params['q']);
    int rank(_Row u) => u['id'] == _me
        ? 0
        : _b._isFriend(u['id'] as String)
        ? 1
        : 2;
    final friends =
        [
          for (final f in _b._friendships)
            if (f['status'] == 'accepted' &&
                (f['requester_id'] == id || f['addressee_id'] == id))
              if (_b._person(
                    (f['requester_id'] == id
                            ? f['addressee_id']
                            : f['requester_id'])
                        as String,
                  )
                  case final u?
                  when !isBlocked(u['id'] as String) &&
                      (q == null ||
                          _usernameMatches(u, q) ||
                          _nameMatches(u, q)))
                u,
        ]..sort((a, b) {
          final byRank = rank(a).compareTo(rank(b));
          return byRank != 0 ? byRank : _byName(a, b);
        });
    final items = [
      for (final u in friends)
        {
          ..._b._summaryJson(u['id'] as String),
          'mutual_friends_count': u['id'] == _me
              ? 0
              : _b._mutualFriendCount(u['id'] as String),
        },
    ];
    return _page(items, params, 'user-friends');
  }

  /// GET /users/{id}/sessions {role, cursor, limit}: the sessions behind
  /// `attended_count` (`attended`) or `hosted_count` (`hosted`), newest
  /// first. A `friend_only` session only for its host, the host's friends
  /// and [id] themself. Nothing for someone I blocked.
  _Row userSessions(String id, Map<String, String> params) {
    _onlyKeys(params.keys, const {'role', 'cursor', 'limit'});
    if (_b._person(id) == null) throw _notFound('/users/$id');
    final role = params['role'];
    if (role != 'attended' && role != 'hosted') {
      throw _invalid('role must be attended or hosted.');
    }
    bool listed(_Row s) =>
        s['privacy'] != 'friend_only' ||
        id == _me ||
        s['host_id'] == _me ||
        _b._isFriend(s['host_id'] as String);
    bool attended(_Row s) =>
        s['host_id'] != id &&
        (s['status'] == 'confirmed' || s['status'] == 'finished') &&
        _b._participations.any(
          (p) =>
              p['session_id'] == s['id'] &&
              p['user_id'] == id &&
              p['attended'] == true,
        );
    final rows = id != _me && isBlocked(id)
        ? <_Row>[]
        : (_b._sessions
              .where(
                (s) =>
                    !_b._isVariant(s) &&
                    listed(s) &&
                    (role == 'hosted'
                        ? s['host_id'] == id && s['status'] == 'finished'
                        : attended(s)),
              )
              .toList()
            ..sort((a, b) => _b._byStart(b, a)));
    return _page(
      rows.map(_b._sessionJson).toList(),
      params,
      'user-sessions-$role',
    );
  }

  /// GET /users {q, cursor, limit}: username prefix matches by username,
  /// then the other name matches by name and id. Blocked people and I are
  /// left out.
  _Row searchUsers(Map<String, String> params) {
    _onlyKeys(params.keys, const {'q', 'cursor', 'limit'});
    final q = _queryText(params['q']);
    final candidates = [
      for (final p in _b._people)
        if (p['id'] != _me && !isBlocked(p['id'] as String)) p,
    ];
    final byUsername = candidates.where((p) => _usernameMatches(p, q)).toList()
      ..sort(
        (a, b) => (a['username'] as String).compareTo(b['username'] as String),
      );
    final byName =
        candidates
            .where((p) => !_usernameMatches(p, q) && _nameMatches(p, q))
            .toList()
          ..sort(_byName);
    final items = [
      for (final p in [...byUsername, ...byName])
        {
          ..._b._summaryJson(p['id'] as String),
          'mutual_friends_count': _b._mutualFriendCount(p['id'] as String),
          'friendship_id': _friendshipWith(p['id'] as String)?['id'],
        },
    ];
    return _page(items, params, 'users');
  }

  /// GET /users/suggestions {limit}: "People from your sessions" who aren't
  /// friends, have no pending request either way and aren't blocked; by
  /// shared sessions, then the last shared session's start, then id.
  _Row suggestionList(Map<String, String> params) {
    _onlyKeys(params.keys, const {'limit'});
    final limit = _limit(params);
    final rows =
        <_Row>[
          for (final s in suggestions)
            if (s['user_id'] case final String id
                when _b._person(id) != null &&
                    !isBlocked(id) &&
                    _friendshipWith(id) == null)
              if (_b._findSession(s['last_shared_session_id'] as String)
                  case final session?)
                {
                  'user_id': id,
                  'count': _b._int(s['shared_session_count']),
                  'session': session,
                },
        ]..sort((a, b) {
          final byCount = (b['count'] as int).compareTo(a['count'] as int);
          if (byCount != 0) return byCount;
          final byStart = _b._byStart(
            b['session'] as _Row,
            a['session'] as _Row,
          );
          if (byStart != 0) return byStart;
          return (a['user_id'] as String).compareTo(b['user_id'] as String);
        });
    return {
      'items': [
        for (final r in rows.take(limit))
          {
            'user': _b._summaryJson(r['user_id'] as String),
            'shared_session_count': r['count'],
            'last_shared_session': _b._sessionSummaryJson(r['session'] as _Row),
          },
      ],
    };
  }

  // ------------------------------------------------------------ notifications

  String _tabOf(_Row n) => _notificationTab[n['type']] ?? 'system';

  /// Mine, without those whose actor I blocked.
  List<_Row> _visible() => [
    for (final n in notifications)
      if (n['user_id'] == _me &&
          !(n['actor_id'] is String && isBlocked(n['actor_id'] as String)))
        n,
  ];

  _Row? _myInvitationTo(String sessionId) {
    final rows =
        _b._invitations
            .where((i) => i['session_id'] == sessionId && i['user_id'] == _me)
            .toList()
          ..sort((a, b) {
            final byTime = _t(a['sent_at']).compareTo(_t(b['sent_at']));
            return byTime != 0
                ? byTime
                : (a['id'] as String).compareTo(b['id'] as String);
          });
    return rows.lastOrNull;
  }

  /// Whether nothing later asks me the same: when someone asks or invites
  /// again, only the last one needs an answer.
  bool _isLastAsked(_Row n) => !notifications.any((other) {
    if (other['user_id'] != n['user_id'] ||
        other['type'] != n['type'] ||
        other['actor_id'] != n['actor_id'] ||
        other['session_id'] != n['session_id']) {
      return false;
    }
    final byTime = _t(other['sent_at']).compareTo(_t(n['sent_at']));
    return byTime != 0
        ? byTime > 0
        : (other['id'] as String).compareTo(n['id'] as String) > 0;
  });

  /// `needs_action`, recomputed from the current rows (notifications.md §
  /// GET /notifications).
  bool _needsAction(_Row n) {
    final sessionId = n['session_id'];
    final s = sessionId is String ? _b._findSession(sessionId) : null;
    final actorId = n['actor_id'];
    switch (n['type']) {
      case 'join_request':
        if (s == null || actorId is! String) return false;
        final p = _b._participationOf(s['id'] as String, actorId);
        return p?['status'] == 'pending' &&
            !_b._isPastDeadline(s) &&
            _isLastAsked(n);
      case 'invitation':
        if (s == null) return false;
        final pending = _b._invitations.any(
          (i) =>
              i['session_id'] == s['id'] &&
              i['user_id'] == _me &&
              i['status'] == 'pending',
        );
        return pending &&
            (s['status'] == 'open' || s['status'] == 'confirmed') &&
            _b._now(s).isBefore(_t(s['start_time'])) &&
            !_b._isPastDeadline(s) &&
            !_b._isFull(s) &&
            _isLastAsked(n);
      case 'under_minimum':
        return s != null &&
            s['status'] == 'open' &&
            _b._now(s).isBefore(_t(s['start_time']));
      case 'friend_request':
        if (actorId is! String) return false;
        final pending = _b._friendships.any(
          (f) =>
              f['status'] == 'pending' &&
              f['requester_id'] == actorId &&
              f['addressee_id'] == _me,
        );
        return pending && _isLastAsked(n);
    }
    return false;
  }

  /// Notification (objects.md § Notification).
  _Row _notificationJson(_Row n) {
    final type = n['type'] as String;
    final sessionId = n['session_id'] as String?;
    final session = sessionId == null ? null : _b._findSession(sessionId);
    final actorId = n['actor_id'] as String?;
    final friendship = actorId == null ? null : _friendshipWith(actorId);
    final invitation = type == 'invitation' && sessionId != null
        ? _myInvitationTo(sessionId)
        : null;
    return {
      'id': n['id'],
      'type': type,
      'tab': _tabOf(n),
      'content': n['content'],
      'is_read': n['is_read'] == true,
      'sent_at': n['sent_at'],
      'session': session == null ? null : _b._sessionSummaryJson(session),
      'actor': actorId == null ? null : _b._summaryJson(actorId),
      'needs_action': _needsAction(n),
      'refs': <String, Object?>{
        if (type == 'join_request') 'requester_id': ?actorId,
        if (invitation != null) 'invitation_id': invitation['id'],
        if ((type == 'friend_request' || type == 'friend_accepted') &&
            friendship != null)
          'friendship_id': friendship['id'],
      },
    };
  }

  int _unreadIn(String tab) =>
      _visible().where((n) => n['is_read'] != true && _tabOf(n) == tab).length;

  /// Unread notifications in all tabs (Me's `unread_notification_count`).
  int unreadTotal() =>
      _notificationTabs.fold(0, (sum, tab) => sum + _unreadIn(tab));

  /// GET /notifications {tab, needs_action, cursor, limit}: newest first,
  /// with `unread_counts` of every tab.
  _Row notificationsPage(Map<String, String> params) {
    _onlyKeys(params.keys, const {'tab', 'needs_action', 'cursor', 'limit'});
    final tab = params['tab'] ?? 'sessions';
    if (!_notificationTabs.contains(tab)) {
      throw _invalid('tab must be sessions, friends or system.');
    }
    final rawAction = params['needs_action'];
    if (rawAction != null && rawAction != 'true' && rawAction != 'false') {
      throw _invalid('needs_action must be true or false.');
    }
    final rows =
        _visible()
            .where(
              (n) =>
                  _tabOf(n) == tab &&
                  (rawAction == null ||
                      _needsAction(n) == (rawAction == 'true')),
            )
            .toList()
          ..sort((a, b) {
            final byTime = _t(b['sent_at']).compareTo(_t(a['sent_at']));
            return byTime != 0
                ? byTime
                : (b['id'] as String).compareTo(a['id'] as String);
          });
    return {
      ..._page(
        rows.map(_notificationJson).toList(),
        params,
        '$tab-${rawAction ?? 'all'}',
      ),
      'unread_counts': <String, Object?>{
        for (final t in _notificationTabs) t: _unreadIn(t),
      },
    };
  }

  /// PATCH /notifications/{id} {is_read}.
  _Row patchNotification(String id, _Row body) {
    _onlyKeys(body.keys, const {'is_read'});
    final isRead = body['is_read'];
    if (isRead is! bool) throw _invalid('is_read must be true or false.');
    final n =
        _visible().where((x) => x['id'] == id).firstOrNull ??
        (throw _notFound('/notifications/$id'));
    n['is_read'] = isRead;
    return _notificationJson(n);
  }

  /// POST /notifications/read {tab?}: marks a tab (or every tab) read.
  /// `204`.
  Object? markTabRead(_Row? body) {
    if (body != null) _onlyKeys(body.keys, const {'tab'});
    final tab = body?['tab'];
    if (tab != null && !_notificationTabs.contains(tab)) {
      throw _invalid('tab must be sessions, friends or system.');
    }
    for (final n in _visible()) {
      if (tab == null || _tabOf(n) == tab) n['is_read'] = true;
    }
    return null;
  }

  // ------------------------------------------------------------ settings

  _Row? _setting(String type) => settings
      .where((s) => s['user_id'] == _me && s['type'] == type)
      .firstOrNull;

  /// GET /me/notification-settings: `{items}`, all 5 types.
  _Row settingsJson() => {
    'items': [
      for (final e in _settingDefaults.entries)
        {
          'type': e.key,
          'is_enabled': (_setting(e.key)?['is_enabled'] as bool?) ?? e.value,
        },
    ],
  };

  /// PUT /me/notification-settings {items: [{type, is_enabled}]}. Types not
  /// listed keep their value; the answer is the full list.
  _Row putSettings(_Row body) {
    _onlyKeys(body.keys, const {'items'});
    final list = body['items'];
    if (list is! List) throw _invalid('items must be a list.');
    final updates = <String, bool>{};
    for (final item in list) {
      if (item is! Map) throw _invalid('Invalid notification setting.');
      _onlyKeys(item.keys.cast<String>(), const {'type', 'is_enabled'});
      final type = item['type'];
      final enabled = item['is_enabled'];
      if (type is! String ||
          !_settingDefaults.containsKey(type) ||
          enabled is! bool ||
          updates.containsKey(type)) {
        throw _invalid('Invalid notification setting.');
      }
      updates[type] = enabled;
    }
    for (final MapEntry(key: type, value: enabled) in updates.entries) {
      final row = _setting(type);
      if (row != null) {
        row['is_enabled'] = enabled;
      } else {
        settings.add({'user_id': _me, 'type': type, 'is_enabled': enabled});
      }
    }
    return settingsJson();
  }

  // ------------------------------------------------------------ blocks

  bool isBlocked(String userId) =>
      blocks.any((b) => b['blocker_id'] == _me && b['blocked_id'] == userId);

  _Row _blockJson(_Row b) => {
    'user': _b._summaryJson(b['blocked_id'] as String),
    'created_at': b['created_at'],
  };

  /// GET /blocks {cursor, limit}: people I blocked, last blocked first.
  _Row blockList(Map<String, String> params) {
    _onlyKeys(params.keys, const {'cursor', 'limit'});
    final rows = blocks.where((b) => b['blocker_id'] == _me).toList()
      ..sort((a, b) {
        final byTime = _t(b['created_at']).compareTo(_t(a['created_at']));
        return byTime != 0
            ? byTime
            : (b['id'] as String).compareTo(a['id'] as String);
      });
    return _page(rows.map(_blockJson).toList(), params, 'blocks');
  }

  /// POST /blocks {user_id}: also deletes our friendship or request. The
  /// existing block when already blocked.
  _Row block(_Row body) {
    _onlyKeys(body.keys, const {'user_id'});
    final userId = _requireUserId(body);
    final existing = blocks
        .where((b) => b['blocker_id'] == _me && b['blocked_id'] == userId)
        .firstOrNull;
    if (existing != null) return _blockJson(existing);
    final row = <String, Object?>{
      'id': 'b-new-${_b._nextId++}',
      'blocker_id': _me,
      'blocked_id': userId,
      'created_at': _nowIso(),
    };
    blocks.add(row);
    final f = _friendshipWith(userId);
    if (f != null) _removeFriendship(f);
    return _blockJson(row);
  }

  /// DELETE /blocks/{user_id}: `204`, also when not blocked.
  Object? unblock(String userId) {
    blocks.removeWhere(
      (b) => b['blocker_id'] == _me && b['blocked_id'] == userId,
    );
    return null;
  }

  // ------------------------------------------------------------ reports

  /// POST /reports {message_id | session_id | user_id, reason, details,
  /// hide_session, block_user} (social.md § POST /reports): `{id, status,
  /// created_at}`. A repeat while the first is pending returns it, but can
  /// still hide the session.
  _Row createReport(_Row body) {
    _onlyKeys(body.keys, const {
      'message_id',
      'session_id',
      'user_id',
      'reason',
      'details',
      'hide_session',
      'block_user',
    });
    final targets = <String, String>{
      for (final key in _reportReasons.keys)
        if (body[key] case final String value) key: value,
    };
    if (targets.length != 1) {
      throw const TikumApiException(
        400,
        reportTargetError,
        code: 'VALIDATION_FAILED',
      );
    }
    final key = targets.keys.single;
    final id = targets.values.single;
    final hide = body['hide_session'];
    final blockUser = body['block_user'];
    if ((hide != null && hide is! bool) ||
        (blockUser != null && blockUser is! bool)) {
      throw _invalid('hide_session and block_user must be true or false.');
    }
    if (hide == true && key != 'session_id') {
      throw _invalid('hide_session is only allowed on session reports');
    }
    if (blockUser == true && key != 'user_id') {
      throw _invalid('block_user is only allowed on user reports');
    }
    final details = body['details'];
    if (details != null && (details is! String || details.length > 500)) {
      throw _invalid('details must be at most 500 characters.');
    }
    switch (key) {
      case 'message_id':
        final m =
            _b._chats.messages.where((x) => x['id'] == id).firstOrNull ??
            (throw _notFound('message $id'));
        if (m['sender_id'] == _me) {
          throw _invalid("You can't report your own message.");
        }
      case 'session_id':
        final s = _b._findSession(id) ?? (throw _notFound('/sessions/$id'));
        if (s['host_id'] == _me) {
          throw _invalid("You can't report your own session.");
        }
      default:
        if (_b._person(id) == null) throw _notFound('/users/$id');
        if (id == _me) throw _invalid("You can't report yourself.");
    }
    if (!_reportReasons[key]!.contains(body['reason'])) {
      throw _invalid('Choose a reason.');
    }
    final existing = reports
        .where(
          (r) =>
              r['reporter_id'] == _me &&
              r[key] == id &&
              r['status'] == 'pending',
        )
        .firstOrNull;
    final row =
        existing ??
        <String, Object?>{
          'id': 'r-new-${_b._nextId++}',
          'reporter_id': _me,
          'message_id': key == 'message_id' ? id : null,
          'session_id': key == 'session_id' ? id : null,
          'user_id': key == 'user_id' ? id : null,
          'reason': body['reason'],
          'details': details,
          'status': 'pending',
          'created_at': _nowIso(),
        };
    if (existing == null) reports.add(row);
    if (hide == true) hiddenSessionIds.add(id);
    if (blockUser == true) block({'user_id': id});
    return {
      'id': row['id'],
      'status': row['status'],
      'created_at': row['created_at'],
    };
  }
}
