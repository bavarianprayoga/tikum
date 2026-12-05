import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Adds the Maps JavaScript API script to the page and waits for it (the
/// app has no web/index.html of its own to hold the tag). A failed load
/// leaves the map blank; the rest of the app still starts.
Future<void> loadGoogleMaps(String key) {
  final done = Completer<void>();
  final script = web.HTMLScriptElement()
    ..src =
        'https://maps.googleapis.com/maps/api/js?key=${Uri.encodeComponent(key)}'
    ..async = true;
  void finish(web.Event _) {
    if (!done.isCompleted) done.complete();
  }

  script.addEventListener('load', finish.toJS);
  script.addEventListener('error', finish.toJS);
  web.document.head!.append(script);
  return done.future.timeout(const Duration(seconds: 10), onTimeout: () {});
}
