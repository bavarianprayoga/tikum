import 'json.dart';

/// Row of `notification_settings` (GET / PUT /me/notification-settings).
class NotificationSetting {
  const NotificationSetting({required this.type, required this.isEnabled});

  factory NotificationSetting.fromJson(Json json) => NotificationSetting(
    type: json['type'] as String,
    isEnabled: json['is_enabled'] as bool? ?? false,
  );

  /// `session_updates`, `reminders`, `messages`, `invitations` or
  /// `recommendations`.
  final String type;
  final bool isEnabled;

  NotificationSetting copyWith({bool? isEnabled}) =>
      NotificationSetting(type: type, isEnabled: isEnabled ?? this.isEnabled);

  Json toJson() => {'type': type, 'is_enabled': isEnabled};

  @override
  bool operator ==(Object other) =>
      other is NotificationSetting &&
      other.type == type &&
      other.isEnabled == isEnabled;

  @override
  int get hashCode => Object.hash(type, isEnabled);
}

/// The value of one toggle, or [fallback] when the row is missing.
bool isNotificationEnabled(
  List<NotificationSetting> settings,
  String type, {
  bool fallback = false,
}) {
  for (final s in settings) {
    if (s.type == type) return s.isEnabled;
  }
  return fallback;
}
