import 'dart:async' show Timer, unawaited;

import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import '../theme.dart';
import 'buttons.dart';
import 'icon.dart';
import 'illustration.dart';

/// Runs [action] unless an earlier call with the same [key] is still
/// running, so a double tap on Join, Approve or Add friend sends one request.
/// Returns false when the tap was ignored. Without a [key] all calls share
/// one flag; give one (the action and the row's id) where two rows may work
/// at the same time.
Future<bool> runOnce(Future<void> Function() action, {Object? key}) async {
  if (!_running.add(key)) return false;
  try {
    await action();
    return true;
  } finally {
    _running.remove(key);
  }
}

final Set<Object?> _running = {};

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
    this.confirmBusy = false,
    this.holdLabel,
  });

  /// Set when one tap isn't enough (deleting the account): the confirm
  /// button says this and has to be held ([TikumHoldButton]).
  final String? holdLabel;

  final String title, confirmLabel, cancelLabel;
  final String? body, tertiaryLabel;
  final VoidCallback? onConfirm, onCancel, onTertiary;
  final TikumButtonVariant confirmVariant;
  final Widget? child;

  /// Shows the confirm action running ([TikumButton.busy]).
  final bool confirmBusy;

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
                      // Read out as the dialog opens.
                      Semantics(
                        container: true,
                        namesRoute: true,
                        header: true,
                        child: Text(title, style: TikumText.title18Bold),
                      ),
                      if (body != null) ...[
                        const SizedBox(height: TikumSpace.sm),
                        Text(
                          body!,
                          style: TikumText.body14.copyWith(
                            color: context.colors.inkMuted,
                          ),
                        ),
                      ],
                      if (child != null) ...[
                        const SizedBox(height: TikumSpace.sm),
                        child!,
                      ],
                      const SizedBox(height: TikumSpace.lg),
                      LayoutBuilder(builder: _buttons),
                      if (tertiaryLabel != null) ...[
                        const SizedBox(height: TikumSpace.sm),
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

  /// Cancel and confirm side by side (cancel left) while each label fits
  /// its button on one line; with text too large for that, one above the
  /// other at full width, confirm on top (architecture.md § Buttons).
  Widget _buttons(BuildContext context, BoxConstraints box) {
    const gap = 12.0;
    final cancelShare = holdLabel == null ? 1 / 2 : 5 / 12;
    final cancelWidth = (box.maxWidth - gap) * cancelShare;
    final confirmWidth = box.maxWidth - gap - cancelWidth;
    final sideBySide =
        TikumButton.labelFits(context, cancelLabel, cancelWidth) &&
        TikumButton.labelFits(context, holdLabel ?? confirmLabel, confirmWidth);

    final cancel = TikumButton(
      label: cancelLabel,
      variant: TikumButtonVariant.secondary,
      onPressed: onCancel ?? () => Navigator.of(context).pop(),
    );
    final confirm = switch (holdLabel) {
      final label? => TikumHoldButton(
        label: label,
        semanticLabel: confirmLabel,
        hint: 'Keep holding',
        onConfirmed: onConfirm ?? () {},
      ),
      null => TikumButton(
        label: confirmLabel,
        variant: confirmVariant,
        onPressed: onConfirm,
        busy: confirmBusy,
      ),
    };
    if (!sideBySide) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: [confirm, cancel],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: holdLabel == null ? 1 : 5, child: cancel),
        const SizedBox(width: gap),
        Expanded(flex: holdLabel == null ? 1 : 7, child: confirm),
      ],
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

