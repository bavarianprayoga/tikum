import 'dart:async' show unawaited;
import 'dart:io' show Directory;

import 'package:firebase_core/firebase_core.dart' show Firebase;
import 'package:flutter/foundation.dart'
    show PlatformDispatcher, kIsWeb, kReleaseMode;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart'
    show getApplicationCacheDirectory, getApplicationSupportDirectory;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferencesWithCache, SharedPreferencesWithCacheOptions;
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import 'core/api/api_client.dart';
import 'core/api/chat_live.dart';
import 'core/api/media_uploader.dart';
import 'core/api/push.dart';
import 'core/api/sample_backend.dart' show SampleBackend;
import 'core/api/tikum_api.dart'
    show apiTransportProvider, genericErrorMessage, tikumRetry;
import 'core/auth/auth_gateway.dart';
import 'core/auth/auth_state.dart';
import 'core/clock.dart' show tikumClock;
import 'core/config.dart';
import 'core/local_store.dart';
import 'core/maps_loader.dart';
import 'core/providers.dart'
    show
        accentProvider,
        chatRequestsProvider,
        chatsProvider,
        displayPrefsKeys,
        displayPrefsProvider,
        friendListProviders,
        homeFeedProvider,
        localStoreProvider,
        meProvider,
        mySessionsProvider,
        notificationsProvider,
        participantsProvider,
        photoStoreProvider,
        sessionProvider,
        sessionSearchProvider,
        textScaleProvider,
        themeModeFor,
        themeProvider,
        unsentStoreProvider,
        yourTicketsProvider;
import 'core/theme.dart';
import 'core/widgets/feedback.dart' show showTikumBanner;
import 'core/widgets/icon.dart' show TikumIcons;
import 'core/widgets/image.dart' show TikumNetworkImage;
import 'core/widgets/theme_spread.dart';
import 'firebase_options.dart';
import 'router.dart';

/// Opens the device settings store (theme, text size and accent) before
/// the first frame, so the app starts with the saved choices. A broken
/// store is skipped: the app starts with the defaults and choices aren't
/// saved.
///
/// Sample data only, unless `env.json` sets the API and Supabase
/// (core/config.dart): then sign-in goes through Supabase Auth and the
/// routes in `liveRoutes` to the API, and on Android the signed-in user's
/// answers and photos are kept on the device ([LocalStore]).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _logErrors();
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
  // Web: the Maps JavaScript API must be on the page before a GoogleMap.
  if (Env.hasMaps) await loadGoogleMaps(Env.mapsApiKey);
  SupabaseAuthGateway? gateway;
  Directory? storeRoot, photoRoot, unsentRoot;
  var push = false;
  if (Env.live) {
    await Supabase.initialize(
      url: Env.supabaseUrl,
      publishableKey: Env.supabasePublishableKey,
    );
    gateway = SupabaseAuthGateway(Supabase.instance.client.auth);
    if (!kIsWeb) {
      final cache = await getApplicationCacheDirectory();
      storeRoot = Directory('${cache.path}/local_store');
      photoRoot = Directory('${cache.path}/photos');
      // Not in the cache, which Android empties when storage runs low.
      final files = await getApplicationSupportDirectory();
      unsentRoot = Directory('${files.path}/unsent');
    }
    if (pushSupported) {
      try {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
        push = true;
      } on Object catch (_) {
        // No Firebase: the app runs without push.
      }
    }
  } else {
    // The sample data is written around one moment; live mode keeps the
    // device clock (regression test: tikum_api_test.dart, "live mode follows
    // the device clock").
    tikumClock = () => SampleBackend.sampleNow;
  }
  runApp(
    TikumRoot(
      retry: tikumRetry,
      overrides: [
        if (prefs != null) displayPrefsProvider.overrideWithValue(prefs),
        if (gateway case final gateway?) ...[
          authProvider.overrideWith(() => AuthNotifier(null, gateway)),
          apiTransportProvider.overrideWith((ref) {
            final client = ApiClient(
              apiUrl: Env.apiUrl,
              tokens: gateway,
              onProfileRequired: () =>
                  ref.read(authProvider.notifier).requireOnboarding(),
              onSuspended: (until) =>
                  ref.read(authProvider.notifier).suspend(until),
            );
            ref.onDispose(client.closeWhileHidden().dispose);
            return client;
          }),
          chatLiveProvider.overrideWithValue(
            SupabaseChatLive(Supabase.instance.client),
          ),
          mediaUploaderProvider.overrideWith(LiveMediaUploader.new),
          if (push) pushServiceProvider.overrideWith(FcmPushService.new),
          if (storeRoot case final root?) userStore(localStoreProvider, root),
          if (photoRoot case final root?)
            userStore(photoStoreProvider, root, maxBytes: 100 * 1024 * 1024),
          if (unsentRoot case final root?)
            userStore(unsentStoreProvider, root, keeps: true),
        ],
      ],
    ),
  );
}

