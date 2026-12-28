import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart'
    show BaseOptions, Dio, DioException, Options, ResponseType;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:v_video_compressor/v_video_compressor.dart';

import '../config.dart';
import '../models/json.dart';
import 'tikum_api.dart';

/// The `chat-media` bucket's per-file limit, 50 MB (storage.md § Buckets).
const int maxChatMediaBytes = 52428800;

/// The buckets anyone can read, at URLs that stay the same (storage.md
/// § Buckets).
const _publicBuckets = {'avatars', 'session-covers'};

/// Longest video that can be attached, in seconds (chats.md: 1–60).
const int maxVideoSeconds = 60;

/// Timeouts of the streamed video upload, so a stalled one fails ("Couldn't
/// upload the video") and Send unlocks. Five minutes sends 50 MB at about
/// 1.4 Mbit/s.
final videoUploadOptions = BaseOptions(
  connectTimeout: const Duration(seconds: 30),
  sendTimeout: const Duration(minutes: 5),
  receiveTimeout: const Duration(minutes: 1),
);

/// How long a photo may take through the Storage client, which has no limit
/// of its own. Two minutes sends 10 MB, the most a cover may be (storage.md
/// § Buckets), at about 0.7 Mbit/s; a picked photo is at most 2048 px wide
/// and far smaller.
const Duration photoUploadTimeout = Duration(minutes: 2);

/// What an upload of [media] that failed with [error] throws, so the screens
/// catch one type: the connection message when Storage wasn't reached (Dio
/// without an answer, or the Storage client's ClientException), else that
/// the file didn't go up.
TikumApiException uploadFailure(Exception error, PickedMedia media) {
  final reached = switch (error) {
    DioException(:final response, error: final cause) =>
      response != null || cause is FileSystemException,
    StorageException() || FileSystemException() => true,
    _ => false,
  };
  return TikumApiException(
    0,
    reached
        ? "Couldn't upload the ${media is PickedVideo ? 'video' : 'photo'}. "
              'Try again.'
        : connectionErrorMessage,
    code: reached ? null : TikumApiException.networkUnavailable,
    detail: '$error',
  );
}

/// A photo or video picked on the device for a chat message.
sealed class PickedMedia {
  const PickedMedia();
}

/// A photo picked on the device, kept in memory for its preview and upload.
class PickedImage extends PickedMedia {
  const PickedImage(this.bytes, this.contentType);

  final Uint8List bytes;

  /// `image/jpeg`, `image/png` or `image/webp` (uploads.md).
  final String contentType;
}

/// A video picked on the device. It stays in its file, which is streamed
/// when uploaded; only the JPEG poster frame is in memory.
class PickedVideo extends PickedMedia {
  const PickedVideo({
    required this.path,
    required this.thumbnail,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.sizeBytes,
  });

  final String path;

  /// The poster frame, uploaded as the attachment's `thumbnail_path`.
  final PickedImage thumbnail;
  final int durationMs;
  final int width, height;
  final int sizeBytes;

  /// `duration_seconds` (chats.md: 1–60), in whole seconds.
  int get durationSeconds => math.max(1, (durationMs / 1000).round());
}

/// How wide a picked photo may be, in stored pixels: a cover or a chat photo
/// fills the screen.
const double photoMaxWidth = 2048;

/// The same for a profile photo, which is never shown larger than 88 logical
/// px (308 px on a 3.5x screen) and is downloaded in every list of people.
/// The width counts before the photo is rotated, so it leaves room for the
/// short side: 360 px at 16:9.
const double profilePhotoMaxWidth = 640;

/// Where chat media comes from: the camera takes a photo or records a
/// video, the system photo picker offers both.
enum MediaSource { photoCamera, videoCamera, library }

/// Device photos and videos to Supabase Storage
/// (docs/backend/api/uploads.md): the API signs an upload URL for a path it
/// picks, the app uploads the file, then records the returned path
/// (photo_path, cover_photo_path, attachments).
abstract interface class MediaUploader {
  /// One photo from the system photo picker, or from the [camera], scaled
  /// down to [maxWidth]; null when cancelled.
  Future<PickedImage?> pickImage({
    bool camera = false,
    double maxWidth = photoMaxWidth,
  });

  /// Chat media: one photo or video from the camera, or up to [limit]
  /// photos and videos from the system photo picker; empty when cancelled.
  /// Videos come as picked: measured, with their poster frame, not yet
  /// compressed.
  Future<List<PickedMedia>> pickMedia(MediaSource source, {required int limit});

  /// Re-encodes [video] as an H.264 MP4 of at most 720p. Null when the
  /// device can't.
  Future<PickedVideo?> compressVideo(PickedVideo video);

  /// Deletes the file [compressVideo] made for [video] once it's sent,
  /// removed or refused. A picked original is never deleted.
  void discard(PickedVideo video);

  /// Downloads a stored photo from its signed or public [url], e.g. the
  /// cover Host again copies into the new session; null when it can't be
  /// loaded.
  Future<PickedImage?> fetchImage(String url);

  /// POST /uploads {purpose, content_type, ...fields}, then the upload to
  /// the signed URL. Returns the stored path.
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  });
}

