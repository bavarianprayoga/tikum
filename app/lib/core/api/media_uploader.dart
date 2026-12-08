import 'dart:typed_data';

import 'package:dio/dio.dart' show Dio, DioException, Options, ResponseType;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/json.dart';
import 'tikum_api.dart';

/// A photo picked on the device, kept in memory for its preview and upload.
class PickedImage {
  const PickedImage(this.bytes, this.contentType);

  final Uint8List bytes;

  /// `image/jpeg`, `image/png` or `image/webp` (uploads.md).
  final String contentType;
}

/// Device photos to Supabase Storage (docs/backend/api/uploads.md): the API
/// signs an upload URL for a path it picks, the app uploads the bytes, then
/// records the returned path (photo_path, cover_photo_path, attachments).
abstract interface class MediaUploader {
  /// The system photo picker; null when cancelled.
  Future<PickedImage?> pickImage();

  /// Chat photos: one from the camera, or up to [limit] from the system
  /// photo picker; empty when cancelled. Videos are an open item
  /// (architecture.md § Packages: compression and thumbnails).
  Future<List<PickedImage>> pickImages({
    required bool camera,
    required int limit,
  });

  /// Downloads a stored photo from its signed or public [url], e.g. the
  /// cover Host again copies into the new session; null when it can't be
  /// loaded.
  Future<PickedImage?> fetchImage(String url);

  /// POST /uploads {purpose, content_type, ...fields}, then
  /// uploadToSignedUrl. Returns the stored path.
  Future<String> upload(
    PickedImage image, {
    required String purpose,
    Map<String, String> fields = const {},
  });
}

/// Set when the app runs against Supabase (main.dart); null on sample data,
/// where screens keep their bundled sample pictures.
final mediaUploaderProvider = Provider<MediaUploader?>((ref) => null);

/// [MediaUploader] on `image_picker` and `supabase_flutter`.
class LiveMediaUploader implements MediaUploader {
  LiveMediaUploader(this._ref);

  final Ref _ref;

  @override
  Future<PickedImage?> pickImage() async {
    // Downscaled and re-encoded on the device (architecture.md § Uploads:
    // compress photos). Videos are an open item in the docs.
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      imageQuality: 85,
    );
    return file == null ? null : _picked(file);
  }

  @override
  Future<List<PickedImage>> pickImages({
    required bool camera,
    required int limit,
  }) async {
    final picker = ImagePicker();
    final files = camera
        ? [
            ?await picker.pickImage(
              source: ImageSource.camera,
              maxWidth: 2048,
              imageQuality: 85,
            ),
          ]
        : limit < 2
        ? [
            ?await picker.pickImage(
              source: ImageSource.gallery,
              maxWidth: 2048,
              imageQuality: 85,
            ),
          ]
        : await picker.pickMultiImage(
            maxWidth: 2048,
            imageQuality: 85,
            limit: limit,
          );
    return [for (final f in files) await _picked(f)];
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
      final response = await Dio().get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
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
    PickedImage image, {
    required String purpose,
    Map<String, String> fields = const {},
  }) async {
    final json = asJson(
      await _ref
          .read(apiProvider)
          .post(
            '/uploads',
            body: {
              'purpose': purpose,
              'content_type': image.contentType,
              ...fields,
            },
          ),
    );
    final path = json['path'] as String;
    try {
      await Supabase.instance.client.storage
          .from(json['bucket'] as String)
          .uploadBinaryToSignedUrl(
            path,
            json['token'] as String,
            image.bytes,
            FileOptions(contentType: image.contentType),
          );
    } on StorageException catch (e) {
      throw TikumApiException(
        0,
        "Couldn't upload the photo. Try again.",
        detail: e.message,
      );
    }
    return path;
  }
}
