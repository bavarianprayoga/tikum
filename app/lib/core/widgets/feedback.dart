import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'buttons.dart';
import 'icon.dart';

/// Runs [action] unless an earlier call is still running, so a double tap
/// on Join, Approve or Add friend sends one request. Returns false when the
/// tap was ignored.
// ponytail: one app-wide flag (one action at a time); key it per button if
// two actions ever need to run together.
bool _actionRunning = false;

Future<bool> runOnce(Future<void> Function() action) async {
  if (_actionRunning) return false;
  _actionRunning = true;
  try {
    await action();
    return true;
  } finally {
    _actionRunning = false;
  }
}

/// Centred confirm dialog. child = optional summary box or TikumTextField shown
/// above the buttons.
class TikumDialog extends StatelessWidget {
  const TikumDialog({
    super.key,
    required this.title,
    this.body,
    required this.confirmLabel,
    required this.onConfirm,
    this.confirmVariant = TikumButtonVariant.destructive,
    this.cancelLabel = 'Cancel',
    this.onCancel,
    this.child,
    this.tertiaryLabel,
    this.onTertiary,
  });

  final String title, confirmLabel, cancelLabel;
  final String? body, tertiaryLabel;
  final VoidCallback? onConfirm, onCancel, onTertiary;
  final TikumButtonVariant confirmVariant;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final maxWidth = media.size.width - 32;
    final width = maxWidth < 348 ? maxWidth : 348.0;

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: Material(
                color: context.colors.surface,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(title, style: TikumText.title18Bold),
                      if (body != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          body!,
                          style: TikumText.body14.copyWith(
                            color: context.colors.inkMuted,
                          ),
                        ),
                      ],
                      if (child != null) ...[
                        const SizedBox(height: 12),
                        child!,
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TikumButton(
                              label: cancelLabel,
                              variant: TikumButtonVariant.secondary,
                              onPressed:
                                  onCancel ?? () => Navigator.of(context).pop(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TikumButton(
                              label: confirmLabel,
                              variant: confirmVariant,
                              onPressed: onConfirm,
                            ),
                          ),
                        ],
                      ),
                      if (tertiaryLabel != null) ...[
                        const SizedBox(height: 12),
                        Center(
                          child: TikumTextButton(
                            label: tertiaryLabel!,
                            onPressed: onTertiary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// showDialog with barrierColor TikumColors.scrim. onCancel default = Navigator.pop.
Future<T?> showTikumDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showDialog<T>(
    context: context,
    barrierColor: TikumColors.scrim,
    builder: builder,
  );
}

/// Bottom-sheet body: grabber, optional title/subtitle, children
/// (e.g. TikumSheetActionRow), optional Cancel button.
class TikumSheet extends StatelessWidget {
  const TikumSheet({
    super.key,
    this.title,
    this.subtitle,
    required this.children,
    this.showCancel = true,
  });

  final String? title, subtitle;
  final List<Widget> children;
  final bool showCancel;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Material(
      color: context.colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 10, 16, 28 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: context.colors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            if (title != null) ...[
              const SizedBox(height: 4),
              Text(title!, style: TikumText.title18Bold),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: TikumText.body13.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
              ],
            ],
            for (final item in children) ...[const SizedBox(height: 4), item],
            if (showCancel) ...[
              const SizedBox(height: 4),
              TikumButton(
                label: 'Cancel',
                variant: TikumButtonVariant.secondary,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// showModalBottomSheet with barrierColor scrim, transparent background,
/// radius 20 top, isScrollControlled.
Future<T?> showTikumSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: TikumColors.scrim,
    builder: builder,
  );
}

/// 48px row in a sheet: 20px icon + label. tone alert = Alert colour.
class TikumSheetActionRow extends StatelessWidget {
  const TikumSheetActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.tone = TikumTone.neutral,
  });

  final TikumIcons icon;
  final String label;
  final VoidCallback? onTap;
  final TikumTone tone;

  @override
  Widget build(BuildContext context) {
    final color = tone == TikumTone.alert
        ? TikumColors.alert
        : context.colors.ink;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
            child: Row(
              children: [
                TikumIcon(icon, size: 20, color: color),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: TikumText.body15Medium.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Toast as a floating SnackBar (Ink fill, radius 12, 24px side margin,
/// 16px above the bottom / tab bar).
void showTikumToast(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final colors = context.colors;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      // SnackBar content does not inherit the page text colour.
      content: Text(
        message,
        style: TikumText.body14Medium.copyWith(color: colors.onInk),
      ),
      backgroundColor: colors.ink,
      behavior: SnackBarBehavior.floating,
      elevation: 6,
      margin: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      action: actionLabel == null
          ? null
          : SnackBarAction(
              label: actionLabel,
              textColor: colors.accentOnInk,
              onPressed: onAction ?? () {},
            ),
    ),
  );
}

/// A failed action's message inside a sheet, where a toast would hide
/// behind it. Screen readers announce it when it appears.
class TikumErrorLine extends StatelessWidget {
  const TikumErrorLine(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: TikumText.body13.copyWith(color: TikumColors.alert),
      ),
    );
  }
}

class TikumEmptyState extends StatelessWidget {
  const TikumEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.action,
  });

  final TikumIcons icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 48, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            TikumIcon(icon),
            const SizedBox(height: 8),
            Text(title, textAlign: TextAlign.center, style: TikumText.title16),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: TikumText.body14.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class TikumNotice extends StatelessWidget {
  const TikumNotice({
    super.key,
    required this.title,
    this.body,
    this.tone = TikumTone.alert,
    this.icon = TikumIcons.alert,
    this.linkLabel,
    this.onLink,
    this.primaryLabel,
    this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });

  final String title;
  final String? body, linkLabel, primaryLabel, secondaryLabel;
  final TikumTone tone;
  final TikumIcons icon;
  final VoidCallback? onLink, onPrimary, onSecondary;

  @override
  Widget build(BuildContext context) {
    final hasActions = primaryLabel != null || secondaryLabel != null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tone == TikumTone.alert
            ? context.colors.alertSubtle
            : context.colors.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TikumIcon(icon, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TikumText.body14Medium),
                    if (body != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        body!,
                        style: TikumText.body12.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                    ],
                    if (linkLabel != null) ...[
                      const SizedBox(height: 3),
                      Semantics(
                        button: true,
                        child: InkWell(
                          onTap: onLink,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              widthFactor: 1,
                              child: Text(
                                linkLabel!,
                                style: TikumText.body13Medium,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (hasActions) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (secondaryLabel != null)
                  Expanded(
                    child: TikumButton(
                      label: secondaryLabel!,
                      variant: TikumButtonVariant.secondary,
                      size: TikumButtonSize.small,
                      onPressed: onSecondary,
                    ),
                  ),
                if (secondaryLabel != null && primaryLabel != null)
                  const SizedBox(width: 8),
                if (primaryLabel != null)
                  Expanded(
                    child: TikumButton(
                      label: primaryLabel!,
                      size: TikumButtonSize.small,
                      onPressed: onPrimary,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class TikumCallout extends StatelessWidget {
  const TikumCallout({super.key, required this.title, this.body});

  final String title;
  final String? body;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.colors.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TikumText.body15SemiBold),
          if (body != null) ...[
            const SizedBox(height: 3),
            Text(
              body!,
              style: TikumText.body12.copyWith(color: context.colors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bottom action bar (Surface, 1px Border top edge, bottom safe-area aware).
/// Secondary is optional.
class TikumActionBar extends StatelessWidget {
  const TikumActionBar({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    this.primaryVariant = TikumButtonVariant.primary,
    this.secondaryLabel,
    this.onSecondary,
  });

  final String primaryLabel;
  final String? secondaryLabel;
  final VoidCallback? onPrimary, onSecondary;
  final TikumButtonVariant primaryVariant;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).padding.bottom;
    final bottom = inset + 12 > 28 ? inset + 12 : 28.0;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(top: BorderSide(color: context.colors.border)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, bottom),
        child: Row(
          children: [
            if (secondaryLabel != null) ...[
              Expanded(
                child: TikumButton(
                  label: secondaryLabel!,
                  variant: TikumButtonVariant.secondary,
                  onPressed: onSecondary,
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: TikumButton(
                label: primaryLabel,
                variant: primaryVariant,
                onPressed: onPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
