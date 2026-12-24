/// Mentions inside message text (chats.md § Mentions).
library;

import 'links.dart';
import 'models/json.dart';

/// Members one message can mention, and places in its text that name them.
const _maxMentions = 20;
const _maxRanges = 50;

/// One "@Name" in a text: the characters [start] to [end] stand for the
/// member [userId], whatever they're called by now.
class MentionRange {
  const MentionRange(this.userId, this.start, this.end);

  factory MentionRange.fromJson(Json json) {
    final start = json['start'] as int;
    return MentionRange(
      json['user_id'] as String,
      start,
      start + (json['length'] as int),
    );
  }

  final String userId;
  final int start, end;

  Json toJson() => {'user_id': userId, 'start': start, 'length': end - start};
}

/// A name goes on after "@Bima" in "@Bimasakti": not a mention of Bima.
final _nameChar = RegExp(r'[A-Za-z0-9_]');

/// Every "@" followed by one of the [names] of a member (by user id) in
/// [text], in order. The longest name goes first across all members, so
/// "@Muhammad Rizki" is Rizki's even when a Muhammad is mentioned too. None
/// inside a web address. At most what one message can carry.
List<MentionRange> findMentions(
  String text,
  Map<String, Iterable<String>> names,
) {
  final taken = [for (final link in findLinks(text)) (link.start, link.end)];
  final found = <MentionRange>[];
  final byLength = [
    for (final MapEntry(key: id, value: names) in names.entries)
      for (final name in names) (id: id, needle: '@${name.trim()}'),
  ]..sort((a, b) => b.needle.length.compareTo(a.needle.length));
  for (final (:id, :needle) in byLength) {
    if (needle == '@') continue;
    for (final match in needle.allMatches(text)) {
      final (start, end) = (match.start, match.end);
      if (end < text.length && _nameChar.hasMatch(text[end])) continue;
      if (taken.any((t) => end > t.$1 && start < t.$2)) continue;
      taken.add((start, end));
      found.add(MentionRange(id, start, end));
    }
  }
  found.sort((a, b) => a.start.compareTo(b.start));
  final members = {for (final m in found) m.userId}.take(_maxMentions).toSet();
  return found
      .where((m) => members.contains(m.userId))
      .take(_maxRanges)
      .toList();
}
