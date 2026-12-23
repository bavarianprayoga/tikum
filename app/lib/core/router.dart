import 'package:flutter/foundation.dart' show ValueListenable, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tikum/features/sessions/host_routes.dart';

import '../features/auth/auth_state.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/onboarding_screen.dart';
import '../features/auth/reset_password_screen.dart';
import '../features/auth/set_password_screen.dart';
import '../features/auth/suspended_screen.dart';
import '../features/chats/chat_screen.dart';
import '../features/chats/chat_tools_screens.dart';
import '../features/chats/inbox_screen.dart';
import '../features/chats/message_requests_screen.dart';
import '../features/chats/media_viewer_screen.dart';
import '../features/chats/new_message_screen.dart';
import '../features/discover/category_screen.dart';
import '../features/discover/discover_screen.dart';
import '../features/home/home_screen.dart';
import '../features/notifications/notifications_screen.dart';
import '../features/sessions/create_session_screen.dart';
import '../features/sessions/drafts_sheet.dart';
import '../features/sessions/location_screens.dart';
import '../features/sessions/my_sessions_screen.dart';
import '../features/sessions/session_detail_screen.dart';
import '../features/users/add_friends_screen.dart';
import '../features/users/blocked_users_screen.dart';
import '../features/users/change_password_screen.dart';
import '../features/users/edit_profile_screen.dart';
import '../features/users/friends_screen.dart';
import '../features/users/help_screen.dart';
import '../features/users/other_profile_screen.dart';
import '../features/users/profile_screen.dart';
import '../features/users/push_settings_screen.dart';
import '../features/users/settings_screen.dart';
import '../features/users/terms_screen.dart';
import '../features/users/user_friends_screen.dart';
import '../features/users/user_sessions_screen.dart';
import '../features/users/user_widgets.dart' show ProfileRouteExtra;
import 'dev_components_screen.dart';
import 'dev_frames_screen.dart';
import 'format.dart' show greeting;
import 'models/models.dart';
import 'motion.dart';
import 'page_transitions.dart';
import 'providers.dart';
import 'theme.dart' show tikumPageTransitions;
import 'widgets/bars.dart';
import 'widgets/buttons.dart';
import 'widgets/feedback.dart' show TikumEmptyState;
import 'widgets/icon.dart' show TikumIcons;

const _authRoutes = {'/login', '/reset-password', '/set-password'};

/// Where the sign-in state sends [uri] (null = stay). A link opened while
/// signed out (or while the session is restored) goes to Login with
/// `?from=`, and signing in continues there instead of Home.
String? authRedirect(AuthState auth, Uri uri) {
  final path = uri.path;
  if (auth.settingPassword) {
    return path == '/set-password' ? null : '/set-password';
  }
  // A password reset link (tikum://auth-callback) is supabase_flutter's: a
  // valid one signs in (settingPassword above). An expired or used one
  // carries the error, in the fragment or the query.
  if (uri.host == 'auth-callback') {
    if (auth.signedIn) return '/home';
    final error =
        Uri.splitQueryString(uri.fragment)['error_code'] ??
        uri.queryParameters['error_code'];
    return error == 'otp_expired' ? '/reset-password?expired=1' : '/login';
  }
  final onAuthPage = path == '/splash' || _authRoutes.contains(path);
  final from = onAuthPage
      ? inAppLink(uri.queryParameters['from'])
      // Path and query only: a deep link's uri can carry its scheme and host.
      : (path == '/home' || path == '/onboarding' || path == '/suspended'
            ? null
            : Uri(
                path: path,
                query: uri.hasQuery ? uri.query : null,
              ).toString());
  if (auth.initializing) {
    return path == '/splash' ? null : _withFrom('/splash', from);
  }
  if (!auth.signedIn) {
    return _authRoutes.contains(path) ? null : _withFrom('/login', from);
  }
  // The API answered ACCOUNT_SUSPENDED: nothing else until sign-out.
  if (auth.suspendedUntil != null) {
    return path == '/suspended' ? null : '/suspended';
  }
  if (path == '/suspended') return '/home';
  if (auth.needsOnboarding) {
    // Keeps the link (signing up from it, or a new Google account) so
    // onboarding can end there instead of Home.
    return path == '/onboarding' ? null : _withFrom('/onboarding', from);
  }
  return onAuthPage ? from ?? '/home' : null;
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
  return path == '/splash' || _authRoutes.contains(path) ? null : from;
}

