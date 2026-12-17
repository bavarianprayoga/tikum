import '../format.dart' show dayLabel, dayTimeLabel;
import 'chat_message.dart' show ChatLocation, MessageQuote, mediaSummary;
import 'json.dart';
import 'profile_summary.dart';
import 'session_summary.dart';

/// `last_message` of a ChatRoom (objects.md § ChatRoom, MessagePreview).
class MessagePreview {
  const MessagePreview({
    required this.id,
    required this.senderId,
    required this.sentAt,
    this.senderName,
    this.event,
    this.subjectName,
    this.content,
    this.mediaTypes = const [],
    this.unsentAt,
    this.location,
  });

  factory MessagePreview.fromJson(Json json) => MessagePreview(
    id: json['id'] as String,
    senderId: json['sender_id'] as String,
    senderName: json['sender_name'] as String?,
    event: json['event'] as String?,
    subjectName: json['subject_name'] as String?,
    content: json['content'] as String?,
    mediaTypes: [
      for (final t in json['media_types'] as List<Object?>? ?? const [])
        t as String,
    ],
    sentAt: parseTime(json['sent_at']),
    unsentAt: parseTimeOrNull(json['unsent_at']),
    location: ChatLocation.fromJsonOrNull(json['location']),
  );

  final String id;
  final String senderId;

  /// The sender's and a `member_added` subject's full names; null when the
  /// profile is gone.
  final String? senderName, subjectName;

  /// The system message's event; null for text messages.
  final String? event;

  /// Null when unsent, for attachment-only and system messages.
  final String? content;

  /// The attachments' media types: "Photo", "Video", "3 items".
  final List<String> mediaTypes;
  final DateTime sentAt;
  final DateTime? unsentAt;

  /// A shared location: "📍 GOR Bintaro" without a caption.
  final ChatLocation? location;

  /// "See you at 7!", "Photo", "3 photos", "📍 GOR Bintaro", "Bima joined the session",
  /// "Session rescheduled". "Someone" stands in for a missing name.
  String get text {
    if (unsentAt != null) return 'Message unsent';
    final who = _firstName(senderName) ?? 'Someone';
    switch (event) {
      case 'group_created':
        return '$who created the group';
      case 'member_added':
        final added = _firstName(subjectName);
        return added == null
            ? '$who added someone'
            : '$who added $added to the group';
      case 'joined_session':
        return '$who joined the session';
      case 'left_session':
        return '$who left the session';
      case 'rescheduled':
        return 'Session rescheduled';
      case 'cancelled':
        return 'Session cancelled';
      case 'message_pinned':
        return '$who pinned a message';
    }
    final c = content?.trim() ?? '';
    return c.isNotEmpty ? c : location?.label ?? mediaSummary(mediaTypes);
  }

  /// [text] of a system message I sent: "You joined the session".
  String? get myEventText => switch (event) {
    'group_created' => 'You created the group',
    'member_added' => 'You added ${_firstName(subjectName) ?? 'someone'}',
    'joined_session' => 'You joined the session',
    'left_session' => 'You left the session',
    'rescheduled' => 'You rescheduled the session',
    'cancelled' => 'You cancelled the session',
    'message_pinned' => 'You pinned a message',
    _ => null,
  };

  static String? _firstName(String? name) {
    final first = name?.trim().split(RegExp(r'\s+')).first ?? '';
    return first.isEmpty ? null : first;
  }

  Json toJson() => {
    'id': id,
    'sender_id': senderId,
    'sender_name': senderName,
    'event': event,
    'subject_name': subjectName,
    'content': content,
    'media_types': mediaTypes,
    'sent_at': timeToJson(sentAt),
    'unsent_at': timeToJson(unsentAt),
    'location': location?.toJson(),
  };
}

/// A member of a room in GET /chats/{id}: `{user, joined_at, last_read_at}`.
class ChatMember {
  const ChatMember({required this.user, this.joinedAt, this.lastReadAt});

  factory ChatMember.fromJson(Json json) => ChatMember(
    user: ProfileSummary.fromJson(asJson(json['user'])),
    joinedAt: parseTimeOrNull(json['joined_at']),
    lastReadAt: parseTimeOrNull(json['last_read_at']),
  );

  final ProfileSummary user;
  final DateTime? joinedAt;

  /// Drives read receipts; null for the recipient of a pending request.
  final DateTime? lastReadAt;
}

/// The RequestCard data of a message request to me.
class ChatRequest {
  const ChatRequest({
    required this.sender,
    required this.attendedText,
    required this.message,
    this.context,
  });

