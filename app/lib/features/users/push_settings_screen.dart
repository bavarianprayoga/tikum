import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart'
    show NotificationSetting, isNotificationEnabled;
import '../../core/pending.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/profile_widgets.dart';
import '../../core/widgets/skeleton.dart';

/// "All on", "Off" or "4 of 5 on", for the Push notifications row of
/// Settings.
String pushSummary(List<NotificationSetting> settings) {
  final on = pushNotificationRows
      .where((row) => isNotificationEnabled(settings, row.$1))
      .length;
  if (on == 0) return 'Off';
  if (on == pushNotificationRows.length) return 'All on';
  return '$on of ${pushNotificationRows.length} on';
}

/// Settings > Push notifications ('/settings/push'): one toggle per type
/// (notifications.md § Push). Only for push: the Notifications page always
/// shows everything.
class PushSettingsScreen extends ConsumerStatefulWidget {
  const PushSettingsScreen({super.key});

  @override
  ConsumerState<PushSettingsScreen> createState() => _PushSettingsScreenState();
}

class _PushSettingsScreenState extends ConsumerState<PushSettingsScreen> {
  /// The toggle shows its new value at once.
  Future<void> _set(String type, bool value) async {
    final actions = ref.read(settingsActionsProvider);
    try {
      await ref
          .read(pendingPushSettingsProvider.notifier)
          .hold(
            type,
            value,
            () => actions.updateSettings([
              NotificationSetting(type: type, isEnabled: value),
            ]),
            reload: () async {
              if (mounted) await ref.read(notificationSettingsProvider.future);
            },
          );
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(notificationSettingsProvider);
    // Unknown until loaded: a missing row reads as off, which isn't so.
    final settings = async.value;
    final pending = ref.watch(pendingPushSettingsProvider);
    final Widget? rows;
    if (settings != null) {
      rows = Column(
        children: [
          for (final (type, icon, label, description) in pushNotificationRows)
            TikumSettingsRow(
              key: ValueKey('setting-$type'),
              icon: icon,
              label: label,
              description: description,
              trailing: TikumSettingsTrailing.toggle,
              toggleValue:
                  pending[type] ?? isNotificationEnabled(settings, type),
              onChanged: (v) => _set(type, v),
            ),
        ],
      );
    } else if (async.hasError) {
      rows = TikumSettingsRow(
        icon: TikumIcons.alert,
        label: "Couldn't load these settings",
        description: 'Tap to try again',
        onTap: () => ref.invalidate(notificationSettingsProvider),
      );
    } else {
      rows = null;
    }
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Push notifications'),
      body: SingleChildScrollView(
        padding: TikumInsets.page,
        child: TikumHandoff(
          skeleton: TikumSettingsSkeleton(count: pushNotificationRows.length),
          child: rows,
        ),
      ),
    );
  }
}