/// Set when the app runs against Supabase (main.dart); null on sample data,
/// where screens keep their bundled sample pictures.
final mediaUploaderProvider = Provider<MediaUploader?>((ref) => null);

/// Bytes of one file sent so far, out of [total].
typedef UploadProgress = void Function(int sent, int total);

/// A [MediaUploader] that reports how far an upload is. Separate from
/// [MediaUploader] so uploaders without progress (and test fakes) keep
/// working; the chat checks for it.
abstract interface class ProgressMediaUploader implements MediaUploader {
  /// [MediaUploader.upload], calling [onProgress] as the file goes up.
  Future<String> uploadWithProgress(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
    UploadProgress? onProgress,
  });
}

/// [bytes] in parts of 32 kB, so an upload can report how far it is.
Stream<List<int>> photoParts(Uint8List bytes) async* {
  const part = 32 * 1024;
  for (var at = 0; at < bytes.length; at += part) {
    yield Uint8List.sublistView(
      bytes,
      at,
      at + part < bytes.length ? at + part : bytes.length,
    );
  }
}

const _videoExtensions = {'mp4', 'm4v', 'mov', '3gp', 'webm', 'mkv'};

/// [MediaUploader] on `image_picker`, `v_video_compressor` and
/// `supabase_flutter`.
class LiveMediaUploader implements ProgressMediaUploader {
  LiveMediaUploader(this._ref) {
    // The package writes to app files dirs, which Android never clears:
    // this removes what a run that ended before [discard] left there.
    _videos.cleanupFiles(
      deleteThumbnails: true,
      deleteCompressedVideos: true,
      clearCache: false,
    );
  }

  final Ref _ref;
  final _videos = VVideoCompressor();

  /// Files [compressVideo] made, which [discard] may delete.
  final _compressed = <String>{};