  final ProfileSummary sender;

  /// "Attended 12 of 13" (empty: the API's ChatRoom carries no record).
  final String attendedText;

  /// The latest message.
  final String message;
  final String? context;
}

/// ChatRoom (objects.md § ChatRoom): the room and the caller's
/// `chat_members` row, with what the Inbox row and the chat header show
/// computed in the app.
class ChatRoom {
  const ChatRoom({
    required this.id,
    required this.type,
    required this.createdAt,
    this.name,
    this.session,
    this.otherUser,
    this.memberCount = 0,
    this.membersPreview = const [],
    this.memberRows = const [],
    this.requestStatus,
    this.isIncomingRequest = false,
    this.isArchived = false,
    this.isMuted = false,
    this.isPinned = false,
    this.isArchivedForMe = false,
    this.unreadCount = 0,
    this.lastMessage,
    this.otherLastSeenAt,
    this.pinnedMessage,
    this.isHost = false,
    this.meId,
  });

  /// [meId], the signed-in user, writes "You:" in [preview].
  factory ChatRoom.fromJson(Json json, {String? meId}) => ChatRoom(
    id: json['id'] as String,
    type: json['type'] as String,
    name: json['name'] as String?,
    session: json['session'] == null
        ? null
        : SessionSummary.fromJson(asJson(json['session'])),
    otherUser: json['other_user'] == null
        ? null
        : ProfileSummary.fromJson(asJson(json['other_user'])),
    memberCount: intOrNull(json['member_count']) ?? 0,
    membersPreview: asJsonList(json['members_preview'])
        .map(ProfileSummary.fromJson)
        .toList(),
    memberRows: asJsonList(json['members']).map(ChatMember.fromJson).toList(),
    requestStatus: json['request_status'] as String?,
    isIncomingRequest: json['is_incoming_request'] as bool? ?? false,
    isArchived: json['is_archived'] as bool? ?? false,
    isMuted: json['is_muted'] as bool? ?? false,
    isPinned: json['is_pinned'] as bool? ?? false,
    isArchivedForMe: json['is_archived_for_me'] as bool? ?? false,
    unreadCount: intOrNull(json['unread_count']) ?? 0,
    lastMessage: json['last_message'] == null
        ? null
        : MessagePreview.fromJson(asJson(json['last_message'])),
    createdAt: parseTime(json['created_at']),
    otherLastSeenAt: parseTimeOrNull(json['other_last_seen_at']),
    pinnedMessage: json['pinned_message'] == null
        ? null
        : MessageQuote.fromJson(asJson(json['pinned_message'])),
    isHost: json['is_host'] as bool? ?? false,
    meId: meId,
  );

  final String id;

  /// `session`, `direct` or `group`.
  final String type;

  /// Group name; null for other types (see [title]).
  final String? name;

  /// The session of a session chat.
  final SessionSummary? session;

  /// The other person of a direct chat.
  final ProfileSummary? otherUser;
  final int memberCount;

  /// Groups: up to 3 members other than me.
  final List<ProfileSummary> membersPreview;

  /// Everyone, from GET /chats/{id}; empty in lists.
  final List<ChatMember> memberRows;

  /// `pending`, `accepted`, `declined`, or null when not a message request.
  final String? requestStatus;

  /// A pending message request to me (listed under Requests).
  final bool isIncomingRequest;

  /// A cancelled or rescheduled session's chat: read-only.
  final bool isArchived;
  final bool isMuted;

  /// I pinned it on top of my Messages (chats.md § Pin and archive chats).
  final bool isPinned;

  /// I archived it for myself: it sits in Archived but stays writable. Not
  /// to be confused with [isArchived].
  final bool isArchivedForMe;

  /// Text messages from others after my `last_read_at`.
  final int unreadCount;
  final MessagePreview? lastMessage;
  final DateTime createdAt;

  /// The other member's last moment in the app, for a direct chat's header
  /// ("online", "last seen …"); null when hidden, in lists, and in group
  /// and session chats (me.md § Last seen).
  final DateTime? otherLastSeenAt;

  /// The room's one pinned message (chats.md § Pinned message), from GET
  /// /chats/{id} only; null in lists, without a pin, and when it's hidden
  /// from me.
  final MessageQuote? pinnedMessage;

  /// I host the session of this session chat, so I may pin and unpin
  /// (chats.md § Pinned message). From GET /chats/{id} only; false in
  /// lists and in direct and group chats.
  final bool isHost;
  final String? meId;

