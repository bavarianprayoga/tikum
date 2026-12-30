import '../mentions.dart';
import 'json.dart';
import 'message_attachment.dart';
import 'profile_summary.dart';

/// The reactions a member can pick, as the API checks them (chats.md §
/// Reactions). ❤️ is two code points (U+2764 U+FE0F).
const List<String> reactionEmojis = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

/// "Photo", "Video", "3 photos", "2 videos", "4 items"; empty for none.
String mediaSummary(List<String> mediaTypes) {
  if (mediaTypes.isEmpty) return '';
  final photos = mediaTypes.where((t) => t == 'photo').length;
  final videos = mediaTypes.length - photos;
  if (mediaTypes.length == 1) return photos == 1 ? 'Photo' : 'Video';
  if (videos == 0) return '$photos photos';
  if (photos == 0) return '$videos videos';
  return '${mediaTypes.length} items';
}

/// What an ended message says in place of its text: its sender unsent it, or
/// Tikum removed it after a report.
String endedMessageLine({required bool isRemoved}) =>
    isRemoved ? 'Message removed by Tikum' : 'Message unsent';

/// The sentence of a system message's [event] (chats.md § System messages),
/// the same in the chat and in Messages. [who] caused it: "You" or a first
/// name. [added] is the person of `member_added`. Empty for an event this
/// app doesn't know yet.
String eventLine(String event, {required String who, String? added}) =>
    switch (event) {
      'group_created' => '$who created the group',
      'member_added' => '$who added ${added ?? 'someone'} to the group',
      'left_group' => '$who left the group',
      'joined_session' => '$who joined the session',
      'left_session' => '$who left the session',
      'rescheduled' => '$who moved this to a new session',
      'cancelled' => '$who cancelled the session',
      'message_pinned' => '$who pinned a message',
      _ => '',
    };

/// A shared point on the map, not live (chats.md § Share a location).
class ChatLocation {
  const ChatLocation({
    required this.lat,
    required this.lng,
    this.name,
    this.address,
  });

  factory ChatLocation.fromJson(Json json) => ChatLocation(
    lat: (json['lat'] as num).toDouble(),
    lng: (json['lng'] as num).toDouble(),
    name: json['name'] as String?,
    address: json['address'] as String?,
  );

  /// `location` of a Message, MessagePreview or quote, or null.
  static ChatLocation? fromJsonOrNull(Object? json) =>
      json == null ? null : ChatLocation.fromJson(asJson(json));

  final double lat, lng;

  /// As the user typed it; optional.
  final String? name;

  /// Usually from GET /places/reverse-geocode; optional.
  final String? address;

  /// "📍 GOR Bintaro", or "📍 Location" without a name.
  String get label {
    final n = name?.trim() ?? '';
    return '📍 ${n.isEmpty ? 'Location' : n}';
  }

  /// The body's `location`: `name` and `address` only when set.
  Json toJson() => {
    'lat': lat,
    'lng': lng,
    if (name?.trim() case final n? when n.isNotEmpty) 'name': n,
    if (address?.trim() case final a? when a.isNotEmpty) 'address': a,
  };
}

/// A reply's quoted message as it is now (objects.md § Message
/// `reply_to`).
class MessageQuote {
  const MessageQuote({
    required this.id,
    required this.sender,
    this.content,
    this.mediaTypes = const [],
    this.unsentAt,
    this.isRemoved = false,
    this.location,
  });

  factory MessageQuote.fromJson(Json json) => MessageQuote(
    id: json['id'] as String,
    sender: ProfileSummary.fromJson(asJson(json['sender'])),
    content: json['content'] as String?,
    mediaTypes: [
      for (final t in (json['media_types'] as List?) ?? const []) t as String,
    ],
    unsentAt: parseTimeOrNull(json['unsent_at']),
    isRemoved: json['is_removed'] as bool? ?? false,
    location: ChatLocation.fromJsonOrNull(json['location']),
  );

  /// The quote of [m], to show while a reply to it is written and sent.
  factory MessageQuote.of(ChatMessage m) => MessageQuote(
    id: m.id,
    sender: m.sender,
    content: m.content,
    mediaTypes: [for (final a in m.attachments) a.mediaType],
    location: m.location,
  );

  final String id;
  final ProfileSummary sender;
  final String? content;
  final List<String> mediaTypes;
  final DateTime? unsentAt;
  final bool isRemoved;
  final ChatLocation? location;

