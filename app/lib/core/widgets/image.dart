import 'dart:async' show scheduleMicrotask, unawaited;
import 'dart:io' show HttpClient, HttpStatus;
import 'dart:math' as math;
import 'dart:ui' show Codec, ImmutableBuffer, TargetImageSize;

import 'package:flutter/foundation.dart'
    show SynchronousFuture, Uint8List, consolidateHttpClientResponseBytes;
import 'package:material_ui/material_ui.dart';

import '../local_store.dart';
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
/// whole, and its photo is also kept on the device ([store]).
@immutable
class TikumNetworkImage extends ImageProvider<(String, Size?)> {
  const TikumNetworkImage(this.url, {this.decodeSize});

  final String url;

  /// Where downloaded covers and profile photos are kept, so the next app
  /// start shows them without a download: the signed-in user's
  /// `photoStoreProvider`, set by the app because an image provider has no
  /// ref. Null = nothing is kept.
  static LocalStore? store;

  /// The area the photo has to cover, in logical pixels: it is decoded no
  /// larger than that takes. Null = its full size. Each size is a copy (and,
  /// unless it's in the [store], a download) of its own, so places the photo
  /// flies between share one.
  final Size? decodeSize;

  bool get _isSigned => url.contains('/object/sign/');

  /// The photo's key in the [store]: its bucket and path. Null for any other
  /// link: a chat photo is private and unsending it deletes it, so no copy of
  /// it may stay on a phone.
  String? get _storeKey => switch (url.split('/object/public/')) {
    [_, final path] => path,
    _ => null,
  };

  static final _client = HttpClient()..autoUncompress = false;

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
    final ImageDecoderCallback decodeForArea = area == null
        ? decode
        : (buffer, {getTargetSize}) => decode(
            buffer,
            getTargetSize: (width, height) {
              final scale = math.max(area.width / width, area.height / height);
              return scale >= 1
                  ? const TargetImageSize()
                  : TargetImageSize(
                      width: (width * scale).ceil(),
                      height: (height * scale).ceil(),
                    );
            },
          );
    final network = NetworkImage(url);
    final completer = switch ((store, _storeKey)) {
      (final store?, final key?) => MultiFrameImageStreamCompleter(
        codec: _loadKept(store, key, decodeForArea),
        scale: 1,
        debugLabel: url,
      ),
      _ => network.loadImage(network, decodeForArea),
    };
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

  /// The photo kept as [key] in [store], or else downloaded and kept there.
  Future<Codec> _loadKept(
    LocalStore store,
    String key,
    ImageDecoderCallback decode,
  ) async {
    if (await store.readFile(key) case final kept?) {
      try {
        return await decode(await ImmutableBuffer.fromUint8List(kept));
      } on Object catch (_) {
        await store.deleteFile(key);
      }
    }
    final bytes = await _download();
    final codec = await decode(await ImmutableBuffer.fromUint8List(bytes));
    unawaited(store.keepFile(key, bytes: bytes));
    return codec;
  }

  /// As [NetworkImage] downloads it, which doesn't give the bytes away.
  Future<Uint8List> _download() async {
    final uri = Uri.base.resolve(url);
    final client = debugNetworkImageHttpClientProvider?.call() ?? _client;
    final response = await (await client.getUrl(uri)).close();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw NetworkImageLoadException(
        statusCode: response.statusCode,
        uri: uri,
      );
    }
    return consolidateHttpClientResponseBytes(response);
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
