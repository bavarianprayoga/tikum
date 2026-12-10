import 'package:go_router/go_router.dart';

import '../../core/page_transitions.dart';
import '../participants/invite_friends_screen.dart';
import '../participants/manage_participants_screen.dart';
import '../participants/mark_attendance_screen.dart';
import 'edit_session_screen.dart';

/// Host screens of one session (milestone 3), and Participants, which
/// everyone who can see the session opens. Top-level routes, spread into
/// the router's route list next to '/session/:id'.
final List<RouteBase> hostRoutes = [
  // Opens like a sheet, as Create does.
  GoRoute(
    path: '/session/:id/edit',
    pageBuilder: (context, state) => tikumSheetPage(
      context,
      key: state.pageKey,
      child: EditSessionScreen(sessionId: state.pathParameters['id']!),
    ),
  ),
  GoRoute(
    path: '/session/:id/participants',
    builder: (context, state) =>
        ManageParticipantsScreen(sessionId: state.pathParameters['id']!),
  ),
  GoRoute(
    path: '/session/:id/attendance',
    builder: (context, state) =>
        MarkAttendanceScreen(sessionId: state.pathParameters['id']!),
  ),
  GoRoute(
    path: '/session/:id/invite',
    builder: (context, state) =>
        InviteFriendsScreen(sessionId: state.pathParameters['id']!),
  ),
];
