import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show monthLabel;
import '../../core/models/models.dart' show Session;
import '../../core/providers.dart';
import '../../core/theme.dart';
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
        hasContent: ref.watch(userSessionsProvider(key)).hasValue,
        onRefresh: () => ref.refresh(userSessionsProvider(key).future),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: TikumInsets.page,
          children: [
            TikumSegmentedControl(
              segments: [
                attended == null ? 'Attended' : '$attended attended',
                hosted == null ? 'Hosted' : '$hosted hosted',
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
              children: _body(
                ref.watch(userSessionsProvider(key)),
                isMe,
                profile?.firstName,
                onRetry: () => ref.invalidate(userSessionsProvider(key)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Null while the sessions load.
  List<Widget>? _body(
    AsyncValue<List<Session>> async,
    bool isMe,
    String? name, {
    required VoidCallback onRetry,
  }) {
    final sessions = async.value;
    if (sessions == null) {
      if (!async.hasError) return null;
      return [
        TikumLoadError(
          title: "Couldn't load these sessions. Pull down to try again.",
          onRetry: onRetry,
          retrying: async.isLoading,
          centered: false,
        ),
      ];
    }
    if (sessions.isEmpty) {
      final subject = isMe
          ? "You haven't"
          : name == null
          ? "They haven't"
          : "$name hasn't";
      final action = _role == 'hosted' ? 'hosted' : 'attended';
      return [
        TikumEmptyState(
          icon: TikumIcons.sessions,
          title: "$subject $action any sessions yet",
        ),
      ];
    }
    final children = <Widget>[];
    String? month;
    for (final s in sessions) {
      final m = monthLabel(s.startTime);
      if (m != month) {
        month = m;
        children.add(TikumSectionTitle(m));
      } else {
        children.add(const SizedBox(height: TikumSpace.sm));
      }
      children.add(SessionRow(s, withDay: true));
    }
    return children;
  }
}
