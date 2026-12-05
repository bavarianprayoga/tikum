// Loads the Google Maps JavaScript API on web; nothing elsewhere (Android
// reads its key from the manifest).
export 'maps_loader_stub.dart'
    if (dart.library.js_interop) 'maps_loader_web.dart';
