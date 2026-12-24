import 'auth_state.dart';

const _authRoutes = {'/login', '/reset-password', '/set-password'};

/// Where the sign-in state sends [uri] (null = stay). A link opened while
/// signed out goes to Login with `?from=`, and signing in continues there
/// instead of Home.
String? authRedirect(AuthState auth, Uri uri) {
  final path = uri.path;
  if (auth is SettingPassword) {
    return path == '/set-password' ? null : '/set-password';
  }
  // A password reset link (tikum://auth-callback) is supabase_flutter's: a
  // valid one signs in ([SettingPassword] above). An expired or used one
  // carries the error, in the fragment or the query.
  if (uri.host == 'auth-callback') {
    if (auth.signedIn) return '/home';
    final error =
        Uri.splitQueryString(uri.fragment)['error_code'] ??
        uri.queryParameters['error_code'];
    return error == 'otp_expired' ? '/reset-password?expired=1' : '/login';
  }
  final onAuthPage = _authRoutes.contains(path);
  final from = onAuthPage
      ? inAppLink(uri.queryParameters['from'])
      // Path and query only: a deep link's uri can carry its scheme and host.
      : (path == '/home' || path == '/onboarding' || path == '/suspended'
            ? null
            : Uri(
                path: path,
                query: uri.hasQuery ? uri.query : null,
              ).toString());
  switch (auth) {
    case SignedOut() || SettingPassword():
      return onAuthPage ? null : _withFrom('/login', from);
    case Suspended():
      return path == '/suspended' ? null : '/suspended';
    case NeedsProfile():
      // Keeps the link (signing up from it, or a new Google account) so
      // onboarding can end there instead of Home.
      return path == '/onboarding' ? null : _withFrom('/onboarding', from);
    case Ready():
      if (path == '/suspended') return '/home';
      return onAuthPage ? from ?? '/home' : null;
  }
}

String _withFrom(String path, String? from) =>
    from == null ? path : '$path?from=${Uri.encodeComponent(from)}';

/// [from] when it is a path inside the app (never another host, never an
/// auth page), else null.
String? inAppLink(String? from) {
  if (from == null || !from.startsWith('/') || from.startsWith('//')) {
    return null;
  }
  final path = Uri.parse(from).path;
  return _authRoutes.contains(path) ? null : from;
}