  /// "Bring the rackets?", "Photo", "📍 GOR Bintaro" or [endedMessageLine].
  String get text {
    if (unsentAt != null) return endedMessageLine(isRemoved: isRemoved);
    final c = content?.trim() ?? '';
    return c.isNotEmpty ? c : location?.label ?? mediaSummary(mediaTypes);
  }

  Json toJson() => {
    'id': id,
    'sender': sender.toJson(),
    'content': content,
    'media_types': mediaTypes,
    'unsent_at': timeToJson(unsentAt),
    'is_removed': isRemoved,
    'location': location?.toJson(),
  };
}

/// One emoji on a message and who chose it, in the order they did
/// (objects.md § Message `reactions`).
class MessageReaction {
  const MessageReaction({required this.emoji, required this.users});

  factory MessageReaction.fromJson(Json json) => MessageReaction(
    emoji: json['emoji'] as String,
    users: asJsonList(json['users']).map(ProfileSummary.fromJson).toList(),
  );

  final String emoji;
  final List<ProfileSummary> users;

  bool hasUser(String id) => users.any((u) => u.id == id);

  Json toJson() => {
    'emoji': emoji,
    'users': users.map((u) => u.toJson()).toList(),
  };
}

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
    this.isRemoved = false,
    this.attachments = const [],
    this.kind = 'text',
    this.event,
    this.subject,
    this.replyTo,
    this.reactions = const [],
    this.status,
    this.readers,
    this.isMine = false,
    this.editedAt,
    this.isForwarded = false,
    this.mentions = const [],
    this.mentionRanges = const [],
    this.location,
  });

  /// [meId], the signed-in user, decides [isMine].
  factory ChatMessage.fromJson(Json json, {String? meId}) {
    final sender = ProfileSummary.fromJson(asJson(json['sender']));
    final kind = json['kind'] as String? ?? 'text';
    final content = json['content'] as String?;
    final mentions = asJsonList(json['mentions'])
        .map(ProfileSummary.fromJson)
        .toList();
    var mentionRanges = asJsonList(json['mention_ranges'])
        .map(MentionRange.fromJson)
        .toList();
    // Written or edited with an app that didn't send them: found by the
    // members' names now.
    if (mentionRanges.isEmpty && mentions.isNotEmpty) {
      mentionRanges = findMentions(content ?? '', {
        for (final p in mentions) p.id: [p.firstName, p.name],
      });
    }
    return ChatMessage(
      id: json['id'] as String,
      chatRoomId: json['chat_room_id'] as String,
      sender: sender,
      content: content,
      sentAt: parseTime(json['sent_at']),
      unsentAt: parseTimeOrNull(json['unsent_at']),
      isRemoved: json['is_removed'] as bool? ?? false,
      attachments: asJsonList(json['attachments'])
          .map(MessageAttachment.fromJson)
          .toList(),
      kind: kind,
      event: json['event'] as String?,
      subject: json['subject'] == null
          ? null
          : ProfileSummary.fromJson(asJson(json['subject'])),
      replyTo: json['reply_to'] == null
          ? null
          : MessageQuote.fromJson(asJson(json['reply_to'])),
      reactions: asJsonList(json['reactions'])
          .map(MessageReaction.fromJson)
          .toList(),
      isMine: kind == 'text' && meId != null && sender.id == meId,
      editedAt: parseTimeOrNull(json['edited_at']),
      isForwarded: json['is_forwarded'] as bool? ?? false,
      mentions: mentions,
      mentionRanges: mentionRanges,
      location: ChatLocation.fromJsonOrNull(json['location']),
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

  /// Set when the sender unsent the message, or Tikum removed it
  /// ([isRemoved]). Nothing the sender wrote is left then.
  final DateTime? unsentAt;
  final bool isRemoved;
  final List<MessageAttachment> attachments;

  /// `text` or `system`.
  final String kind;

  /// System messages: `group_created`, `member_added`, `left_group`,
  /// `joined_session`, `left_session`, `rescheduled`, `cancelled` or
  /// `message_pinned`.
  final String? event;

  /// The added person of a `member_added` event.
  final ProfileSummary? subject;

  /// The message this one replies to.
  final MessageQuote? replyTo;

  /// By emoji, the most chosen first.
  final List<MessageReaction> reactions;

  /// My messages: `read` once every other member's `last_read_at` reaches
  /// them, else `sent`. Null on unsent messages. Set by the provider from
  /// the room's members.
  final String? status;

  /// My messages in group and session chats: how many others have read
  /// them ("Read by 2", also while still `sent`). Null in direct chats.
  final int? readers;

  /// Sent by the current user.
  final bool isMine;

  /// Set once the sender edited the text ("Edited").
  final DateTime? editedAt;

  /// Sent with the "Forwarded" label (chats.md § Forwarding).
  final bool isForwarded;

  /// The members the message mentions ("@Bima"), sorted by name.
  final List<ProfileSummary> mentions;

  /// Where [content] names them, in order.
  final List<MentionRange> mentionRanges;

  /// A shared point (chats.md § Share a location); [content] is then its
  /// optional caption. Null once unsent.
  final ChatLocation? location;

  /// How long after sending the sender may edit (chats.md § Edits).
  static const editWindow = Duration(minutes: 15);

  bool get isSystem => kind == 'system';

  /// Unsent by its sender or removed by Tikum: [endedLine] stands in for it.
  bool get isUnsent => unsentAt != null;
  String? get endedLine =>
      isUnsent ? endedMessageLine(isRemoved: isRemoved) : null;
  bool get isRead => status == 'read';
  bool get isEdited => editedAt != null;

  /// My text message that isn't unsent, within [editWindow] of sending at
  /// [now].
  bool canEditAt(DateTime now) =>
      isMine &&
      kind == 'text' &&
      !isUnsent &&
      now.isBefore(sentAt.add(editWindow));

  /// Replies and reactions take text messages that aren't unsent.
  bool get canQuote => !isSystem && !isUnsent;

  /// The emoji I reacted with, if any.
  String? reactionOf(String userId) =>
      reactions.where((r) => r.hasUser(userId)).firstOrNull?.emoji;

  /// The centred line of a system message, as [meId] reads it.
  String systemLine(String meId) => eventLine(
    event!,
    who: sender.id == meId ? 'You' : sender.firstName,
    added: subject?.firstName,
  );

  /// [content], or an empty string.
  String get text => content ?? '';
  bool get hasText => text.trim().isNotEmpty;
  bool get hasMedia => attachments.isNotEmpty;

  /// Two or more attachments (album bubble).
  bool get isAlbum => attachments.length > 1;

  /// What the status icon announces: "Read" / "Read by 2" / "Sent" / null.
  String? get statusLabel => switch (status) {
    'read' || 'sent' when (readers ?? 0) > 0 => 'Read by $readers',
    'read' => 'Read',
    'sent' => 'Sent',
    _ => null,
  };

  ChatMessage withStatus(String? status, {int? readers}) => ChatMessage(
    id: id,
    chatRoomId: chatRoomId,
    sender: sender,
    sentAt: sentAt,
    content: content,
    unsentAt: unsentAt,
    isRemoved: isRemoved,
    attachments: attachments,
    kind: kind,
    event: event,
    subject: subject,
    replyTo: replyTo,
    reactions: reactions,
    status: status,
    readers: readers,
    isMine: isMine,
    editedAt: editedAt,
    isForwarded: isForwarded,
    mentions: mentions,
    mentionRanges: mentionRanges,
    location: location,
  );

  Json toJson() => {
    'id': id,
    'chat_room_id': chatRoomId,
    'sender': sender.toJson(),
    'kind': kind,
    'event': event,
    'subject': subject?.toJson(),
    'content': content,
    'reply_to': replyTo?.toJson(),
    'reactions': reactions.map((r) => r.toJson()).toList(),
    'sent_at': timeToJson(sentAt),
    'unsent_at': timeToJson(unsentAt),
    'is_removed': isRemoved,
    'edited_at': timeToJson(editedAt),
    'is_forwarded': isForwarded,
    'mentions': mentions.map((p) => p.toJson()).toList(),
    'mention_ranges': mentionRanges.map((r) => r.toJson()).toList(),
    'location': location?.toJson(),
    'attachments': attachments.map((a) => a.toJson()).toList(),
  };
}

/// One photo or video of a chat's Media page (chats.md § GET
/// /chats/{id}/media).
class ChatMediaItem {
  const ChatMediaItem({
    required this.messageId,
    required this.sentAt,
    required this.sender,
    required this.attachment,
  });

  factory ChatMediaItem.fromJson(Json json) => ChatMediaItem(
    messageId: json['message_id'] as String,
    sentAt: parseTime(json['sent_at']),
    sender: ProfileSummary.fromJson(asJson(json['sender'])),
    attachment: MessageAttachment.fromJson(asJson(json['attachment'])),
  );

  final String messageId;
  final DateTime sentAt;
  final ProfileSummary sender;
  final MessageAttachment attachment;
}
