import 'json.dart';
import 'profile_summary.dart';

/// One friend in GET /friends (?session_id=): the profile plus a line about
/// their next session and whether they were already invited to the given
/// session.
class FriendEntry {
  const FriendEntry({
    required this.user,
    this.nextSessionLabel,
    this.invited = false,
  });

  /// The JSON is flat: profile fields plus `next_session_label`, `invited`.
  factory FriendEntry.fromJson(Json json) => FriendEntry(
    user: ProfileSummary.fromJson(json),
    nextSessionLabel: json['next_session_label'] as String?,
    invited: json['invited'] as bool? ?? false,
  );

  final ProfileSummary user;

  /// "Hosting Morning Run 5K · Sun", "Going to Coffee Cupping · 22 Nov".
  final String? nextSessionLabel;

  /// A pending friend invitation to the session asked about exists.
  final bool invited;

  String get id => user.id;

  Json toJson() => {
    ...user.toJson(),
    'next_session_label': nextSessionLabel,
    'invited': invited,
  };
}