  /// This room with my own settings for it changed, shown while they save.
  ChatRoom withMine({bool? isMuted, bool? isPinned, bool? isArchivedForMe}) =>
      ChatRoom(
        id: id,
        type: type,
        name: name,
        session: session,
        otherUser: otherUser,
        memberCount: memberCount,
        membersPreview: membersPreview,
        memberRows: memberRows,
        requestStatus: requestStatus,
        isIncomingRequest: isIncomingRequest,
        isArchived: isArchived,
        isMuted: isMuted ?? this.isMuted,
        isPinned: isPinned ?? this.isPinned,
        isArchivedForMe: isArchivedForMe ?? this.isArchivedForMe,
        unreadCount: unreadCount,
        lastMessage: lastMessage,
        createdAt: createdAt,
        otherLastSeenAt: otherLastSeenAt,
        pinnedMessage: pinnedMessage,
        isHost: isHost,
        meId: meId,
      );

  bool get isSession => type == 'session';
  bool get isDirect => type == 'direct';
  bool get isGroup => type == 'group';

  /// Archived session chats are read-only; a chat I archived isn't.
  bool get isReadOnly => isArchived;

  /// In the Inbox's Archived section.
  bool get inArchivedSection => isArchived || isArchivedForMe;
  bool get hasUnread => unreadCount > 0;
  bool get isPendingRequest => requestStatus == 'pending';
  bool get isRequest => isIncomingRequest;

  String? get sessionId => session?.id;
  DateTime? get lastMessageAt => lastMessage?.sentAt;

  /// Everyone in the chat, me included (GET /chats/{id}).
  List<ProfileSummary> get members => [for (final m in memberRows) m.user];

  /// Members other than me, for group avatars.
  List<ProfileSummary> othersThan(String myId) => [
    for (final p in members.isEmpty ? membersPreview : members)
      if (p.id != myId) p,
  ];

  /// Session name, group name or the other person's name.
  String get title => session?.name ?? name ?? otherUser?.name ?? 'Chat';

  /// ChatHeader subtitle: "5 participants · Fri 14 Nov, 19:00",
  /// "Thu 20 Nov · archived", "6 members", "Friend",
  /// "Not friends · message request".
  String get subtitle {
    final s = session;
    switch (type) {
      case 'session':
        if (s == null) return '';
        if (isArchived) return '${dayLabel(s.startTime)} · archived';
        final noun = memberCount == 1 ? 'participant' : 'participants';
        return '$memberCount $noun · ${dayTimeLabel(s.startTime)}';
      case 'group':
        return '$memberCount ${memberCount == 1 ? 'member' : 'members'}';
      default:
        if (otherUser?.isFriend ?? false) return 'Friend';
        if (isPendingRequest) return 'Not friends · message request';
        return 'Not friends';
    }
  }

  /// Archived Inbox row line: "Read-only · cancelled". A reschedule and a
  /// replacement read alike: the room doesn't say which one it was
  /// (app-structure.md § Rescheduled or replaced).
  String? get archivedNote {
    if (!isArchived) return null;
    return switch (session?.status) {
      'rescheduled' => 'Read-only · moved to a new session',
      'cancelled' => 'Read-only · cancelled',
      _ => 'Read-only',
    };
  }

  /// "You: See you at 7!", "See you at 7!", "Photo", "You joined the
  /// session", "Bima joined the session".
  String get preview {
    final m = lastMessage;
    if (m == null) return '';
    final mine = meId != null && m.senderId == meId && m.unsentAt == null;
    if (!mine) return m.text;
    if (m.event == null) return 'You: ${m.text}';
    return m.myEventText ?? m.text;
  }

  /// The RequestCard of a message request to me.
  ChatRequest? get request {
    final other = otherUser;
    if (!isIncomingRequest || other == null) return null;
    return ChatRequest(
      sender: other,
      attendedText: '',
      message: lastMessage?.text ?? '',
    );
  }

  /// Members' read positions: has someone else read up to [sentAt]?
  bool readByOthers(DateTime sentAt, String myId) =>
      readersOf(sentAt, myId).isNotEmpty;

  /// The other members whose `last_read_at` reaches [sentAt], in member
  /// order (Message info's "Read by").
  List<ProfileSummary> readersOf(DateTime sentAt, String myId) => [
    for (final m in memberRows)
      if (m.user.id != myId &&
          m.lastReadAt != null &&
          !m.lastReadAt!.isBefore(sentAt))
        m.user,
  ];
}
