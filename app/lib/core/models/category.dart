import 'json.dart';

/// Helper text per category slug: example activities, shown in onboarding
/// and on the Discover category cards (reference-data.md § Category rules).
/// App copy: the API sends only `{id, name, slug}`. People's avatar colours
/// follow this order (participant_avatars.dart).
const Map<String, String> categoryActivities = {
  'sports': 'Badminton, futsal, running, hiking',
  'games': 'Video games, board games, chess',
  'automotive': 'Morning rides, touring, car meetups',
  'food_drinks': 'Coffee, dining, food hunting',
  'entertainment': 'Concerts, karaoke, movies, parties',
  'creative_learning': 'Photography, workshops, study groups',
  'others': "Anything that doesn't fit above",
};

/// Row of `categories` (objects.md § Category).
class Category {
  const Category({required this.id, required this.name, required this.slug});

  factory Category.fromJson(Json json) => Category(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    slug: json['slug'] as String,
  );

  /// Stand-in for "no category yet" (a draft). Check [Session.hasCategory].
  static const Category none = Category(id: 0, name: '', slug: '');

  final int id;
  final String name;
  final String slug;

  /// e.g. "Badminton, futsal, running, hiking" ([categoryActivities]), or
  /// null for an unknown slug.
  String? get activities => categoryActivities[slug];

  /// Category photo, used when a session has no cover photo.
  String get imagePath => 'assets/images/categories/$slug.jpg';

  Json toJson() => {'id': id, 'name': name, 'slug': slug};

  @override
  bool operator ==(Object other) => other is Category && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
