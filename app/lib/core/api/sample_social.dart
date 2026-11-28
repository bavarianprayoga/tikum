part of 'sample_backend.dart';

/// PATCH /me: the username belongs to someone else (same text as sign-up).
const String usernameTakenError = 'This username is taken. Try another one.';

/// POST /me/password: the new password is too weak (same text as sign-up).
const String weakPasswordError =
    'Too short: use at least 8 characters, with a letter and a number.';

/// POST /me/password: the current password is wrong. In sample mode any
/// current password of 8 or more characters is accepted.
const String wrongCurrentPasswordError = "That's not your current password";

/// POST /reports without exactly one of message_id, session_id, user_id.
const String reportTargetError =
    'A report needs exactly one message, session or user.';

/// The Notifications tab each `notifications.type` is listed under.
const Map<String, String> _notificationTab = {
  'session_reminder': 'sessions',
  'under_minimum': 'sessions',
  'price_changed': 'sessions',
  'request_approved': 'sessions',
  'session_cancelled': 'sessions',
  'session_updated': 'sessions',
  'invitation': 'sessions',
  'friend_request': 'friends',
  'friend_accepted': 'friends',
  'report_reviewed': 'system',
  'password_changed': 'system',
  'message_request_removed': 'system',
  'terms_updated': 'system',
};

/// Titles of system notifications (the other types use the session name or
/// the person's name).
const Map<String, String> _systemTitles = {
  'report_reviewed': 'Report reviewed',
  'password_changed': 'Password changed',
  'message_request_removed': 'Message request removed',
  'terms_updated': 'Terms & privacy policy updated',
};

/// Types shown in "Needs your action" while their action is still open.
const Set<String> _actionTypes = {'under_minimum', 'invitation'};

const List<String> _notificationTabs = ['sessions', 'friends', 'system'];
const List<String> _settingChannels = ['push', 'email'];
const List<String> _settingTypes = [
  'session_updates',
  'reminders',
  'messages',
  'invitations',
  'recommendations',
];

/// Friends and System notifications younger than this are listed under
/// "New", older ones under "Earlier".
const Duration _newWindow = Duration(days: 2);

