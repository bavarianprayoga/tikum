import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart' show tikumNow;
import '../../core/format.dart';
import '../../core/models/models.dart' show Session, geoPointToJson;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart';
import 'create_session_screen.dart' show sessionFieldErrors;
import 'create_widgets.dart';
import 'host_pickers.dart';

/// Edit session (Figma 10a, 10b): Create's form without the cover photo.
/// Most edits are PATCHed. One that participants have to agree to again
/// (`_newSessionChanges`) asks to create a new session (reschedule), which
/// invites them.
class EditSessionScreen extends ConsumerWidget {
  const EditSessionScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(sessionProvider(sessionId));
    final session = async.value;
    // Not on the device copy: the changes are worked out against the
    // session the form opens with.
    if (session != null &&
        !ref.read(sessionProvider(sessionId).notifier).showsCopy) {
      return _EditSessionForm(key: ValueKey(session.id), session: session);
    }
    return Scaffold(
      appBar: const TikumPageHeader(
        title: 'Edit session',
        leading: TikumHeaderLeading.close,
      ),
      body: async.hasError && !async.retrying
          ? TikumLoadError(
              title: "Couldn't load this session",
              retrying: async.isLoading,
              onRetry: () => ref.invalidate(sessionProvider(sessionId)),
            )
          : Center(
              child: CircularProgressIndicator(color: context.colors.accent),
            ),
    );
  }
}

class _EditSessionForm extends ConsumerStatefulWidget {
  const _EditSessionForm({super.key, required this.session});

  final Session session;

  @override
  ConsumerState<_EditSessionForm> createState() => _EditSessionFormState();
}

class _EditSessionFormState extends ConsumerState<_EditSessionForm> {
  /// The session as it was when the screen opened.
  late final Session _o = widget.session;

  late final int _originalDeadlineHours = deadlineHoursOf(
    _o.startTime,
    _o.confirmationDeadline,
  );
  late final SessionForm _form =
      SessionForm(start: _o.startTime, end: _o.endTime)
        ..fill(_o)
        ..pickedDeadlineHours = _originalDeadlineHours;

  Map<String, String> _errors = const {};
  bool _saving = false;

  void _scrollToFirstError() => unawaited(
    scrollToSessionError(
      context,
      _form,
      _errors,
      openMore: () => setState(() => _form.moreOpen = true),
    ),
  );

  /// Set once a save succeeds, so the pop that follows skips the discard
  /// dialog.
  bool _saved = false;

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  int? _int(TextEditingController c) =>
      int.tryParse(c.text.replaceAll(RegExp(r'[^0-9]'), ''));

  String? get _customCategory {
    if (!_form.isOthers) return null;
    final text = _form.activity.text.trim();
    return text.isEmpty ? null : text;
  }

  // ------------------------------------------------------------ changes

  /// Edits that need a new session (POST /sessions/{id}/reschedule): the
  /// important changes of sessions.md § Published sessions. Switching the
  /// fee type to Free is saved in place.
  Map<String, Object?> _newSessionChanges() {
    final o = _o;
    final m = <String, Object?>{};
    final category = _form.category!;
    if (category.id != o.category.id) m['category_id'] = category.id;
    // The pin and place id count on their own: a corrected entrance keeps
    // the name, address and area. GeoPoint is a record, compared by value.
    final place = _form.location!;
    if (place.placeName != o.placeName ||
        place.address != o.address ||
        place.area.id != o.area.id ||
        place.location != o.location ||
        place.placeId != o.placeId) {
      m['place_name'] = place.placeName;
      m['address'] = place.address;
      m['area_id'] = place.area.id;
      // The area rule checks the area against the pin (sessions.md).
      m['place_id'] = place.placeId;
      if (place.location case final l?) m['location'] = geoPointToJson(l);
    }
    if (!_form.start.isAtSameMomentAs(o.startTime)) {
      m['start_time'] = _form.start;
    }
    if (!_form.end.isAtSameMomentAs(o.endTime)) m['end_time'] = _form.end;
    if (_form.feeType != o.feeType && _form.feeType != 'free') {
      m['fee_type'] = _form.feeType;
      m['fee_amount'] = _form.feeAmount ?? 0;
    }
    if (_form.privacy != o.privacy) m['privacy'] = _form.privacy;
    final price = _form.feeAmount;
    if (_form.feeType != 'free' &&
        _form.feeType == o.feeType &&
        price != null &&
        price > o.feeAmount) {
      m['fee_amount'] = price;
    }
    final min = _int(_form.min);
    if (min != null &&
        (min > o.minParticipants ||
            (min < o.minParticipants && _form.feeType == 'split_total'))) {
      m['min_participants'] = min;
    }
    final max = _int(_form.max);
    if (max != null && max < o.maxParticipants) m['max_participants'] = max;
    final reserved = _int(_form.reserved);
    if (reserved != null && reserved < o.reservedSlots) {
      m['reserved_slots'] = reserved;
    }
    // More hours before the start = an earlier deadline (sessions.md).
    if (_form.deadlineHours > _originalDeadlineHours) {
      m['confirmation_deadline'] = _form.start.subtract(
        Duration(hours: _form.deadlineHours),
      );
    }
    return m;
  }

