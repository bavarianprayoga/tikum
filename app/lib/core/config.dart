/// Build-time configuration from `app/env.json`
/// (`flutter run --dart-define-from-file=env.json`, docs/frontend/architecture.md
/// § Configuration).
///
/// Without these values the app runs on the in-memory sample backend only,
/// as in widget tests and the Figma demo.
abstract final class Env {
  /// The API origin without `/v1`, e.g. `http://10.0.2.2:3000`.
  static const apiUrl = String.fromEnvironment('API_URL');

  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');

  /// Safe to ship: the database has RLS everywhere (architecture.md § Configuration).
  static const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  /// Google Maps key for the map on the location picker (screen 6e). Empty:
  /// the static map illustration (sample mode, widget tests).
  static const mapsApiKey = String.fromEnvironment('MAPS_API_KEY');

  static bool get hasMaps => mapsApiKey.isNotEmpty;

  /// The Google Cloud **Web** OAuth client ID, the one Supabase's Google
  /// provider uses, for "Continue with Google". Empty: Google sign-in says
  /// it isn't available.
  static const googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
  );

  /// Address behind Help → Contact us. Empty: the row is hidden.
  static const contactEmail = String.fromEnvironment('CONTACT_EMAIL');

  /// Whether the app signs in with Supabase and sends the routes in
  /// `liveRoutes` to the API. Needs all three values.
  static bool get live =>
      apiUrl.isNotEmpty &&
      supabaseUrl.isNotEmpty &&
      supabasePublishableKey.isNotEmpty;
}
