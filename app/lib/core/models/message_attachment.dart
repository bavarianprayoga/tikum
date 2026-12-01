import 'json.dart';

/// Row of `message_attachments`: a photo or video of a message, plus the
/// sample-only `duration_seconds` of a video (the real table has no column
/// for it yet).
class MessageAttachment {
  const MessageAttachment({
    required this.id,
    required this.messageId,
    required this.filePath,
    required this.mediaType,
    this.durationSeconds,
  });

  factory MessageAttachment.fromJson(Json json) => MessageAttachment(
    id: json['id'] as String,
    messageId: json['message_id'] as String,
    filePath: json['file_path'] as String,
    mediaType: json['media_type'] as String,
    durationSeconds: intOrNull(json['duration_seconds']),
  );

  final String id;
  final String messageId;

  /// Asset path in sample mode (for a video: a poster image), a Supabase
  /// Storage path later.
  final String filePath;

  /// `photo` or `video`.
  final String mediaType;

  /// Video length in seconds (sample-only), null for photos.
  final int? durationSeconds;

  bool get isPhoto => mediaType == 'photo';
  bool get isVideo => mediaType == 'video';

  Json toJson() => {
    'id': id,
    'message_id': messageId,
    'file_path': filePath,
    'media_type': mediaType,
    'duration_seconds': durationSeconds,
  };
}

/// One picked item to send with POST /chats/{id}/messages.
class NewAttachment {
  const NewAttachment({
    required this.filePath,
    required this.mediaType,
    this.durationSeconds,
  });

  const NewAttachment.photo(this.filePath)
    : mediaType = 'photo',
      durationSeconds = null;

  const NewAttachment.video(this.filePath, {this.durationSeconds})
    : mediaType = 'video';

  final String filePath;

  /// `photo` or `video`.
  final String mediaType;
  final int? durationSeconds;

  bool get isVideo => mediaType == 'video';

  Json toJson() => {
    'file_path': filePath,
    'media_type': mediaType,
    if (durationSeconds != null) 'duration_seconds': durationSeconds,
  };

  @override
  bool operator ==(Object other) =>
      other is NewAttachment &&
      other.filePath == filePath &&
      other.mediaType == mediaType &&
      other.durationSeconds == durationSeconds;

  @override
  int get hashCode => Object.hash(filePath, mediaType, durationSeconds);
}