  // Cleared numbers cannot be sent yet, but are still unsaved edits.
  bool get _hasChanges =>
      _int(_form.min) == null ||
      _int(_form.max) == null ||
      _int(_form.reserved) == null ||
      (_form.feeType != 'free' && _form.feeAmount == null) ||
      _newSessionChanges().isNotEmpty ||
      _inPlaceChanges().isNotEmpty;

  /// Back or close: unsaved edits ask "Discard changes to Futsal Night?"
  /// first, since the session is live (app-structure.md § Edit session).
  Future<void> _onClose() async {
    final nav = Navigator.of(context);
    if (!_saved && _hasChanges) {
      if (_saving) return;
      final discard = await showTikumDialog<bool>(
        context,
        builder: (dialogContext) => TikumDialog(
          title: 'Discard changes to ${_o.name}?',
          cancelLabel: 'Keep editing',
          confirmLabel: 'Discard',
          confirmVariant: TikumButtonVariant.secondaryDestructive,
          onConfirm: () => Navigator.of(dialogContext).pop(true),
        ),
      );
      if (discard != true || !mounted) return;
    }
    if (nav.canPop()) nav.pop();
  }

  /// Every other edit, saved with PATCH /sessions/{id} when there is no
  /// important change (the reschedule body carries them too).
  Map<String, Object?> _inPlaceChanges() {
    final o = _o;
    final m = <String, Object?>{};
    final name = _form.name.text.trim();
    if (name != o.name) m['name'] = name;
    final description = _form.description.text.trim();
    // The API takes no empty string; null clears it (sessions.md).
    if (description != o.description) {
      m['description'] = description.isEmpty ? null : description;
    }
    if (_customCategory != o.customCategory) {
      m['custom_category'] = _customCategory;
    }
    // In place, like the description (session.ts editable fields).
    final note = _form.location!.locationNote;
    if (note != o.locationNote) m['location_note'] = note;
    if (_form.feeType == 'free' && !o.isFree) {
      m['fee_type'] = 'free';
      m['fee_amount'] = 0;
    }
    if (_form.feeType != 'free' && _form.feeType == o.feeType) {
      final price = _form.feeAmount;
      if (price != null && price != o.feeAmount) m['fee_amount'] = price;
    }
    final min = _int(_form.min);
    if (min != null && min != o.minParticipants) m['min_participants'] = min;
    final max = _int(_form.max);
    if (max != null && max != o.maxParticipants) m['max_participants'] = max;
    final reserved = _int(_form.reserved);
    if (reserved != null && reserved != o.reservedSlots) {
      m['reserved_slots'] = reserved;
    }
    if (_form.autoCancel != o.autoCancel) m['auto_cancel'] = _form.autoCancel;
    if (_form.deadlineHours != _originalDeadlineHours) {
      m['confirmation_deadline'] = _form.start.subtract(
        Duration(hours: _form.deadlineHours),
      );
    }
    return m;
  }

  /// Field errors, keyed by field: the rules the API checks on the edited
  /// session (sessions.md § Validation for `status: "open"`).
  bool _validate({required bool newSession}) {
    final o = _o;
    final e = <String, String>{};
    final now = tikumNow();

    final name = _form.name.text.trim();
    if (name.isEmpty) {
      e['name'] = 'Give your session a name';
    } else if (name.length > 80) {
      e['name'] = sessionNameTooLongMessage;
    }

    if (_form.feeType != 'free') {
      final price = _form.feeAmount;
      if (price == null || price < 1000) {
        e['price'] = priceTooLowMessage;
      }
    }

    final min = _int(_form.min);
    final max = _int(_form.max);
    final reserved = _int(_form.reserved);
    if (min == null || min < 2) e['min'] = minTooLowMessage;
    if (max == null) {
      e['max'] = maxRequiredMessage;
    } else if (max > 100) {
      e['max'] = maxTooHighMessage;
    }
    if (reserved == null) e['reserved'] = reservedRequiredMessage;
    if (min != null &&
        max != null &&
        !e.containsKey('min') &&
        !e.containsKey('max') &&
        min > max) {
      e['min'] = minAboveMaxMessage;
    }
    if (max != null &&
        reserved != null &&
        !e.containsKey('max') &&
        !e.containsKey('reserved')) {
      // The new session starts with only the host joined.
      if (newSession && reserved > max - 1) {
        e['reserved'] = 'Reserve fewer spots to leave room for you and others';
      } else if (!newSession && o.joinedCount + reserved > max) {
        e['reserved'] = 'Reserve fewer spots or raise the maximum';
      }
    }

    if (_form.isOthers) {
      final activity = _form.activity.text.trim();
      if (activity.isEmpty) {
        e['activity'] = 'Name the activity, e.g. Camping';
      } else if (activity.length > 30) {
        e['activity'] = activityTooLongMessage;
      }
    }
    if (!_form.end.isAfter(_form.start)) e['end'] = endBeforeStartMessage;
    if (newSession && isStartTooSoon(_form.start)) {
      e['start'] = startTooSoonMessage;
    }

    final deadlineChanged = _form.deadlineHours != _originalDeadlineHours;
    final deadline = _form.start.subtract(Duration(hours: _form.deadlineHours));
    if ((newSession || deadlineChanged) &&
        !e.containsKey('start') &&
        !deadline.isAfter(now)) {
      e['deadline'] = deadlinePassedMessage;
    }

    setState(() => _errors = e);
    return e.isEmpty;
  }