/// The milestone-5 part of [SampleBackend]: `notifications`,
/// `notification_settings`, `friendships` routes, other users' profiles,
/// `blocks` and `reports`.
///
/// Sample-only data (not thesis columns; the real backend would need them or
/// derive them):
/// - `notifications.actor_id`: the person a notification is about (Nadia's
///   request, Kevin accepted). The real `notifications` table has no such
///   column; the API would need it or put the name in `content`.
/// - `friendships.request_context`: "Met at Board Game Night". The real API
///   would derive it from the sessions both people shared.
/// - `profiles.friends_count` and `next_session_label` on people: fixed
///   Figma numbers and lines; the real API counts and derives them.
/// - `user_interests.json` holds the interests of other people (the thesis
///   table `user_interests`; mine stay in me.json).
/// - `friend_suggestions.json`: "People from your sessions" with their
///   context line. The real API would derive it from shared sessions.
/// - `reports.details`: the optional "Details" text. The thesis `reports`
///   table has no column for it yet.
/// - Hiding a session (POST /reports {hide_session: true}) only lives in
///   memory: there is no thesis table for hidden sessions yet.
///
/// "Needs your action" (GET /notifications?tab=sessions) is computed: the
/// `under_minimum` and `invitation` notifications whose action is still
/// open (a session I host that is under its minimum after the deadline, or
/// my pending invitation to a session that is still joinable).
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

  /// Non-empty parts joined with " · ", or null.
  String? _joinParts(List<String?> parts) {
    final kept = parts.whereType<String>().where((p) => p.isNotEmpty);
    return kept.isEmpty ? null : kept.join(' · ');
  }

  String _mutualText(int count, {bool long = false}) {
    if (!long) return '$count mutual';
    return '$count mutual ${count == 1 ? 'friend' : 'friends'}';
  }

  _Row _personRow(String id) =>
      _b._person(id) ?? (throw TikumApiException(404, 'Not found: /users/$id'));

  String _requireUserId(_Row body) {
    final userId = body['user_id'];
    if (userId is! String || userId.isEmpty) {
      throw const TikumApiException(422, 'user_id is required.');
    }
    if (userId == _me || _b._person(userId) == null) {
      throw TikumApiException(404, 'Not found: /users/$userId');
    }
    return userId;
  }

  // ------------------------------------------------------------ friendships

  _Row? _friendshipWith(String userId) => _b._friendships
      .where(
        (f) =>
            (f['requester_id'] == _me && f['addressee_id'] == userId) ||
            (f['addressee_id'] == _me && f['requester_id'] == userId),
      )
      .firstOrNull;

  /// `none`, `friends`, `requested_by_me` or `requested_me`.
  String _friendshipStatus(String userId) {
    final f = _friendshipWith(userId);
    if (f == null) return 'none';
    if (f['status'] == 'accepted') return 'friends';
    return f['requester_id'] == _me ? 'requested_by_me' : 'requested_me';
  }

  /// When we became friends (for the order of GET /friends).
  DateTime friendSince(String userId) {
    final at = _friendshipWith(userId)?['created_at'];
    return at is String ? _t(at) : DateTime.utc(2000);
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

  /// A friendship of mine by its id, or by the other person's user id.
  _Row _findFriendship(String id) =>
      _b._friendships
          .where(
            (f) =>
                f['id'] == id &&
                (f['requester_id'] == _me || f['addressee_id'] == _me),
          )
          .firstOrNull ??
      _friendshipWith(id) ??
      (throw TikumApiException(404, 'Not found: /friends/$id'));

  _Row _requestJson(_Row f) {
    final userId = f['requester_id'] as String;
    final mutual = _b._mutualFriendCount(userId);
    final context = f['request_context'] as String?;
    return {
      'id': f['id'],
      'user': _b._profileJson(userId),
      'created_at': f['created_at'],
      'context': context,
      'mutual_count': mutual,
      'subtitle': _joinParts([context, if (mutual > 0) _mutualText(mutual)]),
    };
  }

  /// GET /friends?requests=true: pending requests to me, newest first.
  List<_Row> friendRequests() {
    final rows =
        _b._friendships
            .where(
              (f) =>
                  f['status'] == 'pending' &&
                  f['addressee_id'] == _me &&
                  !isBlocked(f['requester_id'] as String),
            )
            .toList()
          ..sort((a, b) => _t(b['created_at']).compareTo(_t(a['created_at'])));
    return rows.map(_requestJson).toList();
  }

  /// POST /friends {user_id}: sends a request (pending). When that person
  /// already asked me, it accepts their request instead. With
  /// {restore: friendship} it is the sample-only Undo of a DELETE.
  _Row sendFriendRequest(_Row body) {
    final restore = body['restore'];
    if (restore is Map) {
      return _restoreFriendship(Map<String, Object?>.from(restore));
    }
    final userId = _requireUserId(body);
    if (isBlocked(userId)) {
      throw const TikumApiException(409, 'Unblock this person first.');
    }
    final existing = _friendshipWith(userId);
    if (existing != null) {
      if (existing['status'] == 'pending' && existing['addressee_id'] == _me) {
        _accept(existing);
      }
      return Map<String, Object?>.of(existing);
    }
    final row = <String, Object?>{
      'id': 'f-new-${_b._nextId++}',
      'requester_id': _me,
      'addressee_id': userId,
      'status': 'pending',
      'created_at': _nowIso(),
    };
    _b._friendships.add(row);
    return Map<String, Object?>.of(row);
  }

  _Row _restoreFriendship(_Row row) {
    final requester = row['requester_id'];
    final addressee = row['addressee_id'];
    if (requester is! String ||
        addressee is! String ||
        (requester != _me && addressee != _me)) {
      throw const TikumApiException(422, 'Invalid friendship to restore.');
    }
    final other = requester == _me ? addressee : requester;
    _personRow(other);
    final existing = _friendshipWith(other);
    if (existing != null) return Map<String, Object?>.of(existing);
    final status = row['status'] == 'accepted' ? 'accepted' : 'pending';
    final restored = <String, Object?>{
      'id': row['id'] is String ? row['id'] : 'f-new-${_b._nextId++}',
      'requester_id': requester,
      'addressee_id': addressee,
      'status': status,
      'created_at': row['created_at'] is String
          ? row['created_at']
          : _nowIso(),
      'request_context': row['request_context'],
    };
    _b._friendships.add(restored);
    if (status == 'accepted') _adjustFriendsCount(restored, 1);
    return Map<String, Object?>.of(restored);
  }

  void _accept(_Row f) {
    f['status'] = 'accepted';
    _adjustFriendsCount(f, 1);
  }

  /// PATCH /friends/{id} {status: accepted}: accepts a request to me.
  _Row patchFriendship(String id, _Row body) {
    if (body['status'] != 'accepted') {
      throw const TikumApiException(400, 'status must be accepted.');
    }
    final f = _findFriendship(id);
    if (f['status'] != 'accepted') {
      if (f['addressee_id'] != _me) {
        throw const TikumApiException(
          409,
          'Only the person who got the request can accept it.',
        );
      }
      _accept(f);
    }
    return Map<String, Object?>.of(f);
  }

  /// DELETE /friends/{id}: declines a request to me, cancels mine, or
  /// unfriends (the row is deleted). Returns the deleted row for Undo.
  _Row deleteFriendship(String id) {
    final f = _findFriendship(id);
    _removeFriendship(f);
    return Map<String, Object?>.of(f);
  }

  // ------------------------------------------------------------ users

  List<int> _interestIdsOf(String userId) {
    if (userId == _me) return _b._interestIds;
    return [
      for (final r in userInterests)
        if (r['user_id'] == userId) (r['category_id'] as num).toInt(),
    ];
  }

  /// A person in a list (search, suggestions): profile plus `subtitle`,
  /// `friendship_status`, `friendship_id` and `mutual_count`.
  _Row _entryJson(String userId, String? subtitle) => {
    ..._b._profileJson(userId),
    'subtitle': subtitle,
    'friendship_status': _friendshipStatus(userId),
    'friendship_id': _friendshipWith(userId)?['id'],
    'mutual_count': _b._mutualFriendCount(userId),
  };

  /// GET /users/{id}: profile, stats, interests, the sessions they host
  /// next, our friendship and the mutual friends.
  _Row userProfile(String id) {
    _personRow(id);
    final isMe = id == _me;
    final hosting =
        _b._sessions
            .where(
              (s) =>
                  s['host_id'] == id &&
                  !_b._isVariant(s) &&
                  !_b._isInactive(s) &&
                  !_b._isEnded(s) &&
                  !hiddenSessionIds.contains(s['id']),
            )
            .toList()
          ..sort(_b._byStart);
    final interestIds = _interestIdsOf(id);
    return {
      ..._b._profileJson(id),
      'interests': [
        for (final c in _b._categories)
          if (interestIds.contains(c['id'])) _b._categoryJson(c),
      ],
      'hosting_soon': hosting.map(_b._sessionJson).toList(),
      'friendship_status': isMe ? 'none' : _friendshipStatus(id),
      'friendship_id': isMe ? null : _friendshipWith(id)?['id'],
      'mutual_count': isMe ? 0 : _b._mutualFriendCount(id),
      'friends_count': friendsCount(id),
      'is_me': isMe,
      'is_blocked': !isMe && isBlocked(id),
    };
  }

  /// GET /users?q=: people whose name or username contains q (blocked
  /// people and I are left out). Subtitle "@raka · 2 mutual".
  List<_Row> searchUsers(Map<String, String> params) {
    var q = (params['q'] ?? '').trim().toLowerCase();
    if (q.startsWith('@')) q = q.substring(1);
    if (q.isEmpty) return <_Row>[];
    return [
      for (final p in _b._people)
        if (!isBlocked(p['id'] as String) &&
            ((p['name'] as String).toLowerCase().contains(q) ||
                (p['username'] as String).toLowerCase().contains(q)))
          _entryJson(
            p['id'] as String,
            _joinParts([
              '@${p['username']}',
              if (_b._mutualFriendCount(p['id'] as String) case final n
                  when n > 0)
                _mutualText(n),
            ]),
          ),
    ];
  }

  /// GET /users/suggestions: "People from your sessions" (not friends, not
  /// blocked), e.g. "Joined your Coffee Cupping · 2 mutual".
  List<_Row> suggestionList() => [
    for (final s in suggestions)
      if (s['user_id'] case final String id
          when _b._person(id) != null &&
              !isBlocked(id) &&
              _friendshipStatus(id) != 'friends')
        _entryJson(
          id,
          _joinParts([
            s['context'] as String?,
            if (_b._mutualFriendCount(id) case final n when n > 0)
              _mutualText(n),
          ]),
        ),
  ];

  // ------------------------------------------------------------ notifications

  List<_Row> _mine() =>
      notifications.where((n) => n['user_id'] == _me).toList()
        ..sort((a, b) => _t(b['sent_at']).compareTo(_t(a['sent_at'])));

  String _tabOf(_Row n) => _notificationTab[n['type']] ?? 'system';

  /// The session (and my pending invitation) of an action notification
  /// whose action is still open, else null.
  ({_Row session, _Row? invitation})? _actionable(_Row n) {
    final sessionId = n['session_id'];
    if (sessionId is! String) return null;
    final s = _b._findSession(sessionId);
    if (s == null || _b._isInactive(s) || _b._isEnded(s)) return null;
    switch (n['type']) {
      case 'under_minimum':
        if (s['host_id'] != _me || !_b._isPastDeadline(s)) return null;
        final joined = _b._joinedUserIds(sessionId).length;
        if (joined >= _b._int(s['min_participants'])) return null;
        return (session: s, invitation: null);
      case 'invitation':
        if (_b._isPastDeadline(s)) return null;
        final inv = _b._invitations
            .where(
              (i) =>
                  i['session_id'] == sessionId &&
                  i['user_id'] == _me &&
                  i['status'] == 'pending',
            )
            .lastOrNull;
        if (inv == null) return null;
        return (session: s, invitation: inv);
    }
    return null;
  }

  _Row? _actionJson(_Row n) {
    final found = _actionable(n);
    if (found == null) return null;
    final s = found.session;
    final inv = found.invitation;
    final message = inv == null
        ? 'Only ${_b._joinedUserIds(s['id'] as String).length} of the '
              '${_b._int(s['min_participants'])} needed have joined.'
        : (n['content'] as String? ?? '');
    return {
      'kind': n['type'],
      'notification_id': n['id'],
      'message': message,
      'sent_at': n['sent_at'],
      'is_read': n['is_read'] == true,
      'invitation_id': inv?['id'],
      'note': inv == null
          ? null
          : 'Invitation valid until '
                '${dayTimeLabel(_t(s['confirmation_deadline']))} or until full',
      'session': _b._sessionJson(s),
    };
  }

  /// Under-minimum sessions first, then invitations, oldest first.
  int _actionOrder(_Row a, _Row b) {
    int rank(_Row r) => r['kind'] == 'under_minimum' ? 0 : 1;
    final byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    return _t(a['sent_at']).compareTo(_t(b['sent_at']));
  }

  _Row _notificationJson(_Row n) {
    final type = n['type'] as String;
    final sessionId = n['session_id'] as String?;
    final session = sessionId == null ? null : _b._findSession(sessionId);
    final actorId = n['actor_id'] as String?;
    final String title;
    if (session != null) {
      title = session['name'] as String? ?? 'Session';
    } else if (actorId != null && _tabOf(n) == 'friends') {
      title = (_b._person(actorId)?['name'] as String?) ?? 'Someone';
    } else {
      title = _systemTitles[type] ?? 'Tikum';
    }
    String? detail;
    String? friendRequestId;
    if (type == 'friend_request' && actorId != null) {
      final f = _friendshipWith(actorId);
      if (f != null && f['requester_id'] == actorId) {
        if (f['status'] == 'pending') friendRequestId = f['id'] as String;
        final mutual = _b._mutualFriendCount(actorId);
        detail = _joinParts([
          f['request_context'] as String?,
          if (mutual > 0) _mutualText(mutual, long: true),
        ]);
      }
    }
    return {
      'id': n['id'],
      'user_id': n['user_id'],
      'session_id': sessionId,
      'type': type,
      'content': n['content'],
      'is_read': n['is_read'] == true,
      'sent_at': n['sent_at'],
      'tab': _tabOf(n),
      'title': title,
      'actor': actorId == null ? null : _b._profileJson(actorId),
      'session': session == null ? null : _b._sessionJson(session),
      'detail': detail,
      'friend_request_id': friendRequestId,
    };
  }

  int _unreadIn(String tab) {
    var count = 0;
    for (final n in notifications) {
      if (n['user_id'] != _me || n['is_read'] == true) continue;
      if (_tabOf(n) != tab) continue;
      if (_actionTypes.contains(n['type']) && _actionable(n) == null) continue;
      count++;
    }
    return count;
  }

  /// Unread notifications in all tabs (actions that are no longer open are
  /// not counted).
  int unreadTotal() =>
      _notificationTabs.fold(0, (sum, tab) => sum + _unreadIn(tab));

  /// GET /notifications?tab=sessions|friends|system.
  _Row notificationsTab(Map<String, String> params) {
    final tab = params['tab'] ?? 'sessions';
    if (!_notificationTabs.contains(tab)) {
      throw const TikumApiException(
        400,
        'tab must be sessions, friends or system.',
      );
    }
    final inTab = _mine().where((n) => _tabOf(n) == tab).toList();
    final actions = <_Row>[
      if (tab == 'sessions')
        for (final n in inTab)
          if (_actionTypes.contains(n['type']))
            if (_actionJson(n) case final action?) action,
    ]..sort(_actionOrder);
    final rest = inTab.where((n) => !_actionTypes.contains(n['type'])).toList();
    final now = tikumNow();
    bool isNew(_Row n) =>
        tab != 'sessions' && now.difference(_t(n['sent_at'])) < _newWindow;
    return {
      'tab': tab,
      'needs_action': actions,
      'new': [
        for (final n in rest)
          if (isNew(n)) _notificationJson(n),
      ],
      'earlier': [
        for (final n in rest)
          if (!isNew(n)) _notificationJson(n),
      ],
      'unread_by_tab': <String, Object?>{
        for (final t in _notificationTabs) t: _unreadIn(t),
      },
      'unread_total': unreadTotal(),
    };
  }

  /// PATCH /notifications/{id} {is_read}.
  _Row patchNotification(String id, _Row body) {
    final n =
        notifications
            .where((x) => x['id'] == id && x['user_id'] == _me)
            .firstOrNull ??
        (throw TikumApiException(404, 'Not found: /notifications/$id'));
    final isRead = body['is_read'];
    if (isRead is! bool) {
      throw const TikumApiException(422, 'is_read must be true or false.');
    }
    n['is_read'] = isRead;
    return _notificationJson(n);
  }

  // ------------------------------------------------------------ settings

  _Row? _setting(String channel, String type) => settings
      .where(
        (s) =>
            s['user_id'] == _me && s['channel'] == channel && s['type'] == type,
      )
      .firstOrNull;

  /// GET /me/notification-settings: {channel, type, is_enabled} rows.
  List<_Row> settingsJson() => [
    for (final channel in _settingChannels)
      for (final type in _settingTypes)
        if (_setting(channel, type) case final s?)
          {'channel': channel, 'type': type, 'is_enabled': s['is_enabled'] == true},
  ];

  /// PUT /me/notification-settings {settings: [{channel, type, is_enabled}]}.
  /// Rows not sent keep their value.
  List<_Row> putSettings(_Row body) {
    final list = body['settings'];
    if (list is! List) {
      throw const TikumApiException(
        422,
        'settings must be a list of {channel, type, is_enabled}.',
      );
    }
    final updates = <(String, String, bool)>[];
    for (final item in list) {
      if (item is! Map) {
        throw const TikumApiException(422, 'Invalid notification setting.');
      }
      final channel = item['channel'];
      final type = item['type'];
      final enabled = item['is_enabled'];
      if (channel is! String ||
          !_settingChannels.contains(channel) ||
          type is! String ||
          !_settingTypes.contains(type) ||
          enabled is! bool) {
        throw const TikumApiException(422, 'Invalid notification setting.');
      }
      updates.add((channel, type, enabled));
    }
    for (final (channel, type, enabled) in updates) {
      final row = _setting(channel, type);
      if (row != null) {
        row['is_enabled'] = enabled;
      } else {
        settings.add({
          'user_id': _me,
          'channel': channel,
          'type': type,
          'is_enabled': enabled,
        });
      }
    }
    return settingsJson();
  }

  // ------------------------------------------------------------ account

  bool _isStrongPassword(String p) =>
      p.length >= 8 &&
      RegExp(r'[A-Za-z]').hasMatch(p) &&
      RegExp(r'\d').hasMatch(p);

  /// POST /me/password {current, new}. In the real app this goes through
  /// Supabase Auth; the sample accepts any current password of 8+
  /// characters.
  _Row changePassword(_Row body) {
    final current = body['current'];
    final next = body['new'];
    if (current is! String || current.length < 8) {
      throw const TikumApiException(422, wrongCurrentPasswordError);
    }
    if (next is! String || !_isStrongPassword(next)) {
      throw const TikumApiException(422, weakPasswordError);
    }
    return {'ok': true};
  }

  /// DELETE /me (sample: nothing is removed).
  _Row deleteAccount() => {'ok': true};

  // ------------------------------------------------------------ blocks

  bool isBlocked(String userId) => blocks.any(
    (b) => b['blocker_id'] == _me && b['blocked_id'] == userId,
  );

  _Row _blockJson(_Row b) => {
    'id': b['id'],
    'blocker_id': b['blocker_id'],
    'blocked_id': b['blocked_id'],
    'created_at': b['created_at'],
    'user': _b._profileJson(b['blocked_id'] as String),
  };

  /// GET /blocks: people I blocked, last blocked first.
  List<_Row> blockList() {
    final rows = blocks.where((b) => b['blocker_id'] == _me).toList()
      ..sort((a, b) => _t(b['created_at']).compareTo(_t(a['created_at'])));
    return rows.map(_blockJson).toList();
  }

  /// POST /blocks {user_id}. Blocking also removes our friendship or
  /// friend request. `created_at` (sample-only) restores the original date
  /// for Undo of an unblock.
  _Row block(_Row body) {
    final userId = _requireUserId(body);
    final existing = blocks
        .where((b) => b['blocker_id'] == _me && b['blocked_id'] == userId)
        .firstOrNull;
    if (existing != null) return _blockJson(existing);
    final at = body['created_at'];
    final parsed = at is String ? DateTime.tryParse(at) : null;
    final row = <String, Object?>{
      'id': 'b-new-${_b._nextId++}',
      'blocker_id': _me,
      'blocked_id': userId,
      'created_at': parsed == null ? _nowIso() : jakartaIso(parsed),
    };
    blocks.add(row);
    final f = _friendshipWith(userId);
    if (f != null) _removeFriendship(f);
    return _blockJson(row);
  }

  /// DELETE /blocks/{user_id}. Returns the removed block (for Undo).
  _Row unblock(String userId) {
    final row =
        blocks
            .where((b) => b['blocker_id'] == _me && b['blocked_id'] == userId)
            .firstOrNull ??
        (throw TikumApiException(404, 'Not found: /blocks/$userId'));
    blocks.remove(row);
    return _blockJson(row);
  }

  // ------------------------------------------------------------ reports

  /// POST /reports {reason, details, message_id | session_id | user_id,
  /// also_block, hide_session}. Exactly one target (422 otherwise).
  /// also_block blocks the reported user, the session's host or the
  /// message's sender; hide_session (session reports only) hides the
  /// session from Home and search.
  _Row createReport(_Row body) {
    final rawReason = body['reason'];
    final reason = rawReason is String ? rawReason.trim() : '';
    if (reason.isEmpty) {
      throw const TikumApiException(422, 'Choose a reason.');
    }
    final targets = <String, String>{
      for (final key in const ['message_id', 'session_id', 'user_id'])
        if (body[key] case final String value when value.isNotEmpty)
          key: value,
    };
    if (targets.length != 1) {
      throw const TikumApiException(422, reportTargetError);
    }
    final key = targets.keys.single;
    final id = targets.values.single;
    String? offenderId;
    switch (key) {
      case 'message_id':
        final m =
            _b._chats.messages.where((x) => x['id'] == id).firstOrNull ??
            (throw TikumApiException(404, 'Not found: message $id'));
        offenderId = m['sender_id'] as String?;
      case 'session_id':
        offenderId = _b._sessionRow(id)['host_id'] as String?;
      default:
        _personRow(id);
        if (id == _me) {
          throw const TikumApiException(422, "You can't report yourself.");
        }
        offenderId = id;
    }
    final hide = body['hide_session'] == true;
    if (hide && key != 'session_id') {
      throw const TikumApiException(422, 'Only a session can be hidden.');
    }
    final rawDetails = body['details'];
    final details = rawDetails is String ? rawDetails.trim() : '';
    final row = <String, Object?>{
      'id': 'r-new-${_b._nextId++}',
      'reporter_id': _me,
      'message_id': key == 'message_id' ? id : null,
      'session_id': key == 'session_id' ? id : null,
      'user_id': key == 'user_id' ? id : null,
      'reason': reason,
      'status': 'pending',
      'created_at': _nowIso(),
      'details': details.isEmpty ? null : details,
    };
    reports.add(row);

    String? blockedId;
    if (body['also_block'] == true && offenderId != null && offenderId != _me) {
      block({'user_id': offenderId});
      blockedId = offenderId;
    }
    if (hide) hiddenSessionIds.add(id);
    return {...row, 'blocked_user_id': blockedId, 'session_hidden': hide};
  }
}
