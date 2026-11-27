import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/chats/inbox_screen.dart';
import '../features/discover/discover_screen.dart';
import '../features/home/home_screen.dart';
import '../features/notifications/notifications_screen.dart';
import '../features/sessions/create_session_screen.dart';
import '../features/sessions/my_sessions_screen.dart';
import '../features/users/profile_screen.dart';
import 'dev_components_screen.dart';
import 'widgets/bars.dart';

const _tabTitles = ['Home', 'Discover', 'Create', 'Inbox', 'Sessions'];

/// Builds a new router. A function (not a global) so every test gets a fresh one.
GoRouter createRouter() {
  return GoRouter(
    initialLocation: '/home',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            _AppShell(navigationShell: navigationShell),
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
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/create',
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
      GoRoute(
        path: '/notifications',
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: '/profile',
        builder: (context, state) => const ProfileScreen(),
      ),
      if (kDebugMode)
        GoRoute(
          path: '/dev/components',
          builder: (context, state) => const DevComponentsScreen(),
        ),
    ],
  );
}

/// Top bar + tab bar around the five tab screens.
class _AppShell extends StatelessWidget {
  const _AppShell({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final index = navigationShell.currentIndex;
    return Scaffold(
      appBar: TikumTopBar(
        title: _tabTitles[index],
        unread: true,
        initials: 'AW',
        onNotifications: () => context.push('/notifications'),
        onProfile: () => context.push('/profile'),
      ),
      body: navigationShell,
      bottomNavigationBar: TikumTabBar(
        currentIndex: index,
        onTap: (i) => navigationShell.goBranch(i, initialLocation: i == index),
      ),
    );
  }
}
