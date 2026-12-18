import 'package:flutter/services.dart' show HapticFeedback;

/// The app's haptics, one per kind of moment, so each kind feels the same
/// everywhere. Widgets call these instead of [HapticFeedback].
abstract final class TikumHaptics {
  /// Something the user asked for worked: they joined a session, a
  /// hold-to-confirm finished, or they accepted a request.
  static Future<void> success() => HapticFeedback.lightImpact();

  /// A gesture crossed its threshold or a small thing popped in: swipe to
  /// reply or pull to refresh is ready to let go, a reaction chip landed.
  static Future<void> tick() => HapticFeedback.selectionClick();

  /// A long press lifted something up (a message into its focus view).
  static Future<void> lift() => HapticFeedback.mediumImpact();
}