/// [provider] as the account's store under [root]; signing out deletes
/// everything in it. [keeps] and [maxBytes]: as in [LocalStore].
Override userStore(
  Provider<LocalStore?> provider,
  Directory root, {
  bool keeps = false,
  int? maxBytes,
}) {
  // The last store's writes under way, which deleting the copies waits for.
  var closed = Future<void>.value();
  return provider.overrideWith((ref) {
    final userId = ref.watch(authProvider.select((auth) => auth.userId));
    if (userId == null) {
      unawaited(closed.then((_) => LocalStore.clear(root)));
      return null;
    }
    final store = LocalStore(root, userId, keeps: keeps, maxBytes: maxBytes);
    ref.onDispose(() => closed = store.close());
    return store;
  });
}

/// Logs every error nothing caught, and in a release build shows
/// [TikumBrokenWidget] where a widget failed to build. Nothing is sent
/// anywhere: a crash reporting service would be called from here.
void _logErrors() {
  // Flutter logs only the first error in full. A silent one is expected (a
  // photo that didn't load offline).
  FlutterError.onError = (details) =>
      FlutterError.dumpErrorToConsole(details, forceReport: !details.silent);
  PlatformDispatcher.instance.onError = (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(exception: error, stack: stack, library: 'tikum'),
    );
    return true;
  };
  if (kReleaseMode) ErrorWidget.builder = (_) => const TikumBrokenWidget();
}

