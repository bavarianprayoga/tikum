part of 'sample_backend.dart';

/// Most attachments one message may carry (thesis, after Tabel 3.30).
const int maxAttachmentsPerMessage = 10;

/// Error text when a message has more than [maxAttachmentsPerMessage]
/// attachments (also the Toast text of the attachment tray).
const String tooManyAttachmentsMessage = 'You can send up to 10 items at once';

/// Longest video that can be attached, in seconds.
const int maxVideoSeconds = 60;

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
/// - `chat_rooms.request_context`: the line under a message request
///   ("Requested Board Game Night"). The real API would derive it from the
///   sessions both people share.
/// - `chat_rooms.hidden_from_list`: a Figma state whose messages are dated
///   after the sample clock (archived Karaoke Night). It is left out of
///   GET /chats but opens through GET /chats/for-session/s5 and /chats/{id}.
///
/// GET /chats/{id} and GET /chats/for-session/{session_id} are sample
/// helpers: the real API can return the room inside GET /chats and
/// chat_room_id inside GET /sessions/{id}. PATCH /chats/{id}/messages/{id}
/// {unsent_at: null} is the sample-only Undo of an unsend.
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
        return params['requests'] == 'true' ? _requestList() : _list();
      case ('POST', ['chats']):
        return _create(body);
      case ('GET', ['chats', 'for-session', final sessionId]):
        return _roomJson(_forSession(sessionId));
      case ('GET', ['chats', final id]):
        return _roomJson(_room(id));
      case ('PATCH', ['chats', final id]):
        return _patch(id, body);
      case ('GET', ['chats', final id, 'messages']):
        final room = _room(id);
        return [for (final m in _roomMessages(id)) _messageJson(room, m)];
      case ('POST', ['chats', final id, 'messages']):
        return _send(id, body);
      case ('POST', ['chats', final id, 'read']):
        return _markRead(id);
      case ('DELETE', ['chats', final id, 'messages', final messageId]):
        return _unsend(id, messageId);
      case ('PATCH', ['chats', final id, 'messages', final messageId]):
        return _restore(id, messageId, body);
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

  /// A room I am a member of (404 unknown, 403 not a member).
  _Row _room(String id) {
    final room =
        _findRoom(id) ??
        (throw TikumApiException(404, 'Not found: /chats/$id'));
    if (_member(id, _me) == null) {
      throw const TikumApiException(403, "You're not in this chat.");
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

  String _title(_Row room) => switch (room['type']) {
    'session' => (_session(room)?['name'] as String?) ?? 'Session chat',
    'group' => (room['name'] as String?) ?? 'Group',
    _ => (_b._person(_otherId(room) ?? '')?['name'] as String?) ?? 'Unknown',
  };

  /// ChatHeader subtitle: "5 participants · Fri 14 Nov, 19:00",
  /// "Thu 20 Nov · archived", "6 members", "Friend",
  /// "Not friends · message request", "Not friends".
  String _subtitle(_Row room) {
    switch (room['type']) {
      case 'session':
        final s = _session(room);
        if (s == null) return '';
        final start = _t(s['start_time']);
        if (_archived(room)) return '${dayLabel(start)} · archived';
        final joined = _b._joinedUserIds(s['id'] as String).length;
        final noun = joined == 1 ? 'participant' : 'participants';
        return '$joined $noun · ${dayTimeLabel(start)}';
      case 'group':
        final count = _membersOf(room['id'] as String).length;
        return '$count ${count == 1 ? 'member' : 'members'}';
      default:
        final other = _otherId(room);
        if (other != null && _b._isFriend(other)) return 'Friend';
        if (room['request_status'] == 'pending') {
          return 'Not friends · message request';
        }
        return 'Not friends';
    }
  }

  /// Archived row line: "Read-only · rescheduled to Sun 16 Nov".
  String? _archivedNote(_Row room) {
    if (!_archived(room)) return null;
    final s = _session(room);
    if (s != null) {
      final to = _b._sessions
          .where(
            (x) => x['rescheduled_from_id'] == s['id'] && !_b._isVariant(x),
          )
          .firstOrNull;
      if (to != null) {
        return 'Read-only · rescheduled to ${dayLabel(_t(to['start_time']))}';
      }
      if (s['status'] == 'cancelled') return 'Read-only · cancelled';
    }
    return 'Read-only';
  }

  /// Text of a message for previews: the content, or "Photo", "Video",
  /// "3 photos", "2 videos", "3 items" for media without a caption.
  String _messageText(_Row m) {
    final content = (m['content'] as String?)?.trim() ?? '';
    if (content.isNotEmpty) return content;
    final media = _attachmentsOf(m['id'] as String);
    if (media.isEmpty) return '';
    final photos = media.where((a) => a['media_type'] == 'photo').length;
    final videos = media.length - photos;
    if (media.length == 1) return photos == 1 ? 'Photo' : 'Video';
    if (videos == 0) return '$photos photos';
    if (photos == 0) return '$videos videos';
    return '${media.length} items';
  }

  /// "Nadia: See you at 7!", "You: Nice. See you at the arena at 4!", or the
  /// plain text for the other person in a direct chat and for system
  /// messages.
  String _preview(_Row room, _Row? m) {
    if (m == null) return '';
    final text = _messageText(m);
    if (m['kind'] == 'system') return text;
    final sender = m['sender_id'] as String;
    if (sender == _me) return 'You: $text';
    if (room['type'] == 'direct') return text;
    return '${_b._firstName(sender)}: $text';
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

  _Row _attachmentJson(_Row a) => {
    'id': a['id'],
    'message_id': a['message_id'],
    'file_path': a['file_path'],
    'media_type': a['media_type'],
    'duration_seconds': a['duration_seconds'],
  };

  /// A message with the embedded sender and attachments, plus `is_mine`
  /// and `status` (my messages: `read` once another member's last_read_at
  /// reaches sent_at, else `sent`; null for others' and system messages).
  _Row _messageJson(_Row room, _Row m) {
    final id = m['id'] as String;
    final senderId = m['sender_id'] as String;
    final isMine = senderId == _me;
    final kind = (m['kind'] as String?) ?? 'text';
    String? status;
    if (isMine && kind != 'system') {
      final sent = _t(m['sent_at']);
      final read = _membersOf(room['id'] as String).any(
        (x) =>
            x['user_id'] != _me &&
            x['last_read_at'] != null &&
            !_t(x['last_read_at']).isBefore(sent),
      );
      status = read ? 'read' : 'sent';
    }
    return {
      'id': id,
      'chat_room_id': m['chat_room_id'],
      'sender': _b._profileJson(senderId),
      'content': m['content'],
      'sent_at': m['sent_at'],
      'unsent_at': m['unsent_at'],
      'attachments': _attachmentsOf(id).map(_attachmentJson).toList(),
      'kind': kind,
      'status': status,
      'is_mine': isMine,
    };
  }

  /// "Attended 12 of 13", or "New to Tikum" without sessions.
  String _attendedText(String userId) {
    final p = _b._person(userId);
    final joined = _b._int(p?['joined_count']);
    if (joined == 0) return 'New to Tikum';
    return 'Attended ${_b._int(p?['attended_count'])} of $joined';
  }

  _Row _roomJson(_Row room) {
    final id = room['id'] as String;
    final visible = _roomMessages(id);
    final last = visible.lastOrNull;
    final otherId = room['type'] == 'direct' ? _otherId(room) : null;
    final session = _session(room);
    final isRequest = _isPendingRequest(room);
    final first = isRequest
        ? _roomMessages(id, includeUnsent: true).first
        : null;
    return {
      'id': id,
      'type': room['type'],
      'session_id': room['session_id'],
      'name': room['name'],
      'request_status': room['request_status'],
      'is_archived': _archived(room),
      'created_at': room['created_at'],
      'title': _title(room),
      'subtitle': _subtitle(room),
      'archived_note': _archivedNote(room),
      'other_user': otherId == null ? null : _b._profileJson(otherId),
      'members': [
        for (final m in _membersOf(id)) _b._profileJson(m['user_id'] as String),
      ],
      'session': session == null ? null : _b._sessionJson(session),
      'last_message': last == null ? null : _messageJson(room, last),
      'preview': _preview(room, last),
      'last_message_at': last?['sent_at'],
      'unread_count': _unread(room),
      'is_muted': _member(id, _me)?['is_muted'] == true,
      'is_request': isRequest,
      'request': first == null
          ? null
          : {
              'sender': _b._profileJson(first['sender_id'] as String),
              'attended_text': _attendedText(first['sender_id'] as String),
              'context': room['request_context'],
              'message': first['content'],
            },
    };
  }

  List<_Row> _sortedJson(List<_Row> list) {
    DateTime? lastAt(_Row r) {
      final m = _roomMessages(r['id'] as String).lastOrNull;
      return m == null ? null : _t(m['sent_at']);
    }

    final keyed = [for (final r in list) (r, lastAt(r) ?? _t(r['created_at']))];
    keyed.sort((a, b) {
      final c = b.$2.compareTo(a.$2);
      return c != 0 ? c : rooms.indexOf(a.$1).compareTo(rooms.indexOf(b.$1));
    });
    return [for (final e in keyed) _roomJson(e.$1)];
  }

  // ------------------------------------------------------------ routes

  /// GET /chats: my chats with at least one message, last message first.
  /// Archived chats are included (is_archived true); message requests to
  /// me are not, unless accepted.
  List<_Row> _list() => _sortedJson(
    rooms.where((r) {
      final id = r['id'] as String;
      if (_member(id, _me) == null) return false;
      if (r['hidden_from_list'] == true) return false;
      if (_requestFromOther(r) && r['request_status'] != 'accepted') {
        return false;
      }
      return _roomMessages(id).isNotEmpty;
    }).toList(),
  );

  /// GET /chats?requests=true: pending message requests to me.
  List<_Row> _requestList() => _sortedJson(
    rooms
        .where(
          (r) =>
              _member(r['id'] as String, _me) != null && _isPendingRequest(r),
        )
        .toList(),
  );

  /// GET /chats/for-session/{session_id}: the session's chat room. A Figma
  /// variant ("s1-full") uses the room of its session; a room that does not
  /// exist yet is created with the host and the joined participants.
  _Row _forSession(String sessionId) {
    final row = _b._sessionRow(sessionId);
    final variantOf = row['variant_of'];
    final baseId = variantOf is String && _b._findSession(variantOf) != null
        ? variantOf
        : sessionId;
    final base = _b._sessionRow(baseId);
    final hostId = base['host_id'] as String;
    final joined = _b._joinedUserIds(baseId);
    final inSession = hostId == _me || joined.contains(_me);

    final existing = rooms.where((r) => r['session_id'] == baseId).firstOrNull;
    if (existing != null) {
      final roomId = existing['id'] as String;
      if (_member(roomId, _me) == null) {
        if (!inSession) {
          throw const TikumApiException(
            403,
            'Join the session to see its chat.',
          );
        }
        members.add(_newMember(roomId, _me));
      }
      return existing;
    }
    if (!inSession) {
      throw const TikumApiException(403, 'Join the session to see its chat.');
    }
    final status = base['status'];
    final room = <String, Object?>{
      'id': 'c-$baseId',
      'type': 'session',
      'session_id': baseId,
      'name': null,
      'request_status': null,
      'is_archived': status == 'cancelled' || status == 'rescheduled',
      'created_at': base['created_at'] ?? _nowIso(),
    };
    rooms.add(room);
    for (final userId in {hostId, ...joined}) {
      members.add(_newMember(room['id'] as String, userId));
    }
    return room;
  }

  _Row _newMember(String roomId, String userId) => {
    'chat_room_id': roomId,
    'user_id': userId,
    'is_muted': false,
    'joined_at': _nowIso(),
    'last_read_at': null,
  };

  /// POST /chats {type: direct, user_id} (returns the existing direct chat
  /// if there is one; a non-friend gets a message request) or
  /// {type: group, name, member_ids} (friends only).
  _Row _create(_Row body) => switch (body['type']) {
    'direct' => _createDirect(body),
    'group' => _createGroup(body),
    _ => throw const TikumApiException(422, 'type must be direct or group.'),
  };

  _Row _createDirect(_Row body) {
    final userId = body['user_id'];
    if (userId is! String || userId.isEmpty) {
      throw const TikumApiException(422, 'user_id is required.');
    }
    if (userId == _me || _b._person(userId) == null) {
      throw TikumApiException(404, 'Not found: /users/$userId');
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
    if (!friend) {
      final permission =
          (_b._person(userId)?['message_permission'] as String?) ?? 'everyone';
      if (permission == 'nobody') {
        throw const TikumApiException(
          403,
          "This person doesn't accept messages.",
        );
      }
      if (permission == 'friends') {
        throw const TikumApiException(
          403,
          'This person only accepts messages from friends.',
        );
      }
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
    if (name.isEmpty) {
      throw const TikumApiException(422, 'Give the group a name.');
    }
    final rawIds = body['member_ids'];
    final ids = <String>{
      if (rawIds is List)
        for (final id in rawIds)
          if (id is String && id != _me) id,
    };
    if (ids.isEmpty) {
      throw const TikumApiException(422, 'Pick at least one friend.');
    }
    for (final id in ids) {
      if (_b._person(id) == null) {
        throw TikumApiException(404, 'Not found: /users/$id');
      }
      if (!_b._isFriend(id)) {
        throw const TikumApiException(
          403,
          'You can only add your friends to a group.',
        );
      }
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
      'content': '${_b._firstName(_me)} created the group',
      'sent_at': now,
      'unsent_at': null,
      'kind': 'system',
    });
    return _roomJson(room);
  }

  /// PATCH /chats/{id} {request_status: accepted|declined|pending} (pending
  /// = Undo of a delete) and/or {is_muted: bool}.
  _Row _patch(String id, _Row body) {
    final room = _room(id);
    if (body.containsKey('is_muted')) {
      final muted = body['is_muted'];
      if (muted is! bool) {
        throw const TikumApiException(422, 'is_muted must be true or false.');
      }
      _myMember(room)['is_muted'] = muted;
    }
    if (body.containsKey('request_status')) {
      if (!_requestFromOther(room)) {
        throw const TikumApiException(
          409,
          'This chat is not a message request to you.',
        );
      }
      final current = room['request_status'];
      switch (body['request_status']) {
        case 'accepted':
        case 'declined':
          if (current != 'pending') {
            throw const TikumApiException(
              409,
              'This message request was already answered.',
            );
          }
          room['request_status'] = body['request_status'];
        case 'pending':
          if (current != 'declined') {
            throw const TikumApiException(
              409,
              'Only a deleted message request can be restored.',
            );
          }
          room['request_status'] = 'pending';
        default:
          throw const TikumApiException(
            400,
            'request_status must be accepted, declined or pending.',
          );
      }
    }
    return _roomJson(room);
  }

  /// POST /chats/{id}/messages {content, attachments: [{file_path,
  /// media_type, duration_seconds?}]}. 409 for an archived chat or a
  /// declined request; 422 for more than ten attachments, an empty message
  /// or a video over a minute. Replying to a message request accepts it.
  _Row _send(String id, _Row body) {
    final room = _room(id);
    if (_archived(room)) {
      throw const TikumApiException(
        409,
        'This chat is archived and read-only.',
      );
    }
    if (room['request_status'] == 'declined') {
      throw const TikumApiException(409, 'This message request was deleted.');
    }
    final rawContent = body['content'];
    final content = rawContent is String ? rawContent.trim() : '';
    final rawAttachments = body['attachments'] ?? const <Object?>[];
    if (rawAttachments is! List) {
      throw const TikumApiException(422, 'attachments must be a list.');
    }
    if (rawAttachments.length > maxAttachmentsPerMessage) {
      throw const TikumApiException(422, tooManyAttachmentsMessage);
    }
    final items = <_Row>[];
    for (final raw in rawAttachments) {
      if (raw is! Map) {
        throw const TikumApiException(422, 'Invalid attachment.');
      }
      final filePath = raw['file_path'];
      final mediaType = raw['media_type'];
      if (filePath is! String || filePath.isEmpty) {
        throw const TikumApiException(422, 'Each attachment needs a file.');
      }
      if (mediaType != 'photo' && mediaType != 'video') {
        throw const TikumApiException(
          422,
          'media_type must be photo or video.',
        );
      }
      final duration = (raw['duration_seconds'] as num?)?.toInt();
      if (mediaType == 'video' &&
          duration != null &&
          duration > maxVideoSeconds) {
        throw const TikumApiException(422, 'Videos can be up to 1 minute.');
      }
      items.add({
        'file_path': filePath,
        'media_type': mediaType,
        'duration_seconds': mediaType == 'video' ? duration : null,
      });
    }
    if (content.isEmpty && items.isEmpty) {
      throw const TikumApiException(
        422,
        'Write a message or add a photo or video.',
      );
    }

    final now = _nowIso();
    final messageId = 'm-new-${_b._nextId++}';
    final message = <String, Object?>{
      'id': messageId,
      'chat_room_id': id,
      'sender_id': _me,
      'content': content.isEmpty ? null : content,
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
    return _messageJson(room, message);
  }

  /// POST /chats/{id}/read: my last_read_at becomes now.
  _Row _markRead(String id) {
    final room = _room(id);
    _myMember(room)['last_read_at'] = _nowIso();
    return _roomJson(room);
  }

  _Row _ownMessage(_Row room, String messageId) {
    final m =
        messages
            .where(
              (x) => x['id'] == messageId && x['chat_room_id'] == room['id'],
            )
            .firstOrNull ??
        (throw TikumApiException(
          404,
          'Not found: /chats/${room['id']}/messages/$messageId',
        ));
    if (m['sender_id'] != _me || m['kind'] == 'system') {
      throw const TikumApiException(
        403,
        'You can only unsend your own messages.',
      );
    }
    return m;
  }

  /// DELETE /chats/{id}/messages/{message_id}: sets unsent_at (own
  /// messages only). The message leaves GET /chats/{id}/messages.
  _Row _unsend(String id, String messageId) {
    final room = _room(id);
    final m = _ownMessage(room, messageId);
    if (m['unsent_at'] != null) {
      throw const TikumApiException(409, 'This message was already unsent.');
    }
    m['unsent_at'] = _nowIso();
    return _messageJson(room, m);
  }

  /// PATCH /chats/{id}/messages/{message_id} {unsent_at: null}: sample-only
  /// Undo of an unsend.
  _Row _restore(String id, String messageId, _Row body) {
    final room = _room(id);
    final m = _ownMessage(room, messageId);
    if (!body.containsKey('unsent_at') || body['unsent_at'] != null) {
      throw const TikumApiException(400, 'Only {unsent_at: null} is allowed.');
    }
    if (m['unsent_at'] == null) {
      throw const TikumApiException(409, 'This message was not unsent.');
    }
    m['unsent_at'] = null;
    return _messageJson(room, m);
  }
}