  /// A field's new value clears its error, and those checked against it, as
  /// in Create.
  void _edited(String field) {
    final cleared = errorsClearedBy(field);
    setState(
      () => _errors = {
        for (final MapEntry(:key, :value) in _errors.entries)
          if (!cleared.contains(key)) key: value,
      },
    );
  }

  // ------------------------------------------------------------ save

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final newChanges = _newSessionChanges();
    final isNew = newChanges.isNotEmpty;
    if (!_validate(newSession: isNew)) {
      _scrollToFirstError();
      return;
    }

    if (isNew) {
      final confirmed = await showTikumDialog<bool>(
        context,
        builder: (dialogContext) => TikumDialog(
          title: 'Move ${_o.name} to a new session?',
          body: changedNote(newChanges.keys),
          cancelLabel: 'Go back',
          confirmLabel: 'Create new session',
          confirmVariant: TikumButtonVariant.primary,
          onConfirm: () => Navigator.of(dialogContext).pop(true),
          child: const TikumBulletBox(
            lines: [
              'This session shows as moved and its chat closes',
              'Everyone who joined gets an invite to accept the changes',
              'New people can join too',
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      await _reschedule(newChanges);
      return;
    }

    final changes = _inPlaceChanges();
    if (changes.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    await _update(changes);
  }

  Future<void> _update(Map<String, Object?> changes) async {
    setState(() => _saving = true);
    try {
      await ref.read(hostActionsProvider).update(_o.id, changes);
      if (!mounted) return;
      _saved = true;
      final navigator = Navigator.of(context);
      unawaited(
        toastAfterLeaving(
          navigator,
          'Changes saved. We told everyone who joined.',
        ),
      );
      unawaited(navigator.maybePop());
    } on TikumApiException catch (e) {
      if (mounted) _showSaveError(e);
    }
  }

  /// The toast, and `400 VALIDATION_FAILED` issues under their fields, as in
  /// Create.
  void _showSaveError(TikumApiException e) {
    setState(() {
      _saving = false;
      _errors = sessionFieldErrors(e.issues);
    });
    _scrollToFirstError();
    showTikumToast(context, e.message);
  }

  Future<void> _reschedule(Map<String, Object?> newChanges) async {
    setState(() => _saving = true);
    try {
      final created = await ref
          .read(hostActionsProvider)
          .reschedule(
            _o.id,
            start: _form.start,
            end: _form.end,
            deadlineHours: _form.deadlineHours,
            autoCancel: _form.autoCancel,
            changes: {..._inPlaceChanges(), ...newChanges},
          );
      if (!mounted) return;
      _saved = true;
      const message = 'New session created. We invited everyone who joined.';
      final navigator = Navigator.of(context);
      final router = GoRouter.maybeOf(context);
      if (router == null) {
        unawaited(toastAfterLeaving(navigator, message));
        unawaited(navigator.maybePop());
        return;
      }
      // Edit screen and old session -> the new session.
      router.pop();
      unawaited(toastAfterLeaving(navigator, message));
      router.pushReplacement('/session/${created.id}');
    } on TikumApiException catch (e) {
      if (mounted) _showSaveError(e);
    }
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hasChanges || _saved,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onClose();
      },
      child: Scaffold(
        appBar: const TikumPageHeader(
          title: 'Edit session',
          leading: TikumHeaderLeading.close,
        ),
        body: SingleChildScrollView(
          padding: TikumInsets.pageAboveBar,
          child: SessionFormFields(
            form: _form,
            errors: _errors,
            onEdited: _edited,
            onToggleMore: () =>
                setState(() => _form.moreOpen = !_form.moreOpen),
          ),
        ),
        bottomNavigationBar: TikumActionBar(
          primaryLabel: 'Save changes',
          onPrimary: _saving ? null : _save,
          primaryBusy: _saving,
        ),
      ),
    );
  }
}
