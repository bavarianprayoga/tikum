part of 'sample_backend.dart';

/// Most attachments one message may carry (thesis, after Tabel 3.30).
const int maxAttachmentsPerMessage = 10;

/// Error text when a message has more than [maxAttachmentsPerMessage]
/// attachments (also the Toast text of the attachment tray).
const String tooManyAttachmentsMessage = 'You can send up to 10 items at once';

/// The chat part of [SampleBackend] (milestone 4): rows of `chat_rooms`,
/// `chat_members`, `messages` and `message_attachments`, and the routes
/// under /chats.
///
/// Sample-only row fields (not thesis columns; the real backend would need
/// them or derive them):
/// - `messages.kind`: `text` or `system` ("Bima joined the session"). The
///   real `messages` table has no such column yet.
/// - `message_attachments.duration_seconds`: video length ("0:12"). In sample
///   mode a video's `file_path` is a bundled poster image.
/// - `chat_rooms.hidden_from_list`: a Figma state whose messages are dated
///   after the sample clock (archived Karaoke Night). It is left out of
///   GET /chats but opens through GET /chats/for-session/s5 and /chats/{id}.
/// - `profiles.last_seen_seconds_ago` (people.json): how long before now
///   the person was last in the app, read at request time so the demo
///   stays "online" (Sari) or "last seen today" (Raka) on any clock. The
///   API stores `last_seen_at`.
///
/// GET /chats/{id} and GET /chats/for-session/{session_id} are sample
/// helpers: the real API can return the room inside GET /chats and
/// chat_room_id inside GET /sessions/{id}. `chat_rooms.pinned_message_id`
/// and the messages' `edited_at`, `is_forwarded`, `mentions` (user ids) and
/// `mention_ranges` are kept on the rows.
class _ChatStore {
  _ChatStore(
    this._b, {
    required this.rooms,
    required this.members,
    required this.messages,
    required this.attachments,
  });

  final SampleBackend _b;
  final List<_Row> rooms;
  final List<_Row> members;
  final List<_Row> messages;
  final List<_Row> attachments;

  /// `message_reactions` rows (`message_id`, `user_id`, `emoji`), oldest
  /// first.
  final List<_Row> reactions = [];

  /// `message_hides` rows (`message_id`, `user_id`): Delete for me.
  final List<_Row> hides = [];

  String get _me => _b._meId;

  DateTime _t(Object? value) => DateTime.parse(value as String);

  String _nowIso() => jakartaIso(tikumNow());

  // ------------------------------------------------------------ routing

  Object? handle(
    String method,
    String path,
    List<String> segments,
    Map<String, String> params,
    _Row body,
  ) {
    switch ((method, segments)) {
      case ('GET', ['chats']):
        return {
          'items': _list(params['filter'] ?? 'active'),
          'next_cursor': null,
        };
      case ('POST', ['chats']):
        return _create(body);
      case ('GET', ['chats', final id]):
        return _roomJson(_room(id), withMembers: true);
      case ('PATCH', ['chats', final id]):
        return _patch(id, body);
      case ('POST', ['chats', final id, 'members']):
        return _addMembers(id, body);
      case ('POST', ['chats', final id, 'leave']):
        return _leave(id);
      case ('GET', ['chats', final id, 'messages']):
        return params['q'] == null
            ? _messagesPage(id, params)
            : _search(id, params);
      case ('GET', ['chats', final id, 'media']):
        return _media(id, params);
      case ('POST', ['chats', final id, 'messages']):
        return _send(id, body);
      case ('POST', ['chats', final id, 'read']):
        _myMember(_room(id))['last_read_at'] = _nowIso();
        return null; // 204
      case ('DELETE', ['chats', final id, 'messages', final messageId]):
        return _unsend(id, messageId);
      case ('PATCH', ['chats', final id, 'messages', final messageId]):
        return _edit(id, messageId, body);
      case ('PUT', ['chats', final id, 'pinned-message']):
        return _pinMessage(id, body['message_id']);
      case ('DELETE', ['chats', final id, 'pinned-message']):
        return _unpinMessage(id);
      case (
        'PUT',
        ['chats', final id, 'messages', final messageId, 'reaction'],
      ):
        return _react(id, messageId, body['emoji']);
      case (
        'DELETE',
        ['chats', final id, 'messages', final messageId, 'reaction'],
      ):
        return _unreact(id, messageId);
      case ('POST', ['chats', final id, 'messages', final messageId, 'hide']):
        return _hide(id, messageId);
    }
    throw TikumApiException(404, 'Not found: $path');
  }

  // ------------------------------------------------------------ lookups

  _Row? _findRoom(String id) => rooms.where((r) => r['id'] == id).firstOrNull;

  _Row? _member(String roomId, String userId) => members
      .where((m) => m['chat_room_id'] == roomId && m['user_id'] == userId)
      .firstOrNull;

  List<_Row> _membersOf(String roomId) =>
      members.where((m) => m['chat_room_id'] == roomId).toList();

  /// A room I am a member of (404 otherwise, chats.md).
  _Row _room(String id) {
    final room = _findRoom(id);
    if (room == null || _member(id, _me) == null) {
      throw TikumApiException(404, 'Not found: /chats/$id', code: 'NOT_FOUND');
    }
    return room;
  }

  _Row _myMember(_Row room) => _member(room['id'] as String, _me)!;

  /// The other person of a direct chat.
  String? _otherId(_Row room) {
    for (final m in _membersOf(room['id'] as String)) {
      if (m['user_id'] != _me) return m['user_id'] as String;
    }
    return null;
  }

  _Row? _session(_Row room) {
    final id = room['session_id'];
    return id is String ? _b._findSession(id) : null;
  }

