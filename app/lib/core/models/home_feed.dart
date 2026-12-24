import 'area.dart' show District;
import 'json.dart';
import 'session.dart';

/// One horizontal list on Home: `{key, items}` from GET /home. Titles and
/// subtitles are app copy keyed by [key] (sessions.md § GET /home).
class HomeSection {
  const HomeSection({required this.key, required this.sessions});

  factory HomeSection.fromJson(Json json) => HomeSection(
    key: json['key'] as String,
    sessions: asJsonList(json['items']).map(Session.fromJson).toList(),
  );

  /// `recommended`, `popular_nearby`, `friends` or `hosts_joined`.
  final String key;
  final List<Session> sessions;

  /// "Recommended for you", "Popular near you", "Friends' sessions",
  /// "From hosts of sessions you've joined".
  String get title => switch (key) {
    'recommended' => 'Recommended for you',
    'popular_nearby' => 'Popular near you',
    'friends' => "Friends' sessions",
    'hosts_joined' => "From hosts of sessions you've joined",
    _ => 'Sessions',
  };

  /// For `popular_nearby` measured from the caller's home district
  /// ([HomeFeed.nearDistrict]): "Sessions near Pondok Aren". Null otherwise.
  String? subtitle(District? near) => key == 'popular_nearby' && near != null
      ? 'Sessions near ${near.name}'
      : null;

  Json toJson() => {
    'key': key,
    'items': sessions.map((s) => s.toJson()).toList(),
  };
}

/// GET /home.
class HomeFeed {
  const HomeFeed({
    this.happeningNow,
    this.nearDistrict,
    this.sections = const [],
  });

  factory HomeFeed.fromJson(Json json) => HomeFeed(
    happeningNow: json['happening_now'] == null
        ? null
        : Session.fromJson(asJson(json['happening_now'])),
    nearDistrict: json['near_district'] == null
        ? null
        : District.fromJson(asJson(json['near_district'])),
    sections: asJsonList(json['sections']).map(HomeSection.fromJson).toList(),
  );

  /// One of my sessions that is ongoing now, if any.
  final Session? happeningNow;

  /// The home district the distances start from; null when they start from
  /// the device, or from nowhere.
  final District? nearDistrict;
  final List<HomeSection> sections;

  HomeSection? section(String key) {
    for (final s in sections) {
      if (s.key == key) return s;
    }
    return null;
  }

  Json toJson() => {
    'happening_now': happeningNow?.toJson(),
    'near_district': nearDistrict?.toJson(),
    'sections': sections.map((s) => s.toJson()).toList(),
  };
}
