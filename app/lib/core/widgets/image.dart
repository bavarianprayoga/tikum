import 'dart:async' show scheduleMicrotask;
import 'dart:math' as math;
import 'dart:ui' show TargetImageSize;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Whether [path] is a URL (`http://`, `https://`) rather than an app asset.
bool isNetworkImagePath(String path) =>
    path.startsWith('http://') || path.startsWith('https://');

/// A session cover, profile photo or chat photo: [TikumNetworkImage] for a
/// URL from the API (`cover_photo_url`, `photo_url`, `attachments[].url`),
/// `Image.asset` for an asset path (sample data, category images). Without
/// [errorBuilder] a failed image shows the muted surface colour.
///
/// [decodeSize]: see [TikumNetworkImage.decodeSize]. [placeholder] stands in
/// for a photo from the network until it is there.
Image tikumImage(
  String path, {
  BoxFit? fit,
  double? width,
  double? height,
  Size? decodeSize,
  WidgetBuilder? placeholder,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  final onError = errorBuilder ?? _mutedFallback;
  if (isNetworkImagePath(path)) {
    final image = TikumNetworkImage(path, decodeSize: decodeSize);
    Image photo(ImageErrorWidgetBuilder onError, {Key? key}) => Image(
      key: key,
      image: image,
      fit: fit,
      width: width,
      height: height,
      excludeFromSemantics: true,
      // Another copy of the same photo never blanks the one on screen.
      gaplessPlayback: image._isSigned,
      frameBuilder: placeholder == null
          ? null
          : (context, child, frame, _) =>
                frame == null ? placeholder(context) : child,
      errorBuilder: onError,
    );
    return photo(
      (context, error, stack) => switch (error) {
        // An older, expired link was still loading when this one came: its
        // failure isn't this link's, which gets a try of its own.
        NetworkImageLoadException(:final uri)
            when uri != Uri.base.resolve(path) =>
          photo(onError, key: ValueKey(uri)),
        _ => onError(context, error, stack),
      },
    );
  }
  return Image.asset(
    path,
    fit: fit,
    width: width,
    height: height,
    excludeFromSemantics: true,
    errorBuilder: onError,
  );
}

Widget _mutedFallback(BuildContext context, Object error, StackTrace? stack) =>
    ColoredBox(color: context.colors.surfaceMuted);

/// A photo from Storage, kept in memory by its file. The API signs a chat
/// photo's link anew in every answer (docs/backend/storage.md § Reading
/// files), so for the image cache the signature isn't part of it: a fresh
/// link finds the picture that is there, and is used when there is none or
/// the old link failed. A public link names one file for good and counts
/// whole.
@immutable
class TikumNetworkImage extends ImageProvider<(String, Size?)> {
  const TikumNetworkImage(this.url, {this.decodeSize});

  final String url;

  /// The area the photo has to cover, in logical pixels: it is decoded no
  /// larger than that takes. Null = its full size. Each size is a copy (and
  /// a download) of its own, so places the photo flies between share one.
  final Size? decodeSize;

  bool get _isSigned => url.contains('/object/sign/');

  @override
  Future<(String, Size?)> obtainKey(ImageConfiguration configuration) {
    final size = decodeSize;
    return SynchronousFuture((
      _isSigned ? url.split('?').first : url,
      size == null ? null : size * (configuration.devicePixelRatio ?? 1),
    ));
  }

  @override
  ImageStreamCompleter loadImage(
    (String, Size?) key,
    ImageDecoderCallback decode,
  ) {
    final (_, area) = key;
    final network = NetworkImage(url);
    final completer = network.loadImage(
      network,
      area == null
          ? decode
          : (buffer, {getTargetSize}) => decode(
              buffer,
              getTargetSize: (width, height) {
                final scale = math.max(
                  area.width / width,
                  area.height / height,
                );
                return scale >= 1
                    ? const TargetImageSize()
                    : TargetImageSize(
                        width: (width * scale).ceil(),
                        height: (height * scale).ceil(),
                      );
              },
            ),
    );
    // A failed photo leaves the cache, so the next link tries again. In a
    // microtask, as NetworkImage does it for its own key: the cache may not
    // have the photo yet.
    completer.addEphemeralErrorListener(
      (_, _) => scheduleMicrotask(
        () => PaintingBinding.instance.imageCache.evict(key),
      ),
    );
    return completer;
  }

  @override
  bool operator ==(Object other) =>
      other is TikumNetworkImage &&
      other.url == url &&
      other.decodeSize == decodeSize;

  @override
  int get hashCode => Object.hash(url, decodeSize);

  @override
  String toString() => 'TikumNetworkImage("$url", decodeSize: $decodeSize)';
}
