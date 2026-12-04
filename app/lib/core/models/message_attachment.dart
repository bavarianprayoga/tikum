import 'json.dart';

/// An attachment of a Message (objects.md § Message `attachments`): a photo
/// or video with signed download URLs.
class MessageAttachment {
  const MessageAttachment({
    required this.id,
    required this.filePath,
    required this.mediaType,
    this.url,
    this.thumbnailPath,
    this.thumbnailUrl,
    this.durationSeconds,
    this.width,
    this.height,
  });

  factory MessageAttachment.fromJson(Json json) => MessageAttachment(
    id: json['id'] as String,
    filePath: json['file_path'] as String,
    mediaType: json['media_type'] as String,
    url: json['url'] as String?,
    thumbnailPath: json['thumbnail_path'] as String?,
    thumbnailUrl: json['thumbnail_url'] as String?,
    durationSeconds: intOrNull(json['duration_seconds']),
    width: intOrNull(json['width']),
    height: intOrNull(json['height']),
  );

  final String id;

  /// Path in the `chat-media` bucket (an asset path on sample data).
  final String filePath;

  /// `photo` or `video`.
  final String mediaType;

  /// Signed download URL, valid one hour.
  final String? url;

  /// Videos: the JPEG poster frame.
  final String? thumbnailPath;
  final String? thumbnailUrl;

  /// Videos only (at most 60).
  final int? durationSeconds;
  final int? width;
  final int? height;

  bool get isPhoto => mediaType == 'photo';
  bool get isVideo => mediaType == 'video';

  /// What to draw: the photo, or a video's poster frame.
  String get imagePath =>
      (isVideo ? thumbnailUrl ?? thumbnailPath : null) ?? url ?? filePath;

  Json toJson() => {
    'id': id,
    'media_type': mediaType,
    'file_path': filePath,
    'url': url,
    'thumbnail_path': thumbnailPath,
    'thumbnail_url': thumbnailUrl,
    'duration_seconds': durationSeconds,
    'width': width,
    'height': height,
  };
}

/// One picked item to send with POST /chats/{id}/messages: its uploaded
/// path (chats.md § POST /chats/{id}/messages).
class NewAttachment {
  const NewAttachment({
    required this.filePath,
    required this.mediaType,
    this.durationSeconds,
    this.thumbnailPath,
    this.width,
    this.height,
  });

  const NewAttachment.photo(this.filePath, {this.width, this.height})
    : mediaType = 'photo',
      durationSeconds = null,
      thumbnailPath = null;

  const NewAttachment.video(
    this.filePath, {
    this.durationSeconds,
    this.thumbnailPath,
    this.width,
    this.height,
  }) : mediaType = 'video';

  final String filePath;

  /// `photo` or `video`.
  final String mediaType;
  final int? durationSeconds;

  /// Required for videos: the uploaded poster frame.
  final String? thumbnailPath;
  final int? width;
  final int? height;

  bool get isVideo => mediaType == 'video';

  Json toJson() => {
    'file_path': filePath,
    'media_type': mediaType,
    'duration_seconds': ?durationSeconds,
    'thumbnail_path': ?thumbnailPath,
    'width': ?width,
    'height': ?height,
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
