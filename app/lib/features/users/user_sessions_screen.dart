import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show monthLabel;
import '../../core/models/models.dart' show Session;
import '../../core/providers.dart';
import '../../core/widgets/pull_to_refresh.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/skeleton.dart';
import '../sessions/my_sessions_screen.dart' show SessionRow;

/// Someone's past sessions ('/user/:id/sessions?tab=attended|hosted'),
/// opened from the attended and hosted counts on a profile, mine included:
/// two tabs over GET /users/{id}/sessions, ticket rows by month, newest
/// first. A row opens the session.
class UserSessionsScreen extends ConsumerStatefulWidget {
  const UserSessionsScreen({super.key, required this.userId, this.tab});

  final String userId;

  /// `attended` (the default) or `hosted`: the count that was tapped.
  final String? tab;

  @override
  ConsumerState<UserSessionsScreen> createState() => _UserSessionsScreenState();
}

class _UserSessionsScreenState extends ConsumerState<UserSessionsScreen> {
  late String _role = widget.tab == 'hosted' ? 'hosted' : 'attended';

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider).value;
    final isMe = me?.id == widget.userId;
    // My counts come from Me, which reloads on resume; the profile cache
    // could still hold older ones.
    final profile = isMe
        ? null
        : ref.watch(userProfileProvider(widget.userId)).value;
    final attended = isMe ? me?.attendedCount : profile?.user.attendedCount;
    final hosted = isMe ? me?.hostedCount : profile?.user.hostedCount;
    final key = (userId: widget.userId, role: _role);
    return Scaffold(
      appBar: TikumPageHeader(
        title: isMe
            ? 'Your sessions'
            : profile == null
            ? 'Sessions'
            : "${profile.firstName}'s sessions",
      ),
      // Pull to refresh (architecture.md § Data freshness).
      body: TikumPullToRefresh(
        onRefresh: () => ref.refresh(userSessionsProvider(key).future),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            TikumSegmentedControl(
              segments: [
                attended == null ? 'Attended' : 'Attended · $attended',
                hosted == null ? 'Hosted' : 'Hosted · $hosted',
              ],
              selectedIndex: _role == 'hosted' ? 1 : 0,
              onChanged: (i) =>
                  setState(() => _role = i == 1 ? 'hosted' : 'attended'),
            ),
            ...tabListChildren(
              tab: _role == 'hosted' ? 1 : 0,
              skeleton: const TikumRowsSkeleton(
                TikumRowKind.ticket,
                title: true,
              ),
              children: _body(ref.watch(userSessionsProvider(key))),
            ),
          ],
        ),
      ),
    );
  }

  /// Null while the sessions load.
  List<Widget>? _body(AsyncValue<List<Session>> async) {
    final sessions = async.value;
    // A failed refresh keeps the old list in `value`: the error wins.
    if (sessions == null || (async.hasError && !async.isLoading)) {
      if (!async.hasError) return null;
      return const [
        TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load these sessions",
        ),
      ];
    }
    if (sessions.isEmpty) {
      return [
        TikumEmptyState(
          icon: TikumIcons.sessions,
          title: _role == 'hosted'
              ? 'No hosted sessions yet'
              : 'No attended sessions yet',
        ),
      ];
    }
    final children = <Widget>[];
    String? month;
    for (final s in sessions) {
      final m = monthLabel(s.startTime);
      if (m != month) {
        month = m;
        children.add(
          Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 8),
            child: TikumSectionTitle(m),
          ),
        );
      }
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SessionRow(s, withDay: true),
        ),
      );
    }
    return children;
  }
}