/// The fixed grabber above a sheet's scrolling content.
class TikumSheetHandle extends StatelessWidget {
  const TikumSheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 36,
      height: TikumSpace.xs,
      decoration: BoxDecoration(
        color: context.colors.borderStrong,
        borderRadius: BorderRadius.circular(2),
      ),
    ),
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
    return Material(
      color: context.colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: TikumInsets.page.copyWith(
          bottom: TikumInsets.bottomGutter(context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TikumSheetHandle(),
            // Scrolls when it's taller than the sheet may be: in landscape
            // or with large text.
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (title != null) ...[
                      const SizedBox(height: TikumSpace.sm),
                      Semantics(
                        header: true,
                        child: Text(title!, style: TikumText.title18Bold),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: TikumSpace.xs),
                        Text(
                          subtitle!,
                          style: TikumText.body13.copyWith(
                            color: context.colors.inkMuted,
                          ),
                        ),
                      ],
                    ],
                    for (final item in children) ...[
                      const SizedBox(height: TikumSpace.sm),
                      item,
                    ],
                    if (showCancel) ...[
                      const SizedBox(height: TikumSpace.sm),
                      TikumButton(
                        label: 'Cancel',
                        variant: TikumButtonVariant.secondary,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// showModalBottomSheet with barrierColor scrim, transparent background,
/// radius 20 top, isScrollControlled. With [overShell] it opens over the
/// whole app, the tab's top bar and tab bar included, and limits its own
/// height.
Future<T?> showTikumSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool overShell = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: overShell,
    isScrollControlled: true,
    // Clear of a camera cutout at the side; the scrim reaches the edges.
    useSafeArea: true,
    isDismissible: true,
    enableDrag: true,
    showDragHandle: false, // Each body draws its own TikumSheetHandle.
    // Keep a tappable strip of scrim even for a tall form.
    constraints: BoxConstraints(
      maxHeight: overShell
          ? double.infinity
          : MediaQuery.sizeOf(context).height * .9,
    ),
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: TikumColors.scrim,
    builder: builder,
  );
}

/// 48px row in a sheet: 20px icon + label. tone alert = alertText.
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
        ? context.colors.alertText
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
/// 16px above the bottom / tab bar). It hides by itself after 4 s, with an
/// action too. With a screen reader on, one with an action stays until it's
/// used or dismissed, or the page or the app is left ([_closeOnLeaving]).
/// Completes with why it closed: [SnackBarClosedReason.action] once the
/// action was tapped.
Future<SnackBarClosedReason> showTikumToast(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  VoidCallback? onVisible,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final colors = context.colors;
  final stays =
      actionLabel != null && MediaQuery.accessibleNavigationOf(context);
  messenger.hideCurrentSnackBar();
  final closed = messenger
      .showSnackBar(
        SnackBar(
          // A SnackBar with an action stays until tapped by default.
          persist: stays,
          onVisible: onVisible,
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
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          action: actionLabel == null
              ? null
              : SnackBarAction(
                  label: actionLabel,
                  textColor: colors.accentOnInk,
                  onPressed: onAction ?? () {},
                ),
        ),
      )
      .closed;
  if (stays) _closeOnLeaving(messenger, closed, ModalRoute.of(context));
  return closed;
}

/// Waits for the keyboard to go down after the dialog it was open for has
/// closed: a toast before that starts in the middle of the page and comes
/// down with it. A second at most, in case another field has the focus.
Future<void> keyboardDown(BuildContext context) async {
  final view = View.of(context);
  final waited = Stopwatch()..start();
  while (view.viewInsets.bottom > 0 && waited.elapsed.inSeconds < 1) {
    await WidgetsBinding.instance.endOfFrame;
  }
}

/// Shows a toast once the page on top of [navigator] has made way for the
/// next one: call it right before going there. Before that it would show on
/// both pages, leave with the old one and come back.
Future<void> toastAfterLeaving(NavigatorState navigator, String message) async {
  // Asks about the page on top first; answering true pops nothing.
  Route<Object?>? page;
  navigator.popUntil((route) {
    page = route;
    return true;
  });
  if (page case TransitionRoute<Object?>(:final completed)) await completed;
  if (navigator.mounted) showTikumToast(navigator.context, message);
}

/// A toast that stays until it's answered closes once its [page] or the app
/// is left. An unsent message or a declined request goes to the API only
/// when its Undo closes, so it must not wait for an answer that never comes,
/// and Undo must not outlive the page that can still do it.
void _closeOnLeaving(
  ScaffoldMessengerState messenger,
  Future<SnackBarClosedReason> closed,
  ModalRoute<Object?>? page,
) {
  var open = true;
  void close() {
    if (open && messenger.mounted) messenger.hideCurrentSnackBar();
  }

  final lifecycle = AppLifecycleListener(onHide: close);
  page?.completed.whenComplete(close);
  closed.whenComplete(() {
    open = false;
    lifecycle.dispose();
  });
}

/// The banner on screen, replaced by the next one.
OverlayEntry? _banner;

/// Heads-up banner for a push that arrives in the foreground: drops in
/// under the status bar over everything (dialogs and sheets included), so
/// it never covers the chat composer. Ink fill like the toast, an accent
/// disc with [icon], [title] on one line and [body] on up to two. Tap opens
/// it ([onTap]), a swipe up dismisses it, and it hides by itself after 4 s
/// (10 s with a screen reader on). A new banner replaces the current one.
void showTikumBanner(
  OverlayState overlay, {
  required String title,
  String? body,
  TikumIcons icon = TikumIcons.bell,
  VoidCallback? onTap,
}) {
  if (_banner case final old? when old.mounted) old.remove();
  late final OverlayEntry entry;
  void close() {
    if (entry.mounted) entry.remove();
    if (_banner == entry) _banner = null;
  }

  entry = OverlayEntry(
    builder: (_) => _TikumBanner(
      title: title,
      body: body,
      icon: icon,
      onTap: onTap,
      onClosed: close,
    ),
  );
  _banner = entry;
  overlay.insert(entry);
}

class _TikumBanner extends StatefulWidget {
  const _TikumBanner({
    required this.title,
    required this.body,
    required this.icon,
    required this.onTap,
    required this.onClosed,
  });

  final String title;
  final String? body;
  final TikumIcons icon;
  final VoidCallback? onTap;
  final VoidCallback onClosed;

  @override
  State<_TikumBanner> createState() => _TikumBannerState();
}

class _TikumBannerState extends State<_TikumBanner>
    with SingleTickerProviderStateMixin {
  // Exit faster than enter; ease-out in, ease-in out.
  late final _motion = AnimationController(vsync: this);
  late final _curve = CurvedAnimation(
    parent: _motion,
    curve: Curves.easeOutQuart,
    // Flipped, because a reverse curve runs from 1 to 0.
    reverseCurve: Curves.easeInCubic.flipped,
  );
  late final _slide = Tween(
    begin: const Offset(0, -1.4),
    end: Offset.zero,
  ).animate(_curve);
  Timer? _timer;
  bool _closing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion
      ..duration = TikumMotion.of(context, TikumMotion.long)
      ..reverseDuration = TikumMotion.exitOf(context, TikumMotion.long);
    if (_timer != null) return;
    _motion.forward();
    _timer = Timer(
      MediaQuery.accessibleNavigationOf(context)
          ? const Duration(seconds: 10)
          : const Duration(seconds: 4),
      _hide,
    );
  }

  Future<void> _hide() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    await _motion.reverse();
    // Replaced or swiped away meanwhile: already closed.
    if (mounted) widget.onClosed();
  }

  void _open() {
    if (_closing) return;
    widget.onTap?.call();
    unawaited(_hide());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _curve.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final body = widget.body;
    final card = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x59000000), // black 35%
            offset: Offset(0, 8),
            blurRadius: 24,
          ),
        ],
      ),
      child: Material(
        color: colors.ink,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _open,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    // On the ink banner, like the toast action.
                    decoration: BoxDecoration(
                      color: colors.accentOnInk,
                      shape: BoxShape.circle,
                    ),
                    child: TikumIcon(widget.icon, size: 20, color: colors.ink),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TikumText.body14SemiBold.copyWith(
                            color: colors.onInk,
                          ),
                        ),
                        if (body != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            // Tinted from the text colour, not a grey.
                            style: TikumText.body13.copyWith(
                              color: colors.onInk.withValues(alpha: 0.72),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final insets = MediaQuery.paddingOf(context);
    return Positioned(
      top: insets.top + TikumSpace.sm,
      left: insets.left + TikumSpace.page,
      right: insets.right + TikumSpace.page,
      child: Semantics(
        container: true,
        liveRegion: true,
        button: widget.onTap != null,
        // The swipe for screen readers.
        onDismiss: _hide,
        child: Dismissible(
          key: const ValueKey('tikum-banner'),
          direction: DismissDirection.up,
          resizeDuration: null,
          onDismissed: (_) {
            _closing = true;
            widget.onClosed();
          },
          child: FadeTransition(
            opacity: _curve,
            child: reduceMotion
                ? card
                : SlideTransition(position: _slide, child: card),
          ),
        ),
      ),
    );
  }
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
        style: TikumText.body13.copyWith(color: context.colors.alertText),
      ),
    );
  }
}

