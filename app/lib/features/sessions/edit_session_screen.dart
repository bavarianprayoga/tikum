import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart' show tikumNow;
import '../../core/format.dart';
import '../../core/models/category.dart' as cat;
import '../../core/models/models.dart'
    show Area, GeoPoint, Session, geoPointToJson;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import 'create_session_screen.dart' show sessionFieldErrors;
import 'create_widgets.dart';
import 'host_pickers.dart';
import 'location_screens.dart' show PickedLocation;

const String _newTag = 'NEW SESSION';
const String _newSessionHint = 'This change creates a new session';
const List<String> _feeTypes = ['free', 'per_person', 'split_total'];
const List<String> _privacies = ['open', 'request', 'friend_only'];

/// Edit session (Figma 10a / 10e / 10b), in the sections of Create. Most
/// edits are PATCHed; changing a section or field tagged NEW SESSION, or
/// moving a number the important way (a higher price or minimum, a lower
/// maximum or fewer reserved spots), asks to create a new session
/// (reschedule) and re-invites the participants.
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

  late final TextEditingController _name = TextEditingController(text: _o.name);
  late final TextEditingController _description = TextEditingController(
    text: _o.description,
  );
  late final TextEditingController _price = TextEditingController(
    text: _o.isFree ? '' : '${_o.feeAmount}',
  );
  late final TextEditingController _min = TextEditingController(
    text: '${_o.minParticipants}',
  );
  late final TextEditingController _max = TextEditingController(
    text: '${_o.maxParticipants}',
  );
  late final TextEditingController _reserved = TextEditingController(
    text: '${_o.reservedSlots}',
  );
  late final TextEditingController _activity = TextEditingController(
    text: _o.customCategory ?? '',
  );

  late final int _originalDeadlineHours = deadlineHoursOf(
    _o.startTime,
    _o.confirmationDeadline,
  );
  late int _deadlineHours = _originalDeadlineHours;
  late bool _autoCancel = _o.autoCancel;
  late cat.Category _category = _o.category;
  late DateTime _start = _o.startTime;
  late DateTime _end = _o.endTime;
  late String _placeName = _o.placeName;
  late String _address = _o.address;
  late String? _locationNote = _o.locationNote;
  late Area _area = _o.area;
  late String? _placeId = _o.placeId;
  late GeoPoint? _location = _o.location;
  late String _feeType = _o.feeType;
  late String _privacy = _o.privacy;

  Map<String, String> _errors = const {};
  bool _saving = false;

  /// Whether More options (reserved spots, auto-cancel, deadline) is open.
  bool _moreOpen = false;

  /// The fields that can show an error, in screen order, so saving scrolls
  /// to the first one.
  final Map<String, GlobalKey> _fieldKeys = {
    for (final k in const [
      'name',
      'category',
      'activity',
      'description',
      'start',
      'end',
      'location',
      'min',
      'max',
      'price',
      'reserved',
      'deadline',
    ])
      k: GlobalKey(),
  };

  /// Opens More options when an error is in it, then scrolls the first
  /// error into view.
  void _scrollToFirstError() {
    final opens = !_moreOpen && hasMoreOptionsError(_errors);
    if (opens) setState(() => _moreOpen = true);
    unawaited(
      scrollToSessionError(context, _errors, [
        for (final MapEntry(:key, :value) in _fieldKeys.entries)
          (_errors.containsKey(key), value),
      ], opens: opens),
    );
  }

  /// Set once a save succeeds, so the pop that follows skips the discard
  /// dialog.
  bool _saved = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _price.dispose();
    _min.dispose();
    _max.dispose();
    _reserved.dispose();
    _activity.dispose();
    super.dispose();
  }

  int? _int(TextEditingController c) =>
      int.tryParse(c.text.replaceAll(RegExp(r'[^0-9]'), ''));

  /// The typed price, read as Create reads it ("1500k" is Rp1.500.000).
  int? get _fee => parseRupiah(_price.text);

  String? get _customCategory {
    if (_category.slug != 'others') return null;
    final text = _activity.text.trim();
    return text.isEmpty ? null : text;
  }

  // ------------------------------------------------------------ changes

  /// Edits that need a new session (POST /sessions/{id}/reschedule): the
  /// important changes of sessions.md § Published sessions. Switching the
  /// fee type to Free is saved in place.
  Map<String, Object?> _newSessionChanges() {
    final o = _o;
    final m = <String, Object?>{};
    if (_category.id != o.category.id) m['category_id'] = _category.id;
    // The pin and place id count on their own: a corrected entrance keeps
    // the name, address and area. GeoPoint is a record, compared by value.
    if (_placeName != o.placeName ||
        _address != o.address ||
        _area.id != o.area.id ||
        _location != o.location ||
        _placeId != o.placeId) {
      m['place_name'] = _placeName;
      m['address'] = _address;
      m['area_id'] = _area.id;
      // The area rule checks the area against the pin (sessions.md).
      m['place_id'] = _placeId;
      if (_location case final l?) m['location'] = geoPointToJson(l);
    }
    if (!_start.isAtSameMomentAs(o.startTime)) m['start_time'] = _start;
    if (!_end.isAtSameMomentAs(o.endTime)) m['end_time'] = _end;
    if (_feeType != o.feeType && _feeType != 'free') {
      m['fee_type'] = _feeType;
      m['fee_amount'] = _fee ?? 0;
    }
    if (_privacy != o.privacy) m['privacy'] = _privacy;
    final price = _fee;
    if (_feeType != 'free' &&
        _feeType == o.feeType &&
        price != null &&
        price > o.feeAmount) {
      m['fee_amount'] = price;
    }
    final min = _int(_min);
    if (min != null &&
        (min > o.minParticipants ||
            (min < o.minParticipants && _feeType == 'split_total'))) {
      m['min_participants'] = min;
    }
    final max = _int(_max);
    if (max != null && max < o.maxParticipants) m['max_participants'] = max;
    final reserved = _int(_reserved);
    if (reserved != null && reserved < o.reservedSlots) {
      m['reserved_slots'] = reserved;
    }
    // More hours before the start = an earlier deadline (sessions.md).
    if (_deadlineHours > _originalDeadlineHours) {
      m['confirmation_deadline'] = _start.subtract(
        Duration(hours: _deadlineHours),
      );
    }
    return m;
  }

  // Cleared numbers cannot be sent yet, but are still unsaved edits.
  bool get _hasChanges =>
      _int(_min) == null ||
      _int(_max) == null ||
      _int(_reserved) == null ||
      (_feeType != 'free' && _fee == null) ||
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
    final name = _name.text.trim();
    if (name != o.name) m['name'] = name;
    final description = _description.text.trim();
    // The API takes no empty string; null clears it (sessions.md).
    if (description != o.description) {
      m['description'] = description.isEmpty ? null : description;
    }
    if (_customCategory != o.customCategory) {
      m['custom_category'] = _customCategory;
    }
    // In place, like the description (session.ts editable fields).
    if (_locationNote != o.locationNote) m['location_note'] = _locationNote;
    if (_feeType == 'free' && !o.isFree) {
      m['fee_type'] = 'free';
      m['fee_amount'] = 0;
    }
    if (_feeType != 'free' && _feeType == o.feeType) {
      final price = _fee;
      if (price != null && price != o.feeAmount) m['fee_amount'] = price;
    }
    final min = _int(_min);
    if (min != null && min != o.minParticipants) m['min_participants'] = min;
    final max = _int(_max);
    if (max != null && max != o.maxParticipants) m['max_participants'] = max;
    final reserved = _int(_reserved);
    if (reserved != null && reserved != o.reservedSlots) {
      m['reserved_slots'] = reserved;
    }
    if (_autoCancel != o.autoCancel) m['auto_cancel'] = _autoCancel;
    if (_deadlineHours != _originalDeadlineHours) {
      m['confirmation_deadline'] = _start.subtract(
        Duration(hours: _deadlineHours),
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

    final name = _name.text.trim();
    if (name.isEmpty) {
      e['name'] = 'Give your session a name';
    } else if (name.length > 80) {
      e['name'] = sessionNameTooLongMessage;
    }

    if (_feeType != 'free') {
      final price = _fee;
      if (price == null || price < 1000) {
        e['price'] = priceTooLowMessage;
      }
    }

    final min = _int(_min);
    final max = _int(_max);
    final reserved = _int(_reserved);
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

    if (_category.slug == 'others') {
      final activity = _activity.text.trim();
      if (activity.isEmpty) {
        e['activity'] = 'Name the activity, e.g. Camping';
      } else if (activity.length > 30) {
        e['activity'] = activityTooLongMessage;
      }
    }
    if (!_end.isAfter(_start)) e['end'] = endBeforeStartMessage;
    if (newSession && isStartTooSoon(_start)) e['start'] = startTooSoonMessage;

    final deadlineChanged = _deadlineHours != _originalDeadlineHours;
    final deadline = _start.subtract(Duration(hours: _deadlineHours));
    if ((newSession || deadlineChanged) &&
        !e.containsKey('start') &&
        !deadline.isAfter(now)) {
      e['deadline'] = deadlinePassedMessage;
    }

    setState(() => _errors = e);
    return e.isEmpty;
  }

  /// A field's new value clears its error, and those checked against it, as
  /// in Create. Rebuilds either way: the NEW SESSION hints follow the text.
  void _edited(List<String> keys) => setState(
    () => _errors = {
      for (final MapEntry(:key, :value) in _errors.entries)
        if (!keys.contains(key)) key: value,
    },
  );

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
        builder: (_) => _NewSessionDialog(
          sessionName: _o.name,
          body: _start.isAtSameMomentAs(_o.startTime)
              ? 'Everyone who joined needs to accept the changes'
              : 'Everyone who joined needs to accept the new time',
          lines: _dialogLines(),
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

  List<String> _dialogLines() {
    final others = _o.joinedCount - 1;
    return [
      'The new session is on ${dayTimeLabel(_start)}',
      _start.isAtSameMomentAs(_o.startTime)
          ? 'This session shows as replaced and its chat closes'
          : 'This session shows as rescheduled and its chat closes',
      if (others == 1)
        'The person who joined gets an invite to the new one'
      else if (others > 1)
        'The $others people who joined get an invite to the new one',
      'New people can join it too',
    ];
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
            start: _start,
            end: _end,
            deadlineHours: _deadlineHours,
            autoCancel: _autoCancel,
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

  // ------------------------------------------------------------ pickers

  Future<void> _pickDeadline() async {
    final picked = await pickDeadlineHours(context, _deadlineHours);
    if (picked == null || !mounted) return;
    _deadlineHours = picked;
    _edited(['deadline']);
  }

  /// The location flow of Create (6e-6h), starting at the current venue.
  Future<void> _pickLocation() async {
    final picked = await context.push<PickedLocation>(
      '/create/location',
      extra: PickedLocation(
        placeName: _placeName,
        address: _address,
        area: _area,
        locationNote: _locationNote,
        placeId: _placeId,
        location: _location,
      ),
    );
    if (picked == null || !mounted) return;
    _placeName = picked.placeName;
    _address = picked.address;
    _locationNote = picked.locationNote;
    _area = picked.area;
    _placeId = picked.placeId;
    _location = picked.location;
    _edited(['location']);
  }

  // ------------------------------------------------------------ build

  /// "This change creates a new session" under a field: grows in when an
  /// edit triggers it, tinted like the NEW SESSION tag. Hidden while the
  /// field shows an error.
  Widget _newSessionLine(bool visible) {
    return TikumReveal(
      visible: visible,
      child: Padding(
        padding: const EdgeInsets.only(top: TikumSpace.xs),
        child: Text(
          _newSessionHint,
          style: TikumText.body11.copyWith(color: context.colors.accent),
        ),
      ),
    );
  }

  /// A section title, with the NEW SESSION tag when every field in it
  /// creates a new session.
  Widget _sectionTitle(String title, {bool tagged = false}) {
    return Padding(
      padding: TikumInsets.sectionHeader,
      child: Row(
        children: [
          Flexible(child: Text(title, style: TikumText.title16Bold)),
          if (tagged) ...[
            const SizedBox(width: 8),
            const TikumTag(_newTag, style: TikumTagStyle.accent),
          ],
        ],
      ),
    );
  }

  Widget _labelWithTag(String label) {
    return Row(
      children: [
        Text(
          label,
          style: TikumText.body12Medium.copyWith(
            color: context.colors.inkMuted,
          ),
        ),
        const SizedBox(width: 6),
        const TikumTag(_newTag, style: TikumTagStyle.accent),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final e = _errors;
    final muted11 = TikumText.body11.copyWith(color: context.colors.inkMuted);
    final minText = _min.text.trim();
    final minForText = minText.isEmpty ? '${_o.minParticipants}' : minText;
    final important = _newSessionChanges();
    bool isNew(String column) => important.containsKey(column);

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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const TikumNotice(
                tone: TikumTone.neutral,
                icon: TikumIcons.info,
                title: 'Everyone who joined hears about each change',
                body:
                    'Changing anything marked New session creates a new '
                    'session '
                    'and '
                    'invites everyone again. So does a higher price or '
                    'minimum, '
                    'a '
                    'lower maximum, fewer reserved spots or an earlier '
                    'deadline.',
              ),
              const SizedBox(height: TikumSpace.lg),
              TikumTextField(
                key: _fieldKeys['name'],
                label: 'Session name',
                hint: 'e.g. Badminton Doubles',
                controller: _name,
                errorText: e['name'],
                onChanged: (_) => _edited(['name']),
              ),
              const SizedBox(height: TikumSpace.lg),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SessionCategoryChips(
                    key: _fieldKeys['category'],
                    selected: _category,
                    tagLabel: _newTag,
                    errorText: e['category'],
                    onSelected: (c) {
                      _category = c;
                      _edited(['category', 'activity']);
                    },
                  ),
                  TikumReveal(
                    visible: _category.slug == 'others',
                    child: Padding(
                      padding: const EdgeInsets.only(top: TikumSpace.lg),
                      child: TikumTextField(
                        key: _fieldKeys['activity'],
                        label: 'Activity',
                        hint: 'e.g. Camping',
                        controller: _activity,
                        helperText:
                            'People see this name instead of Others. Changing '
                            'it keeps this session.',
                        errorText: e['activity'],
                        onChanged: (_) => _edited(['activity']),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TikumSpace.lg),
              TikumTextField(
                key: _fieldKeys['description'],
                label: 'Description (optional)',
                hint: 'What will you do and what should people bring?',
                controller: _description,
                multiline: true,
                maxLength: 2000,
                errorText: _errors['description'],
                onChanged: (_) => _edited(['description']),
              ),
              _sectionTitle('When and where', tagged: true),
              SessionWhenFields(
                start: _start,
                end: _end,
                startKey: _fieldKeys['start'],
                endKey: _fieldKeys['end'],
                startError: e['start'],
                endError: e['end'],
                onChanged: (start, end) {
                  _start = start;
                  _end = end;
                  _edited(['start', 'end', 'deadline']);
                },
              ),
              const SizedBox(height: TikumSpace.lg),
              KeyedSubtree(
                key: _fieldKeys['location'],
                child: HostPickerField(
                  label: 'Location',
                  value: _placeName,
                  hint: 'Search for a place or drop a pin',
                  helperText: _area.id == Area.none.id
                      ? null
                      : _area.nameWithCity,
                  errorText: e['location'],
                  onTap: _pickLocation,
                ),
              ),
              _sectionTitle('People and cost'),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SessionCountField(
                          key: _fieldKeys['min'],
                          label: 'Min people',
                          controller: _min,
                          min: 2,
                          max: 100,
                          errorText: e['min'],
                          onChanged: (_) => _edited(['min']),
                        ),
                        _newSessionLine(
                          isNew('min_participants') && e['min'] == null,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SessionCountField(
                          key: _fieldKeys['max'],
                          label: 'Max people',
                          controller: _max,
                          min: 2,
                          max: 100,
                          errorText: e['max'],
                          onChanged: (_) => _edited(['max', 'min', 'reserved']),
                        ),
                        _newSessionLine(
                          isNew('max_participants') && e['max'] == null,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TikumSpace.lg),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: TikumSpace.xs,
                children: [
                  _labelWithTag('Privacy'),
                  TikumSegmentedControl(
                    segments: const ['Open', 'Request', 'Friends only'],
                    selectedIndex: _privacies.indexOf(_privacy),
                    onChanged: (i) => setState(() => _privacy = _privacies[i]),
                  ),
                  Text(privacyHint(_privacy), style: muted11),
                ],
              ),
              const SizedBox(height: TikumSpace.lg),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: TikumSpace.xs,
                    children: [
                      _labelWithTag('Fee type'),
                      TikumSegmentedControl(
                        segments: const ['Free', 'Per person', 'Split total'],
                        selectedIndex: _feeTypes.indexOf(_feeType),
                        onChanged: (i) {
                          _feeType = _feeTypes[i];
                          _edited(['price']);
                        },
                      ),
                      Text('Making it free keeps this session', style: muted11),
                    ],
                  ),
                  TikumReveal(
                    visible: _feeType != 'free',
                    child: Padding(
                      padding: const EdgeInsets.only(top: TikumSpace.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TikumTextField(
                            key: _fieldKeys['price'],
                            label: _feeType == 'split_total'
                                ? 'Total cost'
                                : 'Price per person',
                            hint: 'e.g. 50000',
                            controller: _price,
                            keyboardType: TextInputType.number,
                            errorText: e['price'],
                            onChanged: (_) => _edited(['price']),
                          ),
                          _newSessionLine(
                            _feeType == _o.feeType &&
                                isNew('fee_amount') &&
                                e['price'] == null,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: TikumSpace.lg),
              const TikumDivider(),
              const SizedBox(height: TikumSpace.lg),
              SessionMoreOptions(
                open: _moreOpen,
                onToggle: () => setState(() => _moreOpen = !_moreOpen),
                summary: moreOptionsSummary(
                  deadlineHours: _deadlineHours,
                  autoCancel: _autoCancel,
                  reserved: _reserved.text,
                ),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SessionCountField(
                        key: _fieldKeys['reserved'],
                        label: 'Reserved spots',
                        controller: _reserved,
                        min: 0,
                        max: 99,
                        errorText: e['reserved'],
                        onChanged: (_) => _edited(['reserved']),
                      ),
                      _newSessionLine(
                        isNew('reserved_slots') && e['reserved'] == null,
                      ),
                    ],
                  ),
                  TikumToggleRow(
                    label: 'Auto-cancel if too few join',
                    description:
                        'Cancel if fewer than $minForText people join by the '
                        'deadline',
                    value: _autoCancel,
                    onChanged: (v) => setState(() => _autoCancel = v),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      KeyedSubtree(
                        key: _fieldKeys['deadline'],
                        child: HostPickerField(
                          label: 'Confirmation deadline',
                          value: deadlineLabel(_deadlineHours),
                          errorText: e['deadline'],
                          onTap: _pickDeadline,
                        ),
                      ),
                      _newSessionLine(
                        isNew('confirmation_deadline') && e['deadline'] == null,
                      ),
                    ],
                  ),
                ],
              ),
            ],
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

/// "Move $sessionName to a new session?" (10b): summary bullets and stacked buttons.
/// Pops true for "Create new session".
class _NewSessionDialog extends StatelessWidget {
  const _NewSessionDialog({
    required this.sessionName,
    required this.body,
    required this.lines,
  });

  final String sessionName;

  final String body;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final maxWidth = media.size.width - 32;
    final width = maxWidth < 348 ? maxWidth : 348.0;

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          child: SizedBox(
            width: width,
            child: Material(
              color: context.colors.surface,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(TikumSpace.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Read out as the dialog opens, as in TikumDialog.
                    Semantics(
                      container: true,
                      namesRoute: true,
                      header: true,
                      child: Text(
                        'Move $sessionName to a new session?',
                        style: TikumText.title18Bold,
                      ),
                    ),
                    const SizedBox(height: TikumSpace.sm),
                    Text(
                      body,
                      style: TikumText.body14.copyWith(
                        color: context.colors.inkMuted,
                      ),
                    ),
                    const SizedBox(height: TikumSpace.sm),
                    TikumBulletBox(lines: lines),
                    const SizedBox(height: TikumSpace.lg),
                    TikumButton(
                      label: 'Create new session',
                      onPressed: () => Navigator.of(context).pop(true),
                    ),
                    const SizedBox(height: TikumSpace.sm),
                    TikumButton(
                      label: 'Go back',
                      variant: TikumButtonVariant.secondary,
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
