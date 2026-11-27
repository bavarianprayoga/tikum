import 'json.dart';
import 'session.dart';

/// One horizontal list on Home.
class HomeSection {
  const HomeSection({
    required this.key,
    required this.title,
    required this.sessions,
    this.subtitle,
  });

  factory HomeSection.fromJson(Json json) => HomeSection(
    key: json['key'] as String,
    title: json['title'] as String,
    subtitle: json['subtitle'] as String?,
    sessions: asJsonList(json['sessions']).map(Session.fromJson).toList(),
  );

  /// `recommended`, `popular_near_you`, `friends` or `hosts_joined`.
  final String key;
  final String title;
  final String? subtitle;
  final List<Session> sessions;

  Json toJson() => {
    'key': key,
    'title': title,
    'subtitle': subtitle,
    'sessions': sessions.map((s) => s.toJson()).toList(),
  };
}

/// GET /home.
class HomeFeed {
  const HomeFeed({this.happeningNow, this.sections = const []});

  factory HomeFeed.fromJson(Json json) => HomeFeed(
    happeningNow: json['happening_now'] == null
        ? null
        : Session.fromJson(asJson(json['happening_now'])),
    sections: asJsonList(json['sections']).map(HomeSection.fromJson).toList(),
  );

  /// One of my sessions that is ongoing now, if any.
  final Session? happeningNow;
  final List<HomeSection> sections;

  HomeSection? section(String key) {
    for (final s in sections) {
      if (s.key == key) return s;
    }
    return null;
  }

  Json toJson() => {
    'happening_now': happeningNow?.toJson(),
    'sections': sections.map((s) => s.toJson()).toList(),
  };
}