  /// Messages of a room by sent_at (ties keep insertion order); unsent
  /// messages are left out unless [includeUnsent].
  List<_Row> _roomMessages(String roomId, {bool includeUnsent = false}) {
    final list = <(int, _Row)>[];
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (m['chat_room_id'] != roomId) continue;
      if (!includeUnsent && m['unsent_at'] != null) continue;
      list.add((i, m));
    }
    list.sort((a, b) {
      final c = _t(a.$2['sent_at']).compareTo(_t(b.$2['sent_at']));
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    return [for (final e in list) e.$2];
  }

  List<_Row> _attachmentsOf(String messageId) =>
      attachments.where((a) => a['message_id'] == messageId).toList();

  /// Deleted for me (`message_hides`).
  bool _hiddenFromMe(_Row m) =>
      hides.any((h) => h['message_id'] == m['id'] && h['user_id'] == _me);

  /// A message of the room ([kind] text unless null), or 404.
  _Row _messageIn(String roomId, String messageId, {bool textOnly = true}) {
    final m = messages
        .where(
          (x) =>
              x['id'] == messageId &&
              x['chat_room_id'] == roomId &&
              (!textOnly || x['kind'] != 'system'),
        )
        .firstOrNull;
    if (m == null) {
      throw TikumApiException(
        404,
        "This isn't available anymore",
        code: 'NOT_FOUND',
      );
    }
    return m;
  }

  void _checkWritable(_Row room) {
    if (_archived(room)) {
      throw const TikumApiException(
        409,
        "This chat is archived, so you can't send messages",
        code: 'CHAT_ARCHIVED',
      );
    }
  }

  /// chats.md § Blocks: in a direct room whose other member I blocked, my
  /// sends and reactions are refused (their side isn't simulated: nobody
  /// blocks me in the sample).
  void _checkNotBlocker(_Row room) {
    if (room['type'] != 'direct') return;
    final otherId = _otherId(room);
    if (otherId != null && _b._social.isBlocked(otherId)) {
      throw const TikumApiException(
        403,
        "You can't message this person",
        code: 'MESSAGE_NOT_ALLOWED',
      );
    }
  }

  /// A direct chat with a request_status whose first message was sent by
  /// the other person: a message request to me.
  bool _requestFromOther(_Row room) {
    if (room['type'] != 'direct' || room['request_status'] == null) {
      return false;
    }
    final first = _roomMessages(
      room['id'] as String,
      includeUnsent: true,
    ).firstOrNull;
    return first != null && first['sender_id'] != _me;
  }

  bool _isPendingRequest(_Row room) =>
      room['request_status'] == 'pending' && _requestFromOther(room);

  /// is_archived, which the API also sets when the session is cancelled or
  /// rescheduled.
  bool _archived(_Row room) {
    if (room['is_archived'] == true) return true;
    final status = _session(room)?['status'];
    if (status == 'cancelled' || status == 'rescheduled') {
      room['is_archived'] = true;
      return true;
    }
    return false;
  }

  // ------------------------------------------------------------ JSON

  /// The system event of a fixture line ("Bima joined the session").
  String? _event(_Row m) {
    if (m['kind'] != 'system') return null;
    if (m['event'] is String) return m['event'] as String;
    final c = (m['content'] as String?) ?? '';
    if (c.contains('created the group')) return 'group_created';
    if (c.contains('to the group')) return 'member_added';
    if (c.contains('joined the session')) return 'joined_session';
    if (c.contains('left the session')) return 'left_session';
    if (c.contains('moved this to a new session')) return 'rescheduled';
    if (c.contains('cancelled')) return 'cancelled';
    return null;
  }

  /// The added person of a member_added line ("Bima added Sari ...").
  String? _subjectId(_Row m) {
    if (m['subject_id'] is String) return m['subject_id'] as String;
    if (_event(m) != 'member_added') return null;
    final match = RegExp(r'added (\S+) to')
        .firstMatch((m['content'] as String?) ?? '');
    final name = match?.group(1);
    if (name == null) return null;
    return _b._people
        .where((p) => (p['name'] as String).split(' ').first == name)
        .map((p) => p['id'] as String)
        .firstOrNull;
  }

  /// Messages from others (not system ones) after my last_read_at.
  int _unread(_Row room) {
    final id = room['id'] as String;
    final readAt = _member(id, _me)?['last_read_at'];
    final since = readAt == null ? null : _t(readAt);
    return _roomMessages(id)
        .where(
          (m) =>
              m['sender_id'] != _me &&
              m['kind'] != 'system' &&
              (since == null || _t(m['sent_at']).isAfter(since)),
        )
        .length;
  }

  /// Attachment (objects.md § Message): sample files are asset paths, so
  /// the "signed URL" is the path itself (a video's file is its poster).
  _Row _attachmentJson(_Row a) {
    final isVideo = a['media_type'] == 'video';
    return {
      'id': a['id'],
      'media_type': a['media_type'],
      'file_path': a['file_path'],
      'url': a['file_path'],
      'thumbnail_path': isVideo ? a['thumbnail_path'] ?? a['file_path'] : null,
      'thumbnail_url': isVideo ? a['thumbnail_path'] ?? a['file_path'] : null,
      'duration_seconds': isVideo ? a['duration_seconds'] : null,
      'width': a['width'],
      'height': a['height'],
    };
  }

  /// Message `reply_to`: the quoted message as it is now.
  _Row? _quoteJson(_Row m) {
    final quoted = messages
        .where((x) => x['id'] == m['reply_to_id'])
        .firstOrNull;
    if (quoted == null) return null;
    final unsent = quoted['unsent_at'] != null;
    return {
      'id': quoted['id'],
      'sender': _b._summaryJson(quoted['sender_id'] as String),
      'content': unsent ? null : quoted['content'],
      'media_types': unsent
          ? const <String>[]
          : [
              for (final a in _attachmentsOf(quoted['id'] as String))
                a['media_type'] as String,
            ],
      'unsent_at': quoted['unsent_at'],
      'is_removed': quoted['is_removed'] == true,
      'location': unsent ? null : quoted['location'],
    };
  }

  /// Message `reactions`: by emoji, the most chosen first (ties: the
  /// earliest), users in the order they reacted.
  List<_Row> _reactionsJson(String messageId) {
    final groups = <String, List<String>>{};
    for (final r in reactions.where((r) => r['message_id'] == messageId)) {
      (groups[r['emoji'] as String] ??= []).add(r['user_id'] as String);
    }
    final list = groups.entries.toList();
    // List.sort isn't stable: the first-reacted order breaks ties.
    final order = {for (var i = 0; i < list.length; i++) list[i].key: i};
    list.sort((a, b) {
      final c = b.value.length.compareTo(a.value.length);
      return c != 0 ? c : order[a.key]!.compareTo(order[b.key]!);
    });
    return [
      for (final e in list)
        {
          'emoji': e.key,
          'users': [for (final u in e.value) _b._summaryJson(u)],
        },
    ];
  }

  /// Message (objects.md § Message).
  _Row _messageJson(_Row m) {
    final id = m['id'] as String;
    final isSystem = m['kind'] == 'system';
    final unsent = m['unsent_at'] != null;
    final subject = _subjectId(m);
    return {
      'id': id,
      'chat_room_id': m['chat_room_id'],
      'sender': _b._summaryJson(m['sender_id'] as String),
      'kind': isSystem ? 'system' : 'text',
      'event': _event(m),
      'subject': subject == null ? null : _b._summaryJson(subject),
      'reply_to': _quoteJson(m),
      'reactions': _reactionsJson(id),
      'content': isSystem || unsent ? null : m['content'],
      'sent_at': m['sent_at'],
      'unsent_at': m['unsent_at'],
      'is_removed': m['is_removed'] == true,
      'edited_at': isSystem ? null : m['edited_at'],
      'is_forwarded': m['is_forwarded'] == true,
      'mentions': _mentionsJson(m),
      'mention_ranges': m['mention_ranges'] ?? const <Object?>[],
      'location': unsent ? null : m['location'],
      'attachments': unsent
          ? const <_Row>[]
          : _attachmentsOf(id).map(_attachmentJson).toList(),
    };
  }

  /// Message `mentions`: the mentioned members as profile summaries, by
  /// name.
  List<_Row> _mentionsJson(_Row m) {
    final ids = m['mentions'];
    if (ids is! List || ids.isEmpty) return const [];
    return [for (final id in ids) _b._summaryJson('$id')]..sort(
      (a, b) =>
          '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()),
    );
  }

  /// ChatRoom `pinned_message` (GET /chats/{id}): null without a pin, and
  /// when the message is unsent or deleted for me.
  _Row? _pinnedJson(_Row room) {
    final pinId = room['pinned_message_id'];
    if (pinId == null) return null;
    final m = messages
        .where((x) => x['id'] == pinId && x['chat_room_id'] == room['id'])
        .firstOrNull;
    if (m == null || m['unsent_at'] != null || _hiddenFromMe(m)) return null;
    return {
      'id': m['id'],
      'sender': _b._summaryJson(m['sender_id'] as String),
      'content': m['content'],
      'media_types': [
        for (final a in _attachmentsOf(m['id'] as String))
          a['media_type'] as String,
      ],
      'location': m['location'],
    };
  }

  /// MessagePreview (objects.md § ChatRoom `last_message`).
  _Row _previewJson(_Row m) {
    final unsent = m['unsent_at'] != null;
    final isSystem = m['kind'] == 'system';
    final subject = _subjectId(m);
    return {
      'id': m['id'],
      'sender_id': m['sender_id'],
      'sender_name': _b._summaryJson(m['sender_id'] as String)['name'],
      'event': _event(m),
      'subject_name': subject == null ? null : _b._summaryJson(subject)['name'],
      'content': isSystem || unsent ? null : m['content'],
      'media_types': unsent
          ? const <String>[]
          : [
              for (final a in _attachmentsOf(m['id'] as String))
                a['media_type'] as String,
            ],
      'sent_at': m['sent_at'],
      'unsent_at': m['unsent_at'],
      'is_removed': m['is_removed'] == true,
      'location': unsent ? null : m['location'],
    };
  }

  /// ChatRoom (objects.md § ChatRoom); [withMembers] for GET /chats/{id}
  /// and POST /chats/{id}/members.
  _Row _roomJson(_Row room, {bool withMembers = false}) {
    final id = room['id'] as String;
    // The latest message, unsent ones included (their content is null),
    // not one I deleted for me.
    final last = _roomMessages(
      id,
      includeUnsent: true,
    ).where((m) => !_hiddenFromMe(m)).lastOrNull;
    final otherId = room['type'] == 'direct' ? _otherId(room) : null;
    final session = _session(room);
    final roomMembers = _membersOf(id);
    return {
      'id': id,
      'type': room['type'],
      'name': room['type'] == 'group' ? room['name'] : null,
      'session': session == null ? null : _b._sessionSummaryJson(session),
      'other_user': otherId == null ? null : _b._summaryJson(otherId),
      'member_count': roomMembers.length,
      'members_preview': room['type'] == 'group'
          ? [
              for (final m
                  in roomMembers.where((m) => m['user_id'] != _me).take(3))
                _b._summaryJson(m['user_id'] as String),
            ]
          : const <_Row>[],
      'request_status': room['request_status'],
      'is_incoming_request': _isPendingRequest(room),
      'is_archived': _archived(room),
      'is_muted': _member(id, _me)?['is_muted'] == true,
      'is_pinned': _pinnedAt(room) != null,
      'is_archived_for_me': _member(id, _me)?['archived_at'] != null,
      'unread_count': _unread(room),
      'last_message': last == null ? null : _previewJson(last),
      'created_at': room['created_at'],
      if (withMembers)
        'other_last_seen_at': otherId == null
            ? null
            : _otherLastSeen(room, otherId),
      if (withMembers) 'pinned_message': _pinnedJson(room),
      if (withMembers) 'is_host': session?['host_id'] == _me,
      if (withMembers)
        'members': [
          for (final m in roomMembers)
            {
              'user': _b._summaryJson(m['user_id'] as String),
              'last_read_at': m['last_read_at'],
            },
        ],
    };
  }

  /// A direct room's `other_last_seen_at` (me.md § Last seen): their
  /// sample `last_seen_seconds_ago` before now, when their
  /// `last_seen_visibility` lets me see it, mine isn't `nobody`, there's no
  /// block and no pending or declined request. Null otherwise.
  String? _otherLastSeen(_Row room, String otherId) {
    final other = _b._person(otherId);
    final ago = (other?['last_seen_seconds_ago'] as num?)?.toInt();
    if (other == null || ago == null) return null;
    final theirs = other['last_seen_visibility'] as String? ?? 'everyone';
    final shared =
        theirs == 'everyone' || (theirs == 'friends' && _b._isFriend(otherId));
    final mine = _b._me['last_seen_visibility'] as String? ?? 'everyone';
    final request = room['request_status'];
    if (!shared ||
        mine == 'nobody' ||
        _b._social.isBlocked(otherId) ||
        (request != null && request != 'accepted')) {
      return null;
    }
    return jakartaIso(tikumNow().subtract(Duration(seconds: ago)));
  }

  // ------------------------------------------------------------ routes

  /// When I pinned [room], while it's in my Messages ([_inMessages]) and isn't
  /// archived by me (a pin of a room that left the list doesn't show), else
  /// null.
  String? _pinnedAt(_Row room) {
    final me = _member(room['id'] as String, _me);
    final at = me?['pinned_at'] as String?;
    if (at == null || me?['archived_at'] != null || !_inMessages(room)) {
      return null;
    }
    return at;
  }

  /// The rooms of my Messages, archived by me or not (chats.md § Pin and
  /// archive chats): not archived session chats, not requests to me, not
  /// declined requests (for both members), and a direct room only once it
  /// has a message.
  bool _inMessages(_Row r) {
    if (_archived(r) ||
        _isPendingRequest(r) ||
        r['request_status'] == 'declined') {
      return false;
    }
    // A direct room without messages is hidden from the member who didn't
    // start it; the sample lists rooms with messages.
    return _roomMessages(r['id'] as String).isNotEmpty;
  }

  /// Rooms in a GET /chats list, last message first.
  List<_Row> _sorted(List<_Row> list) {
    DateTime lastAt(_Row r) {
      final m = _roomMessages(r['id'] as String).lastOrNull;
      return m == null ? _t(r['created_at']) : _t(m['sent_at']);
    }

    final keyed = [for (final r in list) (r, lastAt(r))]
      ..sort((a, b) {
        final c = b.$2.compareTo(a.$2);
        return c != 0 ? c : rooms.indexOf(a.$1).compareTo(rooms.indexOf(b.$1));
      });
    return [for (final e in keyed) e.$1];
  }

  /// GET /chats?filter=active|archived|requests (chats.md § GET /chats).
  List<_Row> _list(String filter) {
    if (!const {'active', 'archived', 'requests'}.contains(filter)) {
      throw const TikumApiException(
        400,
        'filter must be active, archived or requests.',
        code: 'VALIDATION_FAILED',
      );
    }
    final mine = rooms.where((r) {
      final id = r['id'] as String;
      if (_member(id, _me) == null) return false;
      if (r['hidden_from_list'] == true) return false;
      switch (filter) {
        case 'requests':
          return _isPendingRequest(r) && !_b._social.isBlocked(_otherId(r)!);
        case 'archived':
          return _archived(r) ||
              (_inMessages(r) && _member(id, _me)!['archived_at'] != null);
        default:
          return _inMessages(r) && _member(id, _me)!['archived_at'] == null;
      }
    }).toList();
    final sorted = _sorted(mine);
    if (filter == 'active') {
      // My pinned rooms first, the latest pin first.
      final pinned = sorted.where((r) => _pinnedAt(r) != null).toList()
        ..sort((a, b) => _pinnedAt(b)!.compareTo(_pinnedAt(a)!));
      sorted
        ..removeWhere((r) => _pinnedAt(r) != null)
        ..insertAll(0, pinned);
    }
    return [for (final r in sorted) _roomJson(r)];
  }

  /// `unread_chat_count` of Me: active chats with unread messages.
  int unreadChatCount() =>
      _list('active')
          .where((r) => ((r['unread_count'] as num?)?.toInt() ?? 0) > 0)
          .length;

  /// `message_request_count` of Me: pending message requests to me, except
  /// from people I blocked.
  int messageRequestCount() => _list('requests').length;

  /// Session `chat_room_id`: the session chat when I host or joined, else
  /// null. A Figma variant ("s1-full") uses its base session's room; a room
  /// that doesn't exist yet is created with the host and the joined
  /// participants (the API creates it when the session is published).
  String? roomIdForSession(_Row row) {
    final variantOf = row['variant_of'];
    final baseId = variantOf is String && _b._findSession(variantOf) != null
        ? variantOf
        : row['id'] as String;
    final base = _b._sessionRow(baseId);
    if (base['status'] == 'draft') return null;
    final hostId = base['host_id'] as String;
    final joined = _b._joinedUserIds(baseId);
    if (hostId != _me && !joined.contains(_me)) return null;
    final existing = rooms.where((r) => r['session_id'] == baseId).firstOrNull;
    if (existing != null) {
      final roomId = existing['id'] as String;
      if (_member(roomId, _me) == null) members.add(_newMember(roomId, _me));
      return roomId;
    }
    final status = base['status'];
    final roomId = 'c-$baseId';
    rooms.add({
      'id': roomId,
      'type': 'session',
      'session_id': baseId,
      'name': null,
      'request_status': null,
      'is_archived': status == 'cancelled' || status == 'rescheduled',
      'created_at': base['created_at'] ?? _nowIso(),
    });
    for (final userId in {hostId, ...joined}) {
      members.add(_newMember(roomId, userId));
    }
    return roomId;
  }

  /// The line the API writes in [session]'s chat when its host cancels or
  /// moves it: `cancelled` or `rescheduled` (chats.md § System messages).
  void addEndedLine(_Row session, String event) => messages.add({
    'id': 'm-new-${_b._nextId++}',
    'chat_room_id': roomIdForSession(session),
    'sender_id': _me,
    'content': null,
    'event': event,
    'sent_at': _nowIso(),
    'unsent_at': null,
    'kind': 'system',
  });

  _Row _newMember(String roomId, String userId) => {
    'chat_room_id': roomId,
    'user_id': userId,
    'is_muted': false,
    'joined_at': _nowIso(),
    'last_read_at': null,
  };

  /// POST /chats {type: direct, user_id} or {type: group, name, member_ids}.
  _Row _create(_Row body) => switch (body['type']) {
    'direct' => _createDirect(body),
    'group' => _createGroup(body),
    _ => throw const TikumApiException(
      400,
      'type must be direct or group.',
      code: 'VALIDATION_FAILED',
    ),
  };

  _Row _createDirect(_Row body) {
    final userId = body['user_id'];
    if (userId is! String || userId.isEmpty || userId == _me) {
      throw const TikumApiException(
        400,
        'user_id must be someone else.',
        code: 'VALIDATION_FAILED',
      );
    }
    if (_b._person(userId) == null) {
      throw TikumApiException(
        404,
        'Not found: /users/$userId',
        code: 'NOT_FOUND',
      );
    }
    final existing = rooms
        .where(
          (r) =>
              r['type'] == 'direct' &&
              _member(r['id'] as String, _me) != null &&
              _member(r['id'] as String, userId) != null,
        )
        .firstOrNull;
    if (existing != null) return _roomJson(existing);
    final friend = _b._isFriend(userId);
    final permission =
        (_b._person(userId)?['message_permission'] as String?) ?? 'everyone';
    if (permission == 'nobody' || (permission == 'friends' && !friend)) {
      throw const TikumApiException(
        403,
        "You can't message this person",
        code: 'MESSAGE_NOT_ALLOWED',
      );
    }
    final roomId = 'c-new-${_b._nextId++}';
    final room = <String, Object?>{
      'id': roomId,
      'type': 'direct',
      'session_id': null,
      'name': null,
      'request_status': friend ? null : 'pending',
      'is_archived': false,
      'created_at': _nowIso(),
    };
    rooms.add(room);
    members
      ..add(_newMember(roomId, _me))
      ..add(_newMember(roomId, userId));
    return _roomJson(room);
  }

  _Row _createGroup(_Row body) {
    final rawName = body['name'];
    final name = rawName is String ? rawName.trim() : '';
    final rawIds = body['member_ids'];
    final ids = rawIds is List ? [for (final id in rawIds) '$id'] : <String>[];
    if (name.isEmpty ||
        name.length > 50 ||
        ids.isEmpty ||
        ids.length > 49 ||
        ids.toSet().length != ids.length ||
        ids.contains(_me)) {
      throw const TikumApiException(
        400,
        'A group needs a name and 1-49 friends.',
        code: 'VALIDATION_FAILED',
      );
    }
    if (ids.any((id) => !_b._isFriend(id))) {
      throw const TikumApiException(
        403,
        'You can only add your friends to a group.',
        code: 'NOT_FRIENDS',
      );
    }
    final now = _nowIso();
    final roomId = 'c-new-${_b._nextId++}';
    final room = <String, Object?>{
      'id': roomId,
      'type': 'group',
      'session_id': null,
      'name': name,
      'request_status': null,
      'is_archived': false,
      'created_at': now,
    };
    rooms.add(room);
    members.add({..._newMember(roomId, _me), 'last_read_at': now});
    for (final id in ids) {
      members.add(_newMember(roomId, id));
    }
    messages.add({
      'id': 'm-new-${_b._nextId++}',
      'chat_room_id': roomId,
      'sender_id': _me,
      'content': null,
      'event': 'group_created',
      'sent_at': now,
      'unsent_at': null,
      'kind': 'system',
    });
    return _roomJson(room);
  }

  /// POST /chats/{id}/members {user_ids}: friends join a group, one
  /// member_added line each.
  /// POST /chats/{id}/leave. Nobody here reads the `left_group` line it adds
  /// for the others.
  Object? _leave(String id) {
    final room = _room(id);
    if (room['type'] != 'group') {
      throw const TikumApiException(
        400,
        'Check your details and try again',
        code: 'VALIDATION_FAILED',
      );
    }
    members.remove(_myMember(room));
    return null; // 204
  }

  _Row _addMembers(String id, _Row body) {
    final room = _room(id);
    final rawIds = body['user_ids'];
    final ids = rawIds is List ? [for (final u in rawIds) '$u'] : <String>[];
    if (room['type'] != 'group' ||
        ids.isEmpty ||
        ids.length > 49 ||
        ids.toSet().length != ids.length ||
        ids.contains(_me)) {
      throw const TikumApiException(
        400,
        'Add 1-49 friends to a group chat.',
        code: 'VALIDATION_FAILED',
      );
    }
    if (ids.any((u) => !_b._isFriend(u))) {
      throw const TikumApiException(
        403,
        'You can only add your friends.',
        code: 'NOT_FRIENDS',
      );
    }
    for (final userId in ids) {
      if (_member(id, userId) != null) continue;
      members.add(_newMember(id, userId));
      messages.add({
        'id': 'm-new-${_b._nextId++}',
        'chat_room_id': id,
        'sender_id': _me,
        'subject_id': userId,
        'content': null,
        'event': 'member_added',
        'sent_at': _nowIso(),
        'unsent_at': null,
        'kind': 'system',
      });
    }
    return _roomJson(room, withMembers: true);
  }

  /// PATCH /chats/{id} {request_status: accepted|declined, is_muted, name}.
  _Row _patch(String id, _Row body) {
    final room = _room(id);
    if (body.containsKey('is_muted')) {
      final muted = body['is_muted'];
      if (muted is! bool) {
        throw const TikumApiException(
          400,
          'is_muted must be true or false.',
          code: 'VALIDATION_FAILED',
        );
      }
      _myMember(room)['is_muted'] = muted;
    }
    _pinOrArchive(room, body);
    if (body.containsKey('name')) {
      final name = body['name'];
      if (room['type'] != 'group' ||
          name is! String ||
          name.trim().isEmpty ||
          name.trim().length > 50) {
        throw const TikumApiException(
          400,
          'Only a group has a name (1-50 characters).',
          code: 'VALIDATION_FAILED',
        );
      }
      room['name'] = name.trim();
    }
    if (body.containsKey('request_status')) {
      final value = body['request_status'];
      if (!_requestFromOther(room) ||
          (value != 'accepted' && value != 'declined')) {
        throw const TikumApiException(
          400,
          'request_status is accepted or declined, by the recipient.',
          code: 'VALIDATION_FAILED',
        );
      }
      if (room['request_status'] != 'pending') {
        throw const TikumApiException(
          409,
          'This message request was already answered.',
          code: 'REQUEST_NOT_PENDING',
        );
      }
      room['request_status'] = value;
    }
    return _roomJson(room);
  }

  /// PATCH /chats/{id} `is_pinned` / `is_archived_for_me` (chats.md § Pin
  /// and archive chats): only for the rooms of my Messages, never both
  /// true, at most 3 pins; a pin unarchives and an archive unpins.
  void _pinOrArchive(_Row room, _Row body) {
    final pin = body['is_pinned'];
    final archive = body['is_archived_for_me'];
    if (pin == null && archive == null) return;
    if ((pin != null && pin is! bool) ||
        (archive != null && archive is! bool) ||
        (pin == true && archive == true) ||
        !_inMessages(room)) {
      throw const TikumApiException(
        400,
        "This chat can't be pinned or archived.",
        code: 'VALIDATION_FAILED',
      );
    }
    final me = _myMember(room);
    if (pin == true && me['pinned_at'] == null) {
      final pins = rooms.where(
        (r) => r['id'] != room['id'] && _member(r['id'] as String, _me) != null,
      );
      if (pins.where((r) => _pinnedAt(r) != null).length >= 3) {
        throw const TikumApiException(
          409,
          'You can pin up to 3 chats.',
          code: 'PIN_LIMIT',
        );
      }
    }
    if (pin == true) {
      me['pinned_at'] ??= _nowIso();
      me['archived_at'] = null;
    } else if (pin == false) {
      me['pinned_at'] = null;
    }
    if (archive == true) {
      me['archived_at'] ??= _nowIso();
      me['pinned_at'] = null;
    } else if (archive == false) {
      me['archived_at'] = null;
    }
  }

  /// GET /chats/{id}/messages?q= (chats.md § Search in a chat): my visible
  /// text messages containing q, newest first, paged with `before`.
  _Row _search(String id, Map<String, String> params) {
    _room(id);
    final q = params['q']!.trim().toLowerCase();
    final limit = int.tryParse(params['limit'] ?? '') ?? 20;
    if (q.length < 2 ||
        q.length > 100 ||
        params['after'] != null ||
        params['around'] != null ||
        limit < 1 ||
        limit > 50) {
      throw const TikumApiException(
        400,
        'q is 2-100 characters, without after or around.',
        code: 'VALIDATION_FAILED',
      );
    }
    var matches = _roomMessages(id)
        .where(
          (m) =>
              !_hiddenFromMe(m) &&
              m['kind'] != 'system' &&
              '${m['content'] ?? ''}'.toLowerCase().contains(q),
        )
        .toList()
        .reversed
        .toList();
    final before = params['before'];
    if (before != null) {
      final i = matches.indexWhere((m) => m['id'] == before);
      matches = i < 0 ? const [] : matches.sublist(i + 1);
    }
    final page = matches.take(limit).toList();
    return {
      'items': [for (final m in page) _messageJson(m)],
      'next_cursor': matches.length > limit ? page.last['id'] : null,
    };
  }

  /// GET /chats/{id}/media (chats.md § GET /chats/{id}/media): the photos
  /// and videos of my visible messages, newest message first, in sent order
  /// within one. The cursor is the index of the next item.
  _Row _media(String id, Map<String, String> params) {
    _room(id);
    final limit = int.tryParse(params['limit'] ?? '') ?? 30;
    if (limit < 1 || limit > 60) {
      throw const TikumApiException(
        400,
        'limit is 1-60.',
        code: 'VALIDATION_FAILED',
      );
    }
    final all = [
      for (final m in _roomMessages(id).reversed)
        if (!_hiddenFromMe(m))
          for (final a in _attachmentsOf(m['id'] as String))
            {
              'message_id': m['id'],
              'sent_at': m['sent_at'],
              'sender': _b._summaryJson(m['sender_id'] as String),
              'attachment': _attachmentJson(a),
            },
    ];
    final start = int.tryParse(params['cursor'] ?? '') ?? 0;
    final end = (start + limit).clamp(0, all.length);
    return {
      'items': start >= all.length ? const <_Row>[] : all.sublist(start, end),
      'next_cursor': end < all.length ? '$end' : null,
    };
  }

  /// GET /chats/{id}/messages (?before= | ?after= | ?around=): one page of
  /// `limit` messages (system and unsent included). Latest and `before`
  /// pages are newest first, `after` and `around` pages oldest first.
  _Row _messagesPage(String id, Map<String, String> params) {
    _room(id);
    final all = _roomMessages(
      id,
      includeUnsent: true,
    ).where((m) => !_hiddenFromMe(m)).toList();
    final before = params['before'];
    final after = params['after'];
    final around = params['around'];
    final limit = int.tryParse(params['limit'] ?? '') ?? 30;
    if ([before, after, around].nonNulls.length > 1 ||
        limit < 1 ||
        limit > 100) {
      throw const TikumApiException(
        400,
        'Use one of before, after and around; limit is 1-100.',
        code: 'VALIDATION_FAILED',
      );
    }
    if (around != null) {
      final i = all.indexWhere((m) => m['id'] == around);
      final half = limit ~/ 2;
      return {
        'items': [
          if (i >= 0)
            for (final m in all.sublist(
              (i - half).clamp(0, i),
              (i + half + 1).clamp(0, all.length),
            ))
              _messageJson(m),
        ],
        'next_cursor': null,
      };
    }
    List<_Row> page;
    if (after != null) {
      final i = all.indexWhere((m) => m['id'] == after);
      if (i < 0) {
        throw const TikumApiException(
          400,
          'Unknown after.',
          code: 'VALIDATION_FAILED',
        );
      }
      page = all.sublist(i + 1);
    } else if (before != null) {
      final i = all.indexWhere((m) => m['id'] == before);
      if (i < 0) {
        throw const TikumApiException(
          400,
          'Unknown before.',
          code: 'VALIDATION_FAILED',
        );
      }
      page = all.sublist(0, i).reversed.toList();
    } else {
      page = all.reversed.toList();
    }
    return {
      'items': [for (final m in page.take(limit)) _messageJson(m)],
      'next_cursor': page.length > limit ? page[limit - 1]['id'] : null,
    };
  }

  /// A send's `location` (chats.md § Share a location), or null without one;
  /// out of range or too long is 400.
  _Row? _location(Object? raw) {
    if (raw == null) return null;
    final lat = raw is Map ? raw['lat'] : null;
    final lng = raw is Map ? raw['lng'] : null;
    final name = raw is Map && raw['name'] is String
        ? (raw['name'] as String).trim()
        : null;
    final address = raw is Map && raw['address'] is String
        ? (raw['address'] as String).trim()
        : null;
    if (lat is! num ||
        lng is! num ||
        lat.abs() > 90 ||
        lng.abs() > 180 ||
        (name?.length ?? 0) > 100 ||
        (address?.length ?? 0) > 200) {
      throw const TikumApiException(
        400,
        'Invalid location.',
        code: 'VALIDATION_FAILED',
      );
    }
    return {
      'lat': lat.toDouble(),
      'lng': lng.toDouble(),
      'name': name == null || name.isEmpty ? null : name,
      'address': address == null || address.isEmpty ? null : address,
    };
  }

  /// POST /chats/{id}/messages {id, content?, attachments?, location?}.
  _Row _send(String id, _Row body) {
    final room = _room(id);
    final messageId = body['id'];
    if (messageId is! String || messageId.isEmpty) {
      throw const TikumApiException(
        400,
        'id (a UUID) is required.',
        code: 'VALIDATION_FAILED',
      );
    }
    final rawContent = body['content'];
    final content = rawContent is String ? rawContent.trim() : '';
    final rawAttachments = body['attachments'] ?? const <Object?>[];
    if (rawAttachments is! List) {
      throw const TikumApiException(
        400,
        'attachments must be a list.',
        code: 'VALIDATION_FAILED',
      );
    }
    if (rawAttachments.length > maxAttachmentsPerMessage) {
      throw const TikumApiException(
        400,
        tooManyAttachmentsMessage,
        code: 'VALIDATION_FAILED',
      );
    }
    final items = <_Row>[];
    for (final raw in rawAttachments) {
      final a = raw is Map ? raw : const {};
      final filePath = a['file_path'];
      final mediaType = a['media_type'];
      final duration = (a['duration_seconds'] as num?)?.toInt();
      if (filePath is! String ||
          filePath.isEmpty ||
          (mediaType != 'photo' && mediaType != 'video') ||
          (mediaType == 'video' &&
              duration != null &&
              duration > maxVideoSeconds)) {
        throw const TikumApiException(
          400,
          'Invalid attachment.',
          code: 'VALIDATION_FAILED',
        );
      }
      items.add({
        'file_path': filePath,
        'media_type': mediaType,
        'duration_seconds': mediaType == 'video' ? duration : null,
        'thumbnail_path': a['thumbnail_path'],
        'width': a['width'],
        'height': a['height'],
      });
    }
    final location = _location(body['location']);
    if (location != null && items.isNotEmpty) {
      throw const TikumApiException(
        400,
        "A location can't have attachments.",
        code: 'VALIDATION_FAILED',
      );
    }
    if (content.isEmpty && items.isEmpty && location == null) {
      throw const TikumApiException(
        400,
        'Write a message or add a photo or video.',
        code: 'VALIDATION_FAILED',
      );
    }
    // A retried id answers the stored message.
    final stored = messages.where((m) => m['id'] == messageId).firstOrNull;
    if (stored != null) {
      if (stored['chat_room_id'] != id || stored['sender_id'] != _me) {
        throw const TikumApiException(
          409,
          'That message id is taken.',
          code: 'MESSAGE_ID_CONFLICT',
        );
      }
      return _messageJson(stored);
    }
    if (_archived(room)) {
      throw const TikumApiException(
        409,
        "This chat is archived, so you can't send messages",
        code: 'CHAT_ARCHIVED',
      );
    }
    _checkNotBlocker(room);
    if (room['request_status'] == 'declined') {
      throw const TikumApiException(
        403,
        'This person declined your message request',
        code: 'MESSAGE_REQUEST_DECLINED',
      );
    }
    final replyToId = body['reply_to_id'];
    if (replyToId != null) {
      final quoted = messages
          .where(
            (x) =>
                x['id'] == replyToId &&
                x['chat_room_id'] == id &&
                x['kind'] != 'system' &&
                x['unsent_at'] == null,
          )
          .firstOrNull;
      if (quoted == null) {
        throw const TikumApiException(
          400,
          "You can't reply to that message.",
          code: 'VALIDATION_FAILED',
        );
      }
    }
    final forwarded = body['is_forwarded'];
    if (forwarded != null && forwarded is! bool) {
      throw const TikumApiException(
        400,
        'is_forwarded must be true or false.',
        code: 'VALIDATION_FAILED',
      );
    }
    final mentions = _mentionIds(room, body['mentions']);
    final now = _nowIso();
    final message = <String, Object?>{
      'id': messageId,
      'chat_room_id': id,
      'sender_id': _me,
      'content': content.isEmpty ? null : content,
      'reply_to_id': replyToId,
      'is_forwarded': forwarded == true,
      'mentions': mentions,
      'mention_ranges': body['mention_ranges'],
      'location': location,
      'sent_at': now,
      'unsent_at': null,
      'kind': 'text',
    };
    messages.add(message);
    for (final item in items) {
      attachments.add({
        'id': 'a-new-${_b._nextId++}',
        'message_id': messageId,
        ...item,
      });
    }
    _myMember(room)['last_read_at'] = now;
    if (_isPendingRequest(room)) room['request_status'] = 'accepted';
    return _messageJson(message);
  }

  /// DELETE /chats/{id}/messages/{message_id}: unsend (own text messages;
  /// final). 204, also when already unsent.
  Object? _unsend(String id, String messageId) {
    final room = _room(id);
    final m = messages
        .where(
          (x) =>
              x['id'] == messageId &&
              x['chat_room_id'] == id &&
              x['sender_id'] == _me &&
              x['kind'] != 'system',
        )
        .firstOrNull;
    if (m == null) {
      throw TikumApiException(
        404,
        "This isn't available anymore",
        code: 'NOT_FOUND',
      );
    }
    if (_archived(room)) {
      throw const TikumApiException(
        409,
        "This chat is archived, so you can't send messages",
        code: 'CHAT_ARCHIVED',
      );
    }
    if (m['unsent_at'] == null) {
      m['unsent_at'] = _nowIso();
      m['content'] = null;
      m['location'] = null;
      m['edited_at'] = null;
      m['is_forwarded'] = null;
      m['reply_to_id'] = null;
      m['mentions'] = null;
      m['mention_ranges'] = null;
      attachments.removeWhere((a) => a['message_id'] == messageId);
    }
    // Unsending the pinned message clears the pin (chats.md § Pinned
    // message).
    if (room['pinned_message_id'] == messageId) {
      room['pinned_message_id'] = null;
    }
    return null; // 204
  }

  /// POST …/messages `mentions` (chats.md § Mentions): up to 20 distinct
  /// members of a group or session chat other than me; none in a direct
  /// chat. 400 VALIDATION_FAILED otherwise.
  List<String> _mentionIds(_Row room, Object? raw) {
    if (raw == null) return const [];
    const invalid = TikumApiException(
      400,
      'mentions must be up to 20 other members of a group or session chat.',
      code: 'VALIDATION_FAILED',
    );
    if (raw is! List) throw invalid;
    final ids = [for (final u in raw) '$u'];
    if (ids.isEmpty) return const [];
    final roomId = room['id'] as String;
    if (room['type'] == 'direct' ||
        ids.length > 20 ||
        ids.toSet().length != ids.length ||
        ids.any((u) => u == _me || _member(roomId, u) == null)) {
      throw invalid;
    }
    return ids;
  }

  /// PATCH /chats/{id}/messages/{message_id} {content, mention_ranges}: my
  /// text message, within 15 minutes of sending it (chats.md § Edits). The
  /// same text changes nothing; otherwise `edited_at` is set.
  _Row _edit(String id, String messageId, _Row body) {
    final room = _room(id);
    final m = messages
        .where(
          (x) =>
              x['id'] == messageId &&
              x['chat_room_id'] == id &&
              x['sender_id'] == _me &&
              x['kind'] != 'system' &&
              x['unsent_at'] == null,
        )
        .firstOrNull;
    if (m == null) {
      throw TikumApiException(
        404,
        "This isn't available anymore",
        code: 'NOT_FOUND',
      );
    }
    _checkWritable(room);
    _checkNotBlocker(room);
    if (room['request_status'] == 'declined') {
      throw const TikumApiException(
        403,
        'This person declined your message request',
        code: 'MESSAGE_REQUEST_DECLINED',
      );
    }
    final closes = _t(m['sent_at']).add(const Duration(minutes: 15));
    if (!tikumNow().isBefore(closes)) {
      throw const TikumApiException(
        409,
        'You can only edit a message for 15 minutes',
        code: 'EDIT_WINDOW_CLOSED',
      );
    }
    final raw = body['content'];
    final content = raw is String ? raw.trim() : '';
    final hasMedia =
        _attachmentsOf(messageId).isNotEmpty || m['location'] != null;
    if (content.length > 4000 || (content.isEmpty && !hasMedia)) {
      throw const TikumApiException(
        400,
        'Write a message of up to 4000 characters.',
        code: 'VALIDATION_FAILED',
      );
    }
    final stored = (m['content'] as String?) ?? '';
    if (content != stored) {
      m['content'] = content.isEmpty ? null : content;
      m['mention_ranges'] = body['mention_ranges'];
      m['edited_at'] = _nowIso();
    }
    return _messageJson(m);
  }

  /// In a session chat only the host pins and unpins (403 NOT_HOST).
  void _checkPinner(_Row room) {
    if (room['type'] != 'session') return;
    if (_session(room)?['host_id'] != _me) {
      throw const TikumApiException(
        403,
        'Only the host can do this',
        code: 'NOT_HOST',
      );
    }
  }

  /// PUT /chats/{id}/pinned-message {message_id}: a text message of the
  /// room that isn't unsent, replacing the earlier pin. Group and session
  /// chats get a `message_pinned` line from me; pinning the pinned message
  /// changes nothing. 204.
  Object? _pinMessage(String id, Object? messageId) {
    final room = _room(id);
    _checkPinner(room);
    final m = messages
        .where(
          (x) =>
              x['id'] == messageId &&
              x['chat_room_id'] == id &&
              x['kind'] != 'system' &&
              x['unsent_at'] == null,
        )
        .firstOrNull;
    if (m == null) {
      throw TikumApiException(
        404,
        "This isn't available anymore",
        code: 'NOT_FOUND',
      );
    }
    _checkWritable(room);
    _checkNotBlocker(room);
    if (room['request_status'] == 'declined') {
      throw const TikumApiException(
        403,
        'This person declined your message request',
        code: 'MESSAGE_REQUEST_DECLINED',
      );
    }
    if (room['pinned_message_id'] == messageId) return null;
    room['pinned_message_id'] = messageId;
    if (room['type'] != 'direct') {
      messages.add({
        'id': 'm-new-${_b._nextId++}',
        'chat_room_id': id,
        'sender_id': _me,
        'content': null,
        'event': 'message_pinned',
        'sent_at': _nowIso(),
        'unsent_at': null,
        'kind': 'system',
      });
    }
    return null; // 204
  }

  /// DELETE /chats/{id}/pinned-message. 204, also without a pin.
  Object? _unpinMessage(String id) {
    final room = _room(id);
    _checkPinner(room);
    _checkWritable(room);
    room['pinned_message_id'] = null;
    return null; // 204
  }

  /// PUT /chats/{id}/messages/{message_id}/reaction {emoji}: one per
  /// member, replacing another emoji (chats.md § Reactions). 204.
  Object? _react(String id, String messageId, Object? emoji) {
    if (emoji is! String || !reactionEmojis.contains(emoji)) {
      throw const TikumApiException(
        400,
        'Pick one of the six reactions.',
        code: 'VALIDATION_FAILED',
      );
    }
    final room = _room(id);
    final m = _messageIn(id, messageId);
    if (m['unsent_at'] != null) {
      throw TikumApiException(
        404,
        "This isn't available anymore",
        code: 'NOT_FOUND',
      );
    }
    _checkWritable(room);
    _checkNotBlocker(room);
    if (room['request_status'] == 'declined') {
      throw const TikumApiException(
        403,
        'This person declined your message request',
        code: 'MESSAGE_REQUEST_DECLINED',
      );
    }
    final mine = reactions
        .where((r) => r['message_id'] == messageId && r['user_id'] == _me)
        .firstOrNull;
    if (mine == null) {
      reactions.add({'message_id': messageId, 'user_id': _me, 'emoji': emoji});
    } else if (mine['emoji'] != emoji) {
      // A new emoji counts as a new reaction (`reacted_at = now()`).
      reactions
        ..remove(mine)
        ..add({'message_id': messageId, 'user_id': _me, 'emoji': emoji});
    }
    return null;
  }

  /// DELETE /chats/{id}/messages/{message_id}/reaction. 204.
  Object? _unreact(String id, String messageId) {
    final room = _room(id);
    _messageIn(id, messageId, textOnly: false);
    _checkWritable(room);
    reactions.removeWhere(
      (r) => r['message_id'] == messageId && r['user_id'] == _me,
    );
    return null;
  }

  /// POST /chats/{id}/messages/{message_id}/hide: Delete for me. 204.
  Object? _hide(String id, String messageId) {
    _room(id);
    final m = _messageIn(id, messageId);
    if (!_hiddenFromMe(m)) hides.add({'message_id': messageId, 'user_id': _me});
    return null;
  }
}
