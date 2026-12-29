import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show dayTimeLabel;
import '../../core/models/models.dart' show Session;
import '../../core/theme.dart';

/// Avatar fills for people lists (participants, attendance, friends). Same
/// palette and hash as the session details participants strip, so a person
/// keeps one colour across screens.
final List<Color> _palette = [
  for (final slug in const [
    'sports',
    'games',
    'automotive',
    'food_drinks',
    'entertainment',
    'creative_learning',
    'others',
  ])
    TikumColors.category(slug),
  TikumColors.violet,
];

/// Colour of the current user's own avatar.
final Color selfAvatarColor = TikumColors.category('creative_learning');

Color avatarColorFor(String userId) {
  var hash = 0;
  for (final unit in userId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return _palette[hash % _palette.length];
}

/// Under the title of Who's going, Attendance and Invite friends:
/// "Coffee Cupping · Sat 22 Nov, 10:00".
String? sessionSubtitle(Session? s) =>
    s == null ? null : '${s.name} · ${dayTimeLabel(s.startTime)}';
