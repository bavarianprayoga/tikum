import 'json.dart';

/// Row of `categories`, plus the sample-only display text `activities`.
class Category {
  const Category({
    required this.id,
    required this.name,
    required this.slug,
    this.activities,
  });

  factory Category.fromJson(Json json) => Category(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    slug: json['slug'] as String,
    activities: json['activities'] as String?,
  );

  /// Stand-in for "no category yet" (a draft). Check [Session.hasCategory].
  static const Category none = Category(id: 0, name: '', slug: '');

  final int id;
  final String name;
  final String slug;

  /// e.g. "Badminton, Futsal, Running, Hiking." (sample-only).
  final String? activities;

  /// Category photo, used when a session has no cover photo.
  String get imagePath => 'assets/images/categories/$slug.jpg';

  Json toJson() => {
    'id': id,
    'name': name,
    'slug': slug,
    'activities': activities,
  };

  @override
  bool operator ==(Object other) => other is Category && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