/// What a screen shows without content: an icon, or the [illustration] when
/// there is one and the window is tall enough for it, above the texts.
class TikumEmptyState extends StatelessWidget {
  const TikumEmptyState({
    super.key,
    required this.icon,
    this.illustration,
    required this.title,
    this.body,
    this.action,
  });

  final TikumIcons icon;
  final TikumIllustration? illustration;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    // A phone in landscape has no room for the illustration.
    final illustration = MediaQuery.sizeOf(context).height < 600
        ? null
        : this.illustration;
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          TikumSpace.page,
          TikumSpace.xxxl,
          TikumSpace.page,
          TikumSpace.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (illustration == null) ...[
              TikumIcon(icon),
              const SizedBox(height: TikumSpace.sm),
            ] else ...[
              TikumIllustrationView(illustration),
              const SizedBox(height: TikumSpace.lg),
            ],
            Text(title, textAlign: TextAlign.center, style: TikumText.title16),
            if (body != null) ...[
              const SizedBox(height: TikumSpace.sm),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: TikumText.body14.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: TikumSpace.lg),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// A page or list that couldn't load: what failed and Try again, centred in
/// the space it gets and scrolling when that is too short. [retrying] while
/// the new attempt runs. In a list or a sliver, pass `centered: false`.
class TikumLoadError extends StatelessWidget {
  const TikumLoadError({
    super.key,
    required this.title,
    this.body,
    required this.onRetry,
    this.retrying = false,
    this.centered = true,
  });

