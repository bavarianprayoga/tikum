import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferencesWithCache, SharedPreferencesWithCacheOptions;
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import 'core/api/api_client.dart';
import 'core/api/tikum_api.dart' show apiTransportProvider, tikumRetry;
import 'core/config.dart';
import 'core/providers.dart'
    show
        displayPrefsKeys,
        displayPrefsProvider,
        textScaleProvider,
        themeModeFor,
        themeProvider;
import 'core/router.dart';
import 'core/theme.dart';
import 'features/auth/auth_gateway.dart';
import 'features/auth/auth_state.dart';

/// Opens the device settings store (theme and text size) before the first
/// frame, so the app starts with the saved choices. A broken store is
/// skipped: the app starts with the defaults and choices aren't saved.
///
/// Sample data only, unless `env.json` sets the API and Supabase
/// (core/config.dart): then sign-in goes through Supabase Auth and the
/// routes in `liveRoutes` to the API.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SharedPreferencesWithCache? prefs;
  try {
    prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: displayPrefsKeys,
      ),
    );
  } on Object catch (_) {
    // No device store: displayPrefsProvider stays null.
  }
  SupabaseAuthGateway? gateway;
  if (Env.live) {
    await Supabase.initialize(
      url: Env.supabaseUrl,
      publishableKey: Env.supabasePublishableKey,
    );
    gateway = SupabaseAuthGateway(Supabase.instance.client.auth);
  }
  runApp(
    ProviderScope(
      retry: tikumRetry,
      overrides: [
        if (prefs != null) displayPrefsProvider.overrideWithValue(prefs),
        if (gateway case final gateway?) ...[
          authProvider.overrideWith(
            () =>
                AuthNotifier(AuthState(signedIn: gateway.hasSession), gateway),
          ),
          apiTransportProvider.overrideWith(
            (ref) => ApiClient(
              apiUrl: Env.apiUrl,
              tokens: gateway,
              onProfileRequired: () =>
                  ref.read(authProvider.notifier).requireOnboarding(),
            ),
          ),
        ],
      ],
      child: const TikumApp(),
    ),
  );
}

class TikumApp extends ConsumerStatefulWidget {
  const TikumApp({super.key});

  @override
  ConsumerState<TikumApp> createState() => _TikumAppState();
}

class _TikumAppState extends ConsumerState<TikumApp> {
  /// Bridges [authProvider] to the router's refreshListenable.
  late final ValueNotifier<AuthState> _auth;
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _auth = ValueNotifier(ref.read(authProvider));
    ref.listenManual<AuthState>(authProvider, (previous, next) {
      _auth.value = next;
    });
    _router = createRouter(auth: _auth);
  }

  @override
  void dispose() {
    _router.dispose();
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Tikum',
      theme: tikumTheme(Brightness.light),
      darkTheme: tikumTheme(),
      themeMode: themeModeFor(ref.watch(themeProvider)),
      routerConfig: _router,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        // No AppBar sets the status bar icons, so they follow the theme here.
        value: Theme.of(context).brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: TikumTextScale(child: child ?? const SizedBox.shrink()),
      ),
    );
  }
}

/// Applies the app-wide text size ([textScaleProvider], Settings > Text
/// size) to everything below it, on top of the phone's own font size
/// setting (so 1.5x on the phone and "Large" in the app gives 1.5 x 1.15).
class TikumTextScale extends ConsumerWidget {
  const TikumTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = ref.watch(textScaleProvider);
    final system = MediaQuery.textScalerOf(context).scale(14) / 14;
    return MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(system * scale)),
      child: child,
    );
  }
}
