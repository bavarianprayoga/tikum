import 'friendship.dart';
import 'profile_summary.dart';
import 'session_summary.dart';

/// One friend on the Invite friends and New message screens: an accepted
/// [Friendship] from GET /friends, plus whether the friend already has a
/// pending friend invitation to the session asked about (from GET
/// /sessions/{id}/participants).
class FriendEntry {
  const FriendEntry({
    required this.user,
    this.nextSession,
    this.invited = false,
  });

  factory FriendEntry.fromFriendship(
    Friendship friendship, {
    bool invited = false,
  }) => FriendEntry(
    user: friendship.user,
    nextSession: friendship.nextSession,
    invited: invited,
  );

  final ProfileSummary user;

  /// The friend's soonest upcoming session, if any.
  final SessionSummary? nextSession;

  /// A pending friend invitation to the session asked about exists.
  final bool invited;

  String get id => user.id;

  /// "Morning Run 5K · Sun", "Coffee Cupping · 22 Nov".
  String? get nextSessionLabel {
    final s = nextSession;
    return s == null ? null : nextSessionLabelOf(s);
  }
}
