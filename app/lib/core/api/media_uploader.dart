import 'dart:typed_data';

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
    if (file == null) return null;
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
