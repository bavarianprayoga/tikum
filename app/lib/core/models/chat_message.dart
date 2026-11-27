import 'json.dart';
import 'message_attachment.dart';
import 'profile_summary.dart';

/// Row of `messages` with the embedded sender and attachments, plus the
/// computed `is_mine` and `status`, and the sample-only `kind`.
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
    this.status,
    this.isMine = false,
  });

  factory ChatMessage.fromJson(Json json) => ChatMessage(
    id: json['id'] as String,
    chatRoomId: json['chat_room_id'] as String,
    sender: ProfileSummary.fromJson(asJson(json['sender'])),
    content: json['content'] as String?,
    sentAt: parseTime(json['sent_at']),
    unsentAt: parseTimeOrNull(json['unsent_at']),
    attachments: asJsonList(json['attachments'])
        .map(MessageAttachment.fromJson)
        .toList(),
    kind: json['kind'] as String? ?? 'text',
    status: json['status'] as String?,
    isMine: json['is_mine'] as bool? ?? false,
  );

  final String id;
  final String chatRoomId;

  /// The sender; for a system message the person who caused it ("Bima" in
  /// "Bima joined the session").
  final ProfileSummary sender;

  /// Text or caption; null for media without a caption.
  final String? content;
  final DateTime sentAt;

  /// Set when the sender unsent the message (such messages are not listed).
  final DateTime? unsentAt;
  final List<MessageAttachment> attachments;

  /// Sample-only: `text` or `system` (centred pill, e.g. "Bima joined the
  /// session"). The real `messages` table needs a column for it.
  final String kind;

  /// My messages: `read` ("✓✓ Read") once another member has read them,
  /// else `sent` ("✓ Sent"). Null for other people's and system messages.
  final String? status;

  /// Sent by the current user.
  final bool isMine;

  bool get isSystem => kind == 'system';
  bool get isUnsent => unsentAt != null;
  bool get isRead => status == 'read';

  /// [content] or an empty string.
  String get text => content ?? '';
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

  Json toJson() => {
    'id': id,
    'chat_room_id': chatRoomId,
    'sender': sender.toJson(),
    'content': content,
    'sent_at': timeToJson(sentAt),
    'unsent_at': timeToJson(unsentAt),
    'attachments': attachments.map((a) => a.toJson()).toList(),
    'kind': kind,
    'status': status,
    'is_mine': isMine,
  };
}
