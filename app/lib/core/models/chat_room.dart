import 'chat_message.dart';
import 'json.dart';
import 'profile_summary.dart';
import 'session.dart';

/// The RequestCard data of a message request to me (GET /chats?requests=true).
class ChatRequest {
  const ChatRequest({
    required this.sender,
    required this.attendedText,
    required this.message,
    this.context,
  });

  factory ChatRequest.fromJson(Json json) => ChatRequest(
    sender: ProfileSummary.fromJson(asJson(json['sender'])),
    attendedText: json['attended_text'] as String? ?? '',
    message: json['message'] as String? ?? '',
    context: json['context'] as String?,
  );

  final ProfileSummary sender;

  /// "Attended 12 of 13".
  final String attendedText;

  /// The full first message.
  final String message;

  /// "Requested Board Game Night", "Hosts Padel for Beginners".
  final String? context;

  Json toJson() => {
    'sender': sender.toJson(),
    'attended_text': attendedText,
    'message': message,
    'context': context,
  };
}

/// Row of `chat_rooms` plus what the Inbox row and the chat header need
/// (computed by the API from `chat_members`, `messages` and the session).
class ChatRoom {
  const ChatRoom({
    required this.id,
    required this.type,
    required this.createdAt,
    required this.title,
    this.sessionId,
    this.name,
    this.requestStatus,
    this.isArchived = false,
    this.subtitle = '',
    this.archivedNote,
    this.otherUser,
    this.members = const [],
    this.session,
    this.lastMessage,
    this.preview = '',
    this.lastMessageAt,
    this.unreadCount = 0,
    this.isMuted = false,
    this.isRequest = false,
    this.request,
  });

  factory ChatRoom.fromJson(Json json) => ChatRoom(
    id: json['id'] as String,
    type: json['type'] as String,
    sessionId: json['session_id'] as String?,
    name: json['name'] as String?,
    requestStatus: json['request_status'] as String?,
    isArchived: json['is_archived'] as bool? ?? false,
    createdAt: parseTime(json['created_at']),
    title: json['title'] as String? ?? '',
    subtitle: json['subtitle'] as String? ?? '',
    archivedNote: json['archived_note'] as String?,
    otherUser: json['other_user'] == null
        ? null
        : ProfileSummary.fromJson(asJson(json['other_user'])),
    members: asJsonList(json['members']).map(ProfileSummary.fromJson).toList(),
    session: json['session'] == null
        ? null
        : Session.fromJson(asJson(json['session'])),
    lastMessage: json['last_message'] == null
        ? null
        : ChatMessage.fromJson(asJson(json['last_message'])),
    preview: json['preview'] as String? ?? '',
    lastMessageAt: parseTimeOrNull(json['last_message_at']),
    unreadCount: intOrNull(json['unread_count']) ?? 0,
    isMuted: json['is_muted'] as bool? ?? false,
    isRequest: json['is_request'] as bool? ?? false,
    request: json['request'] == null
        ? null
        : ChatRequest.fromJson(asJson(json['request'])),
  );

  // Columns of `chat_rooms`.
  final String id;

  /// `session`, `direct` or `group`.
  final String type;
  final String? sessionId;

  /// Group name; null for other types (see [title]).
  final String? name;

  /// `pending`, `accepted`, `declined`, or null when not a message request.
  final String? requestStatus;
  final bool isArchived;
  final DateTime createdAt;

  // Computed fields.

  /// Session name, group name or the other person's name.
  final String title;

  /// ChatHeader subtitle: "5 participants · Fri 14 Nov, 19:00",
  /// "Thu 20 Nov · archived", "6 members", "Friend",
  /// "Not friends · message request".
  final String subtitle;

  /// Archived Inbox row line: "Read-only · rescheduled to Sun 16 Nov".
  final String? archivedNote;

  /// The other person of a direct chat.
  final ProfileSummary? otherUser;

  /// Everyone in the chat (`chat_members`), me included.
  final List<ProfileSummary> members;

  /// The session of a session chat (same shape as GET /sessions/{id}).
  final Session? session;

  /// Latest message that was not unsent.
  final ChatMessage? lastMessage;

  /// "Nadia: See you at 7!", "You: Nice. See you at the arena at 4!",
  /// "Coming to the Morning Run on Sunday?".
  final String preview;
  final DateTime? lastMessageAt;

  /// Messages from others after my `last_read_at` (system ones excluded).
  final int unreadCount;

  /// My `chat_members.is_muted`.
  final bool isMuted;

  /// A pending message request to me (listed under Requests).
  final bool isRequest;
  final ChatRequest? request;

  bool get isSession => type == 'session';
  bool get isDirect => type == 'direct';
  bool get isGroup => type == 'group';

  /// Archived chats are read-only.
  bool get isReadOnly => isArchived;
  bool get hasUnread => unreadCount > 0;
  bool get isPendingRequest => requestStatus == 'pending';
  int get memberCount => members.length;

  /// Members other than me, for group avatars.
  List<ProfileSummary> othersThan(String myId) =>
      members.where((m) => m.id != myId).toList();

  Json toJson() => {
    'id': id,
    'type': type,
    'session_id': sessionId,
    'name': name,
    'request_status': requestStatus,
    'is_archived': isArchived,
    'created_at': timeToJson(createdAt),
    'title': title,
    'subtitle': subtitle,
    'archived_note': archivedNote,
    'other_user': otherUser?.toJson(),
    'members': members.map((m) => m.toJson()).toList(),
    'session': session?.toJson(),
    'last_message': lastMessage?.toJson(),
    'preview': preview,
    'last_message_at': timeToJson(lastMessageAt),
    'unread_count': unreadCount,
    'is_muted': isMuted,
    'is_request': isRequest,
    'request': request?.toJson(),
  };
}
