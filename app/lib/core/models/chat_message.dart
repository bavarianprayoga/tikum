import 'json.dart';
import 'message_attachment.dart';
import 'profile_summary.dart';

/// Message (objects.md § Message): a text message with attachments, or a
/// system line ("Bima joined the session") built from `event`, `sender`
/// and `subject`.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.chatRoomId,
    required this.sender,
    required this.sentAt,
    this.content,
    this.unsentAt,
    this.attachments = const [],
    this.kind = 'text',
    this.event,
    this.subject,
    this.status,
    this.isMine = false,
    this.pending = false,
  });

  /// [meId], the signed-in user, decides [isMine].
  factory ChatMessage.fromJson(Json json, {String? meId}) {
    final sender = ProfileSummary.fromJson(asJson(json['sender']));
    final kind = json['kind'] as String? ?? 'text';
    return ChatMessage(
      id: json['id'] as String,
      chatRoomId: json['chat_room_id'] as String,
      sender: sender,
      content: json['content'] as String?,
      sentAt: parseTime(json['sent_at']),
      unsentAt: parseTimeOrNull(json['unsent_at']),
      attachments: asJsonList(json['attachments'])
          .map(MessageAttachment.fromJson)
          .toList(),
      kind: kind,
      event: json['event'] as String?,
      subject: json['subject'] == null
          ? null
          : ProfileSummary.fromJson(asJson(json['subject'])),
      isMine: kind == 'text' && meId != null && sender.id == meId,
    );
  }

  final String id;
  final String chatRoomId;

  /// The author; for a system message the person who caused it.
  final ProfileSummary sender;

  /// Text or caption; null for media without a caption, unsent and system
  /// messages.
  final String? content;
  final DateTime sentAt;

  /// Set when the sender unsent the message.
  final DateTime? unsentAt;
  final List<MessageAttachment> attachments;

  /// `text` or `system`.
  final String kind;

  /// System messages: `group_created`, `member_added`, `joined_session`,
  /// `left_session`, `rescheduled` or `cancelled`.
  final String? event;

  /// The added person of a `member_added` event.
  final ProfileSummary? subject;

  /// My messages: `read` ("✓✓ Read") once another member's `last_read_at`
  /// reaches them, else `sent`. Set by the provider from the room's members.
  final String? status;

  /// Sent by the current user.
  final bool isMine;

  /// Shown on Send, before the server has confirmed it (never from JSON).
  final bool pending;

  bool get isSystem => kind == 'system';
  bool get isUnsent => unsentAt != null;
  bool get isRead => status == 'read';

  /// The centred line of a system message (chats.md § System messages).
  String get systemLine {
    final who = sender.firstName;
    return switch (event) {
      'group_created' => '$who created the group',
      'member_added' =>
        '$who added ${subject?.firstName ?? 'someone'} to the group',
      'joined_session' => '$who joined the session',
      'left_session' => '$who left the session',
      'rescheduled' => '$who rescheduled the session',
      'cancelled' => '$who cancelled the session',
      _ => content ?? '',
    };
  }

  /// [content] (or the system line), or an empty string.
  String get text => isSystem ? systemLine : content ?? '';
  bool get hasText => text.trim().isNotEmpty;
  bool get hasMedia => attachments.isNotEmpty;

  /// Two or more attachments (album bubble).
  bool get isAlbum => attachments.length > 1;

  /// "✓✓ Read" / "✓ Sent" / null.
  String? get statusLabel => switch (status) {
    'read' => '✓✓ Read',
    'sent' => '✓ Sent',
    _ => null,
  };

  ChatMessage withStatus(String? status) => ChatMessage(
    id: id,
    chatRoomId: chatRoomId,
    sender: sender,
    sentAt: sentAt,
    content: content,
    unsentAt: unsentAt,
    attachments: attachments,
    kind: kind,
    event: event,
    subject: subject,
    status: status,
    isMine: isMine,
    pending: pending,
  );

  Json toJson() => {
    'id': id,
    'chat_room_id': chatRoomId,
    'sender': sender.toJson(),
    'kind': kind,
    'event': event,
    'subject': subject?.toJson(),
    'content': content,
    'sent_at': timeToJson(sentAt),
    'unsent_at': timeToJson(unsentAt),
    'attachments': attachments.map((a) => a.toJson()).toList(),
  };
}