  final String title;
  final String? body;
  final VoidCallback onRetry;
  final bool retrying;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final content = TikumEmptyState(
      icon: TikumIcons.alert,
      title: title,
      body: body,
      action: TikumButton(
        label: 'Try again',
        variant: TikumButtonVariant.secondary,
        size: TikumButtonSize.medium,
        expand: false,
        busy: retrying,
        onPressed: onRetry,
      ),
    );
    if (!centered) return content;
    return Center(child: SingleChildScrollView(child: content));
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
    this.secondaryTone = TikumTone.neutral,
    this.onSecondary,
  });

  final String title;
  final String? body, linkLabel, primaryLabel, secondaryLabel;
  final TikumTone tone, secondaryTone;
  final TikumIcons icon;
  final VoidCallback? onLink, onPrimary, onSecondary;

  @override
  Widget build(BuildContext context) {
    final hasActions = primaryLabel != null || secondaryLabel != null;

    return Container(
      width: double.infinity,
      // The link's 48 px tap area is its own space above and below.
      padding: linkLabel != null && !hasActions
          ? const EdgeInsets.fromLTRB(14, 14, 14, 0)
          : const EdgeInsets.all(14),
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
                      const SizedBox(height: TikumSpace.xs),
                      Text(
                        body!,
                        style: TikumText.body12.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                    ],
                    if (linkLabel != null)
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
                ),
              ),
            ],
          ),
          if (hasActions) ...[
            const SizedBox(height: TikumSpace.sm),
            Row(
              children: [
                if (secondaryLabel != null)
                  Expanded(
                    child: TikumButton(
                      label: secondaryLabel!,
                      variant: secondaryTone == TikumTone.alert
                          ? TikumButtonVariant.secondaryDestructive
                          : TikumButtonVariant.secondary,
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
            const SizedBox(height: TikumSpace.xs),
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
/// The left slot can hold a secondary action or a summary such as recipients.
///
/// The primary button is the same button however the bar changes, so a new
/// label morphs it in place ([TikumButton]). A left slot that arrives grows
/// in from the left while the primary makes room; one that goes, goes at
/// once.
class TikumActionBar extends StatelessWidget {
  const TikumActionBar({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    this.onInvalidPrimary,
    this.primaryVariant = TikumButtonVariant.primary,
    this.leading,
    this.secondaryLabel,
    this.secondaryTone = TikumTone.neutral,
    this.secondarySemanticLabel,
    this.secondaryFlex = 1,
    this.primaryFlex = 1,
    this.onSecondary,
    this.primaryBusy = false,
    this.secondaryBusy = false,
    this.primaryDone = false,
    this.primaryDoneLabel,
    this.primaryProgress,
    this.primaryProgressLabel,
  }) : assert(leading == null || secondaryLabel == null);

  final String primaryLabel;
  final Widget? leading;
  final String? secondaryLabel;
  final TikumTone secondaryTone;
  final String? secondarySemanticLabel;
  final int secondaryFlex, primaryFlex;
  final VoidCallback? onPrimary, onSecondary;

  /// Reveals validation hints on a tap while the form is invalid. The
  /// button stays disabled; to a screen reader it is a button that does
  /// this, or it would never say what's missing.
  final VoidCallback? onInvalidPrimary;
  final TikumButtonVariant primaryVariant;

  /// Shows that button's action running ([TikumButton.busy]).
  final bool primaryBusy, secondaryBusy;

  /// The primary action worked ([TikumButton.done]).
  final bool primaryDone;
  final String? primaryDoneLabel;

  /// How far the primary action's upload is ([TikumButton.progress]).
  final double? primaryProgress;
  final String? primaryProgressLabel;

  @override
  Widget build(BuildContext context) {
    final side =
        leading ??
        (secondaryLabel == null
            ? null
            : TikumButton(
                semanticLabel: secondarySemanticLabel,
                label: secondaryLabel!,
                variant: secondaryTone == TikumTone.alert
                    ? TikumButtonVariant.secondaryDestructive
                    : TikumButtonVariant.secondary,
                onPressed: onSecondary,
                busy: secondaryBusy,
              ));
    final button = TikumButton(
      label: primaryLabel,
      variant: primaryVariant,
      onPressed: onPrimary,
      busy: primaryBusy,
      done: primaryDone,
      doneLabel: primaryDoneLabel,
      progress: primaryProgress,
      progressLabel: primaryProgressLabel,
    );
    final onInvalid =
        onPrimary == null &&
            !primaryBusy &&
            !primaryDone &&
            primaryProgress == null
        ? onInvalidPrimary
        : null;
    final invalid = onInvalid != null;
    final primary = onInvalidPrimary == null
        ? button
        : Semantics(
            button: invalid ? true : null,
            enabled: invalid ? true : null,
            label: invalid ? primaryLabel : null,
            onTap: onInvalid,
            excludeSemantics: invalid,
            child: GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTap: onInvalid,
              child: button,
            ),
          );
    final _Split split = (
      side: side == null ? 0 : 1,
      share: side == null ? 0 : secondaryFlex / (secondaryFlex + primaryFlex),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(top: BorderSide(color: context.colors.border)),
      ),
      child: Padding(
        padding: TikumInsets.horizontal.copyWith(
          top: TikumSpace.md,
          bottom: TikumInsets.bottomGutter(context),
        ),
        child: TweenAnimationBuilder<_Split>(
          tween: _SplitTween(end: split),
          duration: side == null
              ? Duration.zero
              : TikumMotion.of(context, TikumMotion.medium),
          curve: TikumMotion.standard,
          builder: (context, shown, _) => LayoutBuilder(
            builder: (context, box) {
              const gap = TikumSpace.md;
              // The left slot's width once it has settled.
              final settled = (box.maxWidth - gap) * shown.share;
              return Row(
                children: [
                  if (side != null) ...[
                    ClipRect(
                      key: const ValueKey('secondary'),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: shown.side,
                        heightFactor: 1,
                        child: SizedBox(
                          width: settled,
                          child: Opacity(opacity: shown.side, child: side),
                        ),
                      ),
                    ),
                    SizedBox(width: gap * shown.side),
                  ],
                  Expanded(key: const ValueKey('primary'), child: primary),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// How much of [TikumActionBar]'s left slot shows (0 to 1), and its share of
/// the width once it has.
typedef _Split = ({double side, double share});

class _SplitTween extends Tween<_Split> {
  _SplitTween({required super.end});

  /// A slot that arrives has its own share from the first frame (where
  /// [Tween] returns [begin]): laid out narrower, its label would wrap and
  /// make the bar taller while it opens.
  @override
  _Split transform(double t) => (
    side: begin!.side + (end!.side - begin!.side) * t,
    share: begin!.side == 0
        ? end!.share
        : begin!.share + (end!.share - begin!.share) * t,
  );
}
