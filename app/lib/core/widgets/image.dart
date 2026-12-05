import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Whether [path] is a URL (`http://`, `https://`) rather than an app asset.
bool isNetworkImagePath(String path) =>
    path.startsWith('http://') || path.startsWith('https://');

/// A session cover or profile photo: `Image.network` for a URL from the API
/// (`cover_photo_url`, `photo_url`), `Image.asset` for an asset path (sample
/// data, category images). Without [errorBuilder] a failed image shows the
/// muted surface colour.
Image tikumImage(
  String path, {
  BoxFit? fit,
  double? width,
  double? height,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  final onError = errorBuilder ?? _mutedFallback;
  if (isNetworkImagePath(path)) {
    return Image.network(
      path,
      fit: fit,
      width: width,
      height: height,
      excludeFromSemantics: true,
      errorBuilder: onError,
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