const _categoryPrefix = '/discover/category/';

/// Set by [fadeInHomeOnce]; the shell's next page reads and clears it.
var _homeFadesIn = false;

/// Onboarding calls this just before it goes Home: the shell then fades in
/// over [TikumMotion.signature] instead of the usual fade-through.
void fadeInHomeOnce() => _homeFadesIn = true;

/// Builds a new router. A function (not a global) so every test gets a fresh
/// one. [auth] drives the sign-in redirects and refreshes the router when it
/// changes; null = always signed in (no redirects). [initialLocation] is
/// where the last scope's router was, after a sign-out (main.dart).
GoRouter createRouter({
  ValueListenable<AuthState>? auth,
  String initialLocation = '/home',
}) {
  return GoRouter(
    initialLocation: initialLocation,
    refreshListenable: auth,
    redirect: (context, state) {
      final current = auth?.value;
      return current == null ? null : authRedirect(current, state.uri);
    },
    // A link to a page the app doesn't have.
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: TikumEmptyState(
            icon: TikumIcons.alert,
            title: "This link doesn't open anything in Tikum",
            action: TikumButton(
              label: 'Go to Home',
              variant: TikumButtonVariant.secondary,
              size: TikumButtonSize.medium,
              expand: false,
              onPressed: () => context.go('/home'),
            ),
          ),
        ),
      ),
    ),
    routes: [
      StatefulShellRoute(
        navigatorContainerBuilder: (context, navigationShell, children) =>
            _FadeThroughBranches(
              currentIndex: navigationShell.currentIndex,
              children: children,
            ),
        // Arriving from sign-in fades through; from onboarding, one
        // signature-length fade. A launch shows the shell without one.
        pageBuilder: (context, state, navigationShell) {
          final fromOnboarding = _homeFadesIn;
          _homeFadesIn = false;
          return tikumFadeThroughPage(
            context,
            key: state.pageKey,
            duration: fromOnboarding
                ? TikumMotion.signature
                : TikumMotion.fadeThrough,
            child: _AppShell(
              navigationShell: navigationShell,
              location: state.uri.path,
            ),
          );
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/discover',
                builder: (context, state) => const DiscoverScreen(),
                routes: [
                  GoRoute(
                    path: 'category/:slug',
                    builder: (context, state) => CategoryScreen(
                      key: ValueKey(state.pathParameters['slug']),
                      slug: state.pathParameters['slug']!,
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              // The Create tab opens the create entry sheet instead of this
              // branch (see _AppShell); a direct /create link opens the form.
              GoRoute(
                path: '/create',
                redirect: (context, state) => '/create/new',
                builder: (context, state) => const CreateSessionScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/inbox',
                builder: (context, state) => const InboxScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/sessions',
                builder: (context, state) => const MySessionsScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(path: '/splash', builder: (context, state) => const Scaffold()),
      // Sign-in and onboarding screens replace each other with a
      // fade-through.
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) => tikumFadeThroughPage(
          context,
          key: state.pageKey,
          child: const LoginScreen(),
        ),
      ),
      GoRoute(
        path: '/reset-password',
        pageBuilder: (context, state) => tikumFadeThroughPage(
          context,
          key: state.pageKey,
          child: ResetPasswordScreen(
            expired: state.uri.queryParameters['expired'] == '1',
            email: state.uri.queryParameters['email'] ?? '',
          ),
        ),
      ),
      GoRoute(
        path: '/set-password',
        pageBuilder: (context, state) => tikumFadeThroughPage(
          context,
          key: state.pageKey,
          child: const SetPasswordScreen(),
        ),
      ),
      GoRoute(
        path: '/onboarding',
        pageBuilder: (context, state) => tikumFadeThroughPage(
          context,
          key: state.pageKey,
          child: const OnboardingScreen(),
        ),
      ),
      GoRoute(
        path: '/suspended',
        pageBuilder: (context, state) => tikumFadeThroughPage(
          context,
          key: state.pageKey,
          child: const SuspendedScreen(),
        ),
      ),
      GoRoute(
        path: '/session/:id',
        // A link (tikum://app/s/<id>, or the login it led to) opens the
        // session with nothing under it: back then goes Home instead of
        // closing the app. The header's back arrow and the system back both
        // land here through Navigator.maybePop. Over another page nothing is
        // held back, or Android wouldn't preview that page.
        pageBuilder: (context, state) {
          // A page per link: go_router's own key is the same for every
          // session opened with go, so publishing from Host again on such a
          // page turned it into the new session's while Create left on top.
          final key = ValueKey('${state.pageKey.value} ${state.uri}');
          final page = Builder(
            builder: (context) => PopScope(
              canPop: ModalRoute.canPopOf(context) ?? false,
              onPopInvokedWithResult: (didPop, result) {
                if (!didPop) context.go('/home');
              },
              child: SessionDetailScreen.route(
                state.pathParameters['id']!,
                state.extra,
              ),
            ),
          );
          if (state.extra case SessionRouteExtra(heroTag: final tag?)
              when tag.isNotEmpty) {
            final reduced = TikumMotion.reduced(context);
            return CustomTransitionPage<void>(
              key: key,
              child: TikumSideInsets(child: page),
              transitionDuration: TikumMotion.fadeOf(context, TikumMotion.long),
              reverseTransitionDuration: TikumMotion.fadeOf(
                context,
                TikumMotion.medium,
              ),
              transitionsBuilder: (context, animation, secondary, child) =>
                  FadeTransition(
                    opacity: animation.drive(
                      CurveTween(curve: Interval(reduced ? 0 : 150 / 350, 1)),
                    ),
                    child: child,
                  ),
            );
          }
          return MaterialPage<void>(key: key, child: page);
        },
      ),
      // Invite links: tikum://app/s/<id>, from the API's /s/<id> page.
      GoRoute(
        path: '/s/:id',
        redirect: (context, state) => '/session/${state.pathParameters['id']}',
      ),
      GoRoute(
        path: '/notifications',
        // ?tab=friends|system (a tapped friend push opens Friends).
        builder: (context, state) => NotificationsScreen(
          initialTab: switch (state.uri.queryParameters['tab']) {
            'friends' => 1,
            'system' => 2,
            _ => 0,
          },
        ),
      ),
      GoRoute(
        path: '/profile',
        builder: (context, state) => const ProfileScreen(),
      ),
      // Milestone 5: profiles, friends and settings (outside the shell).
      GoRoute(
        path: '/profile/edit',
        builder: (context, state) => const EditProfileScreen(),
      ),
      GoRoute(
        path: '/user/:id',
        builder: (context, state) => OtherProfileScreen(
          key: ValueKey('user-${state.pathParameters['id']}'),
          userId: state.pathParameters['id']!,
          from: switch (state.extra) {
            final ProfileRouteExtra extra => extra,
            _ => null,
          },
        ),
      ),
      GoRoute(
        path: '/user/:id/friends',
        builder: (context, state) =>
            UserFriendsScreen(userId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/user/:id/sessions',
        builder: (context, state) => UserSessionsScreen(
          userId: state.pathParameters['id']!,
          tab: state.uri.queryParameters['tab'],
        ),
      ),
      GoRoute(
        path: '/message-requests',
        builder: (context, state) => const MessageRequestsScreen(),
      ),
      GoRoute(
        path: '/friends',
        builder: (context, state) => const FriendsScreen(),
      ),
      GoRoute(
        path: '/friends/add',
        builder: (context, state) => const AddFriendsScreen(),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: '/settings/password',
        builder: (context, state) => const ChangePasswordScreen(),
      ),
      GoRoute(
        path: '/settings/push',
        builder: (context, state) => const PushSettingsScreen(),
      ),
      GoRoute(
        path: '/settings/blocked',
        builder: (context, state) => const BlockedUsersScreen(),
      ),
      // Not in Figma: built from the existing system.
      GoRoute(
        path: '/settings/help',
        builder: (context, state) => const HelpScreen(),
      ),
      GoRoute(
        path: '/settings/terms',
        builder: (context, state) => const TermsScreen(),
      ),
      GoRoute(
        path: '/settings/home-area',
        builder: (context, state) => const HomeAreaMapScreen(),
      ),
      GoRoute(
        path: '/create/new',
        pageBuilder: (context, state) {
          final params = state.uri.queryParameters;
          return tikumSheetPage(
            context,
            key: state.pageKey,
            child: CreateSessionScreen(
              key: ValueKey(state.uri.toString()),
              draftId: params['draft'],
              hostAgainId: params['hostAgain'],
            ),
          );
        },
      ),
      GoRoute(
        path: '/create/location',
        builder: (context, state) =>
            LocationMapScreen(initial: state.extra as PickedLocation?),
      ),
      GoRoute(
        path: '/create/location/search',
        pageBuilder: (context, state) => tikumGrowPage(
          context,
          key: state.pageKey,
          child: const LocationSearchScreen(),
        ),
      ),
      GoRoute(
        path: '/create/location/details',
        builder: (context, state) =>
            LocationDetailsScreen(initial: state.extra! as PickedLocation),
      ),
      ...hostRoutes,
      // Chat screens (milestone 4), outside the shell like session details.
      GoRoute(
        path: '/chat/:id',
        builder: (context, state) => ChatScreen(
          key: ValueKey('chat-${state.pathParameters['id']}'),
          chatId: state.pathParameters['id']!,
        ),
      ),
      GoRoute(
        path: '/chat/:id/search',
        pageBuilder: (context, state) => tikumGrowPage(
          context,
          key: state.pageKey,
          overlay: true,
          child: ChatSearchScreen(chatId: state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/chat/:id/media',
        builder: (context, state) =>
            ChatMediaScreen(chatId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/chat/:id/members/add',
        builder: (context, state) =>
            NewGroupScreen(chatId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/chat/:id/media/:messageId/:index',
        pageBuilder: (context, state) => mediaViewerPage(
          context,
          key: state.pageKey,
          child: MediaViewerScreen(
            chatId: state.pathParameters['id']!,
            messageId: state.pathParameters['messageId']!,
            index: int.tryParse(state.pathParameters['index'] ?? '') ?? 0,
          ),
        ),
      ),
      GoRoute(
        path: '/new-message',
        builder: (context, state) => const NewMessageScreen(),
      ),
      GoRoute(
        path: '/new-message/group',
        builder: (context, state) => const NewGroupScreen(),
      ),
      if (kDebugMode) ...[
        GoRoute(
          path: '/dev/components',
          builder: (context, state) => const DevComponentsScreen(),
        ),
        GoRoute(
          path: '/dev/frames',
          builder: (context, state) => const DevFramesScreen(),
        ),
      ],
    ],
  );
}

/// Top bar + tab bar around the five tab screens.
class _AppShell extends ConsumerStatefulWidget {
  const _AppShell({required this.navigationShell, required this.location});

  final StatefulNavigationShell navigationShell;

  /// Current path, e.g. "/discover/category/sports".
  final String location;

  @override
  ConsumerState<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<_AppShell> {
  /// The Create tab's drafts are loading: its "+" shows a spinner.
  var _openingCreate = false;

  String? get _categorySlug {
    final location = widget.location;
    if (!location.startsWith(_categoryPrefix)) return null;
    final slug = location.substring(_categoryPrefix.length).split('/').first;
    return slug.isEmpty ? null : slug;
  }

  String _categoryName(String slug) {
    final categories = ref.watch(categoriesProvider);
    if (categories.hasValue) {
      for (final c in categories.requireValue) {
        if (c.slug == slug) return c.name;
      }
    }
    return slug;
  }

  void _createOpened() {
    if (mounted && _openingCreate) setState(() => _openingCreate = false);
  }

  Future<void> _openCreate() async {
    // showCreateEntry's runOnce already stops a second sheet; this only
    // keeps a second tap from clearing the first tap's spinner.
    if (_openingCreate) return;
    setState(() => _openingCreate = true);
    try {
      await showCreateEntry(context, ref, onLoaded: _createOpened);
    } finally {
      _createOpened();
    }
  }

  @override
  Widget build(BuildContext context) {
    final navigationShell = widget.navigationShell;
    final index = navigationShell.currentIndex;
    final meAsync = ref.watch(meProvider);
    final Me? me = meAsync.hasValue ? meAsync.requireValue : null;
    final slug = index == 1 ? _categorySlug : null;
    final theme = Theme.of(context);

    final String title = switch (index) {
      0 => me == null ? 'Home' : greeting(me.firstName),
      1 => slug == null ? 'Discover' : _categoryName(slug),
      2 => 'Create',
      3 => 'Social',
      _ => 'Sessions',
    };

    return Scaffold(
      appBar: TikumTopBar(
        title: title,
        unreadCount: me?.unreadNotificationCount ?? 0,
        initials: me?.initials ?? '',
        photoUrl: me?.photoUrl,
        // Only Home has Notifications and Profile (app-structure.md).
        onNotifications: index == 0
            ? () => context.push('/notifications')
            : null,
        onProfile: index == 0 ? () => context.push('/profile') : null,
        onBack: slug == null ? null : () => context.go('/discover'),
        // No Past pill when there is nothing before today.
        onPast: index == 4 && ref.watch(hasPastSessionsProvider)
            ? () => ref.read(showPastProvider.notifier).toggle()
            : null,
        pastSelected: index == 4 && ref.watch(showPastProvider),
      ),
      // A category doesn't follow a held back gesture (predictive back):
      // its route stays current in the Discover branch under another tab
      // or a full-screen route, and Flutter's predictive back transition
      // only checks its own navigator, so it took the gesture from the
      // screen in view. The same Fade Forwards motion plays on release.
      body: Theme(
        data: theme.copyWith(
          pageTransitionsTheme: tikumPageTransitions(
            theme.scaffoldBackgroundColor,
            inShell: true,
          ),
        ),
        child: navigationShell,
      ),
      bottomNavigationBar: TikumTabBar(
        currentIndex: index,
        // Me's badge counts (objects.md § Me), loaded again on resume, on a
        // push and after reading (me.md § GET /me).
        homeCount: me?.unreadNotificationCount ?? 0,
        socialCount: me?.socialBadgeCount ?? 0,
        createBusy: _openingCreate,
        onTap: (i) {
          if (i == 2) {
            _openCreate();
            return;
          }
          navigationShell.goBranch(i, initialLocation: i == index);
        },
      ),
    );
  }
}

/// The tab branches stacked, the current one on top: switching fades the
/// old branch out (90 ms) and then fades and scales the new one in, so it
/// reads as one fade-through. Each branch keeps its state (scroll, pushed
/// routes). Only the current branch takes taps and the focus (a hidden
/// search field would bring up the keyboard), is read by screen readers and
/// runs tickers; a branch that has finished fading out goes offstage, as
/// with go_router's indexed stack.
class _FadeThroughBranches extends StatefulWidget {
  const _FadeThroughBranches({
    required this.currentIndex,
    required this.children,
  });

  final int currentIndex;
  final List<Widget> children;

  @override
  State<_FadeThroughBranches> createState() => _FadeThroughBranchesState();
}

class _FadeThroughBranchesState extends State<_FadeThroughBranches> {
  /// Branches that are no longer current but are still fading out.
  final _leaving = <int>{};
  var _reduced = false;

  @override
  void didUpdateWidget(_FadeThroughBranches oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex) {
      _leaving.remove(widget.currentIndex);
      // Reduced motion: the old branch disappears at once.
      if (!_reduced) _leaving.add(oldWidget.currentIndex);
    }
  }

  void _fadeEnded(int index) {
    if (index == widget.currentIndex || !_leaving.contains(index)) return;
    setState(() => _leaving.remove(index));
  }

  @override
  Widget build(BuildContext context) {
    _reduced = TikumMotion.reduced(context);
    if (_reduced) _leaving.clear();
    final fadeIn = TikumMotion.of(context, TikumMotion.long);
    final fadeOut = TikumMotion.of(context, TikumMotion.tabFadeOut);
    final scale = TikumMotion.of(context, TikumMotion.long);

    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          _branch(i, fadeIn: fadeIn, fadeOut: fadeOut, scale: scale),
      ],
    );
  }

  Widget _branch(
    int i, {
    required Duration fadeIn,
    required Duration fadeOut,
    required Duration scale,
  }) {
    final active = i == widget.currentIndex;
    return IgnorePointer(
      key: ValueKey('shell-branch-$i'),
      ignoring: !active,
      child: ExcludeSemantics(
        excluding: !active,
        child: Offstage(
          offstage: !active && !_leaving.contains(i),
          child: AnimatedOpacity(
            opacity: active ? 1 : 0,
            // The new branch waits for the old one to fade out first.
            duration: active ? fadeIn : fadeOut,
            curve: active ? const Interval(0.3, 1.0) : Curves.linear,
            onEnd: () => _fadeEnded(i),
            child: AnimatedScale(
              scale: active ? 1 : 0.98,
              duration: scale,
              curve: TikumMotion.enter,
              child: ExcludeFocus(
                excluding: !active,
                child: TickerMode(enabled: active, child: widget.children[i]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