  @override
  Future<PickedImage?> pickImage({
    bool camera = false,
    double maxWidth = photoMaxWidth,
  }) async {
    // Downscaled and re-encoded on the device (architecture.md § Uploads:
    // compress photos).
    final file = await ImagePicker().pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: maxWidth,
      imageQuality: 85,
    );
    return file == null ? null : _picked(file);
  }

  @override
  Future<List<PickedMedia>> pickMedia(
    MediaSource source, {
    required int limit,
  }) async {
    final picker = ImagePicker();
    final files = switch (source) {
      MediaSource.photoCamera => [
        ?await picker.pickImage(
          source: ImageSource.camera,
          maxWidth: photoMaxWidth,
          imageQuality: 85,
        ),
      ],
      MediaSource.videoCamera => [
        ?await picker.pickVideo(
          source: ImageSource.camera,
          maxDuration: const Duration(seconds: maxVideoSeconds),
        ),
      ],
      MediaSource.library => await picker.pickMultipleMedia(
        maxWidth: photoMaxWidth,
        imageQuality: 85,
        limit: limit,
      ),
    };
    return [
      for (final f in files)
        if (source == MediaSource.videoCamera || _isVideo(f))
          // The picker only offers videos Android has read, so a failed
          // probe means a broken file: it's left out.
          ?await _video(f.path)
        else
          await _picked(f),
    ];
  }

  bool _isVideo(XFile file) =>
      file.mimeType?.startsWith('video/') ??
      _videoExtensions.contains(file.name.split('.').last.toLowerCase());

  Future<PickedVideo?> _video(String path, [PickedImage? poster]) async {
    final info = await _videos.getVideoInfo(path);
    // The API takes positive dimensions only; a video without them can't
    // be read anyway.
    if (info == null || info.width <= 0 || info.height <= 0) return null;
    poster ??= await _poster(path);
    if (poster == null) return null;
    return PickedVideo(
      path: path,
      thumbnail: poster,
      durationMs: info.durationMillis,
      width: info.width,
      height: info.height,
      sizeBytes: info.fileSizeBytes,
    );
  }

  /// The first frame as a JPEG of at most 720 px, kept in memory: its
  /// file is deleted once read.
  Future<PickedImage?> _poster(String path) async {
    final frame = await _videos.getVideoThumbnail(
      path,
      const VVideoThumbnailConfig(maxWidth: 720, maxHeight: 720),
    );
    if (frame == null) return null;
    final file = File(frame.thumbnailPath);
    final bytes = await file.readAsBytes();
    file.delete().ignore();
    return PickedImage(bytes, 'image/jpeg');
  }

  @override
  Future<PickedVideo?> compressVideo(PickedVideo video) async {
    final result = await _videos.compressVideo(
      video.path,
      VVideoCompressionConfig.medium(
        // The bucket takes MP4 only, so the original is kept only when it
        // already is one and re-encoding wouldn't shrink it.
        fallbackToOriginalIfNotSmaller: video.path.toLowerCase().endsWith(
          '.mp4',
        ),
        // The package picks HEVC for 720p where the device encodes it;
        // H.264 plays on every phone.
        advanced: const VVideoAdvancedConfig(videoCodec: VVideoCodec.h264),
      ),
    );
    if (result == null) return null;
    final path = result.compressedFilePath;
    // The package answers the original's path when it kept the original.
    if (path != video.path) _compressed.add(path);
    final compressed = await _video(path, video.thumbnail);
    if (compressed == null) _delete(path);
    return compressed;
  }

  @override
  void discard(PickedVideo video) => _delete(video.path);

  void _delete(String path) {
    if (_compressed.remove(path)) File(path).delete().ignore();
  }

  Future<PickedImage> _picked(XFile file) async {
    final name = file.name.toLowerCase();
    final type =
        file.mimeType ??
        (name.endsWith('.png')
            ? 'image/png'
            : name.endsWith('.webp')
            ? 'image/webp'
            : 'image/jpeg');
    return PickedImage(await file.readAsBytes(), type);
  }

  @override
  Future<PickedImage?> fetchImage(String url) async {
    try {
      // As the API client's, so a stalled download doesn't keep Create on
      // its spinner.
      final options = BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
      );
      final response = await Dio(
        options,
      ).get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
      final bytes = response.data;
      if (bytes == null) return null;
      final type = response.headers.value('content-type');
      return PickedImage(
        Uint8List.fromList(bytes),
        type == null ? 'image/jpeg' : type.split(';').first.trim(),
      );
    } on DioException {
      return null;
    }
  }

  @override
  Future<String> upload(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
  }) => uploadWithProgress(media, purpose: purpose, fields: fields);

  @override
  Future<String> uploadWithProgress(
    PickedMedia media, {
    required String purpose,
    Map<String, String> fields = const {},
    UploadProgress? onProgress,
  }) async {
    final json = asJson(
      await _ref
          .read(apiProvider)
          .post(
            '/uploads',
            body: {
              'purpose': purpose,
              'content_type': switch (media) {
                PickedImage(:final contentType) => contentType,
                PickedVideo() => 'video/mp4',
              },
              ...fields,
            },
          ),
    );
    final bucket = json['bucket'] as String;
    final path = json['path'] as String;
    final token = json['token'] as String;
    try {
      switch (media) {
        case PickedImage(:final bytes, :final contentType):
          onProgress?.call(0, bytes.length);
          // The Storage client reports no progress, so a photo someone waits
          // for goes up like a video, in parts. If Storage refuses that, the
          // client sends it below.
          if (onProgress != null &&
              await _tryUploadInParts(
                bucket,
                path,
                token,
                bytes,
                contentType,
                onProgress,
              )) {
            return path;
          }
          await Supabase.instance.client.storage
              .from(bucket)
              .uploadBinaryToSignedUrl(
                path,
                token,
                bytes,
                FileOptions(contentType: contentType),
              )
              .timeout(photoUploadTimeout);
          onProgress?.call(bytes.length, bytes.length);
        case PickedVideo():
          await _uploadFile(bucket, path, token, File(media.path), onProgress);
      }
    } on Exception catch (e) {
      throw uploadFailure(e, media);
    }
    return path;
  }

  /// Uploads a photo in parts, reporting each. False when Storage answered
  /// with an error; a lost connection throws.
  Future<bool> _tryUploadInParts(
    String bucket,
    String path,
    String token,
    Uint8List bytes,
    String contentType,
    UploadProgress onProgress,
  ) async {
    try {
      await _putStream(
        bucket,
        path,
        token,
        photoParts(bytes),
        length: bytes.length,
        contentType: contentType,
        onProgress: onProgress,
      );
      return true;
    } on DioException catch (e) {
      if (e.response != null) return false;
      rethrow;
    }
  }

  /// A raw `PUT` with [data] streamed as the body, to the signed URL that
  /// `uploadToSignedUrl` uses. That one sends multipart and reads the whole
  /// file into memory first.
  Future<void> _putStream(
    String bucket,
    String path,
    String token,
    Stream<List<int>> data, {
    required int length,
    required String contentType,
    UploadProgress? onProgress,
  }) async {
    final client = Supabase.instance.client;
    final session = client.auth.currentSession;
    await Dio(videoUploadOptions).put<void>(
      '${client.storage.url}/object/upload/sign/$bucket/$path',
      queryParameters: {'token': token},
      data: data,
      onSendProgress: onProgress == null
          ? null
          : (sent, total) => onProgress(sent, total > 0 ? total : length),
      options: Options(
        headers: {
          ...client.storage.headers,
          'apikey': Env.supabasePublishableKey,
          if (session != null) 'Authorization': 'Bearer ${session.accessToken}',
          'content-type': contentType,
          'content-length': length,
          'x-upsert': 'false',
          // Storage keeps a raw body without this as `no-cache`, so its CDN
          // asks for the file on every download. An hour is what the Storage
          // client sends too, and the longest a deleted photo may stay there.
          if (_publicBuckets.contains(bucket)) 'cache-control': 'max-age=3600',
        },
      ),
    );
  }

  Future<void> _uploadFile(
    String bucket,
    String path,
    String token,
    File file, [
    UploadProgress? onProgress,
  ]) async {
    await _putStream(
      bucket,
      path,
      token,
      file.openRead(),
      length: await file.length(),
      contentType: 'video/mp4',
      onProgress: onProgress,
    );
  }
}