/// Stands in for a widget that failed to build, instead of Flutter's grey
/// box. That can be any widget, the app itself included, so it needs nothing
/// above it.
class TikumBrokenWidget extends StatelessWidget {
  const TikumBrokenWidget({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<TikumPalette>();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: colors?.canvas ?? const Color(0xFFFFFFFF),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(TikumSpace.page),
            child: Text(
              genericErrorMessage,
              textAlign: TextAlign.center,
              style: TikumText.body14.copyWith(
                color: colors?.ink ?? const Color(0xFF000000),
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [TikumApp] in a [ProviderScope] that starts again empty once the account
/// it had is gone: after a sign-out, or a reset link of someone else's
/// (architecture.md § Data freshness). A provider that loads again keeps its
/// last value meanwhile, so without it the next account would see the last
/// one's name, chats and sessions until its own answers came, and for good if
/// they failed.
class TikumRoot extends StatefulWidget {
  const TikumRoot({super.key, required this.overrides, this.retry});

  /// The [ProviderScope]'s overrides, for every scope it starts.
  final List<Override> overrides;

  /// [ProviderScope.retry].
  final Duration? Function(int retryCount, Object error)? retry;

  @override
  State<TikumRoot> createState() => _TikumRootState();
}

class _TikumRootState extends State<TikumRoot> {
  /// Counts the accounts that left: each one keys a new [ProviderScope].
  var _left = 0;

  /// The last scope's sign-in state and where its router was.
  AuthState? _auth;
  var _location = '/home';

  @override
  Widget build(BuildContext context) => ProviderScope(
    key: ValueKey(_left),
    retry: widget.retry,
    overrides: [
      ...widget.overrides,
      startingAuthProvider.overrideWithValue(_auth),
    ],
    child: TikumApp(
      initialLocation: _location,
      onAccountLeft: (auth, location) {
        if (!mounted) return;
        setState(() {
          _left++;
          _auth = auth;
          _location = location;
        });
      },
    ),
  );
}

class TikumApp extends ConsumerStatefulWidget {
  const TikumApp({
    super.key,
    this.initialLocation = '/home',
    this.onAccountLeft,
  });

  /// Where the router starts: the last scope's location, so Log in keeps its
  /// `?from=` after a sign-out (a session that ended on its own goes back to
  /// the tab it was on).
  final String initialLocation;

  /// Called after the frame in which the account signed out or gave way to
  /// another, once the scope has caught up with it (push stopped, the device
  /// copies being deleted, the router on its new page), with the sign-in
  /// state and the router's location: [TikumRoot] starts a new scope then.
  final void Function(AuthState auth, String location)? onAccountLeft;

  @override
  ConsumerState<TikumApp> createState() => _TikumAppState();
}

class _TikumAppState extends ConsumerState<TikumApp> {
  /// Bridges [authProvider] to the router's refreshListenable.
  late final ValueNotifier<AuthState> _auth;
  late final GoRouter _router;

  /// Back in the foreground the lists load again (architecture.md § Data
  /// freshness); each refetches when it's next shown. Only after the app was
  /// out of sight: the notification shade and system dialogs resume it too.
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onShow: () {
      if (!ref.read(authProvider).signedIn) return;
      ref.invalidate(homeFeedProvider);
      ref.invalidate(mySessionsProvider);
      ref.invalidate(yourTicketsProvider);
      ref.invalidate(sessionSearchProvider);
      ref.invalidate(chatsProvider);
      ref.invalidate(chatRequestsProvider);
      ref.invalidate(notificationsProvider);
      ref.invalidate(meProvider);
      // Open session pages too: an approval, a cancellation or a host's
      // edit came while away, maybe without a push.
      ref.invalidate(sessionProvider);
      ref.invalidate(participantsProvider);
      for (final list in friendListProviders) {
        ref.invalidate(list);
      }
      // Push gives up when Me or the token's registration fails (offline);
      // try again.
      final push = ref.read(pushServiceProvider);
      if (push != null) _syncPush(push, ref.read(authProvider));
    },
  );

  @override
  void initState() {
    super.initState();
    _lifecycle; // starts listening
    // Listened, so the device copy opens and is deleted with the sign-in
    // state, even while no screen reads it.
    ref.listenManual(localStoreProvider, (_, _) {});
    ref.listenManual(unsentStoreProvider, (_, _) {});
    ref.listenManual(
      photoStoreProvider,
      (_, store) => TikumNetworkImage.store = store,
      fireImmediately: true,
    );
    _auth = ValueNotifier(ref.read(authProvider));
    ref.listenManual<AuthState>(authProvider, (previous, next) {
      _auth.value = next;
      // The link of an account without a profile, or a suspended one, ended
      // that state: Me says so again.
      if (previous is SettingPassword && next is Ready) {
        ref.invalidate(meProvider);
      }
      final onAccountLeft = widget.onAccountLeft;
      if (onAccountLeft != null &&
          previous?.userId != null &&
          next.userId != previous?.userId) {
        WidgetsBinding.instance
          ..addPostFrameCallback(
            (_) => onAccountLeft(
              next,
              _router.routerDelegate.currentConfiguration.uri.toString(),
            ),
          )
          ..scheduleFrame();
      }
    });
    _router = createRouter(
      auth: _auth,
      initialLocation: widget.initialLocation,
    );
    final push = ref.read(pushServiceProvider);
    if (push != null) {
      ref.listenManual<AuthState>(authProvider, (previous, next) {
        _syncPush(push, next);
      });
      // After the first frame, so a tapped push can already navigate.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncPush(push, ref.read(authProvider));
      });
    }
  }

  /// Push runs while signed in with a profile (permission is asked after
  /// onboarding) and stops once signed out.
  void _syncPush(PushService push, AuthState auth) {
    switch (auth) {
      case Ready() || Suspended():
        unawaited(push.start(open: _openPush, show: _showPush));
      case SignedOut() || SettingPassword():
        unawaited(push.stop());
      case NeedsProfile():
    }
  }

  void _openPush(String location) {
    unawaited(_router.push(location));
  }

  /// A push in the foreground: refresh the badge and the lists of its area
  /// (architecture.md § Data freshness), then a banner at the top unless
  /// the user is already on that chat or session.
  void _showPush(PushMessage message) {
    final type = message.data['type'];
    final isMessage = type == 'message';
    final route = pushRoute(message.data);
    // The top-most route, a pushed chat included (currentConfiguration.uri
    // stays on the screen underneath). state throws before the first route.
    final onScreen =
        route != null &&
        _router.routerDelegate.currentConfiguration.isNotEmpty &&
        Uri.parse(route).path == _router.state.matchedLocation;
    // An open chat reads its messages as they come: Me never counts them.
    if (!isMessage || !onScreen) {
      ref.invalidate(notificationsProvider);
      ref.invalidate(meProvider);
    }
    if (isMessage) {
      // The first message of a message request is a `message` push too.
      ref
        ..invalidate(chatsProvider)
        ..invalidate(chatRequestsProvider);
    }
    if (type == 'friend_request' || type == 'friend_accepted') {
      for (final list in friendListProviders) {
        ref.invalidate(list);
      }
    }
    final sessionId = message.data['session_id'];
    if (sessionId is String && sessionId.isNotEmpty) {
      // A session's push (approved, cancelled, changed, a join request):
      // the lists that show it, and its page, which gets no banner while
      // it's open.
      ref
        ..invalidate(homeFeedProvider)
        ..invalidate(mySessionsProvider)
        ..invalidate(yourTicketsProvider)
        ..invalidate(sessionProvider(sessionId))
        ..invalidate(participantsProvider(sessionId));
    }
    if (onScreen) return;
    final overlay = _router.routerDelegate.navigatorKey.currentState?.overlay;
    final lines = [
      message.title,
      message.body,
    ].whereType<String>().where((s) => s.isNotEmpty).toList();
    if (overlay == null || lines.isEmpty) return;
    showTikumBanner(
      overlay,
      title: lines.first,
      body: lines.length > 1 ? lines[1] : null,
      icon: isMessage ? TikumIcons.chat : TikumIcons.bell,
      onTap: route == null ? null : () => _openPush(route),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _router.dispose();
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(accentProvider);
    return TikumThemeSpread(
      builder: (context, spreading) => MaterialApp.router(
        title: 'Tikum',
        // A spreading circle shows the new theme whole; otherwise it fades.
        themeAnimationDuration: spreading
            ? Duration.zero
            : kThemeAnimationDuration,
        theme: tikumTheme(Brightness.light, accent),
        darkTheme: tikumTheme(Brightness.dark, accent),
        themeMode: themeModeFor(ref.watch(themeProvider)),
        routerConfig: _router,
        debugShowCheckedModeBanner: false,
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          // No AppBar sets the status bar icons, so they follow the theme here.
          value: Theme.of(context).brightness == Brightness.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          child: TikumTextScale(
            // Behind the sides of a page in landscape (TikumSideInsets).
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        ),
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
