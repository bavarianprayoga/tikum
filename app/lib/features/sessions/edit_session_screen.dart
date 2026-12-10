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
import '../../core/widgets/rows.dart';
import 'create_session_screen.dart' show sessionFieldErrors;
import 'host_pickers.dart';
import 'location_screens.dart' show PickedLocation;

const String _newTag = 'NEW SESSION';
const String _newSessionHint = 'This change creates a new session';

/// The "new session" line's colour in dark mode (Accent, lifted to read on
/// the dark canvas); light mode uses Accent itself.
const Color newSessionTintDark = Color(0xFFB7A3F0);
const List<String> _feeTypes = ['free', 'per_person', 'split_total'];
const List<String> _privacies = ['open', 'request', 'friend_only'];

/// Edit session (Figma 10a / 10e / 10b). Fields under "Saved in place" are
/// PATCHed; changing a field tagged NEW SESSION, or moving a number the
/// important way (a higher price or minimum, a lower maximum or fewer
/// reserved spots), asks to create a new session (reschedule) and re-invites
/// the participants.
class EditSessionScreen extends ConsumerWidget {
  const EditSessionScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(sessionProvider(sessionId));
    final session = async.value;
    if (session != null) {
      return _EditSessionForm(key: ValueKey(session.id), session: session);
    }
    return Scaffold(
      appBar: const TikumPageHeader(
        title: 'Edit session',
        leading: TikumHeaderLeading.close,
      ),
      body: async.hasError
          ? const SingleChildScrollView(
              child: TikumEmptyState(
                icon: TikumIcons.alert,
                title: "Couldn't load this session",
              ),
            )
          : const Center(
              child: CircularProgressIndicator(color: TikumColors.accent),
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

  /// The fields that can show an error, in screen order, so saving scrolls
  /// to the first one.
  final Map<String, GlobalKey> _fieldKeys = {
    for (final k in const [
      'name',
      'price',
      'min',
      'max',
      'reserved',
      'deadline',
      'category',
      'activity',
      'start',
      'end',
      'location',
    ])
      k: GlobalKey(),
  };

  void _scrollToFirstError() => unawaited(
    scrollToFirstError(context, [
      for (final MapEntry(:key, :value) in _fieldKeys.entries)
        (_errors.containsKey(key), value),
    ]),
  );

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
    if (_placeName != o.placeName ||
        _address != o.address ||
        _area.id != o.area.id) {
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
      m['fee_amount'] = _int(_price) ?? 0;
    }
    if (_privacy != o.privacy) m['privacy'] = _privacy;
    final price = _int(_price);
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

  bool get _hasChanges =>
      _newSessionChanges().isNotEmpty || _inPlaceChanges().isNotEmpty;

  /// Back or close: unsaved edits ask "Discard changes?" first, since the
  /// session is live (app-structure.md § Edit session).
  Future<void> _onClose() async {
    final nav = Navigator.of(context);
    if (!_saved && _hasChanges) {
      if (_saving) return;
      final discard = await showTikumDialog<bool>(
        context,
        builder: (dialogContext) => TikumDialog(
          title: 'Discard changes?',
          cancelLabel: 'Keep editing',
          confirmLabel: 'Discard',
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
      final price = _int(_price);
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
      e['name'] = 'Use 80 characters or fewer';
    }

    if (_feeType != 'free') {
      final price = _int(_price);
      if (price == null || price < 1000) {
        e['price'] = 'Enter a price of at least Rp1.000';
      }
    }

    final min = _int(_min);
    final max = _int(_max);
    final reserved = _int(_reserved);
    if (min == null) {
      e['min'] = 'Enter a number';
    } else if (min < 2) {
      e['min'] = 'The minimum must be at least 2';
    }
    if (max == null) {
      e['max'] = 'Enter a number';
    } else if (max > 100) {
      e['max'] = 'The maximum is 100';
    }
    if (reserved == null) e['reserved'] = 'Enter a number';
    if (min != null &&
        max != null &&
        !e.containsKey('min') &&
        !e.containsKey('max') &&
        min > max) {
      e['min'] = "Can't be more than the maximum";
    }
    if (max != null &&
        reserved != null &&
        !e.containsKey('max') &&
        !e.containsKey('reserved')) {
      // The new session starts with only the host joined.
      if (newSession && reserved > max - 1) {
        e['reserved'] =
            'Reserved spots must leave room for you and other participants';
      } else if (!newSession && o.joinedCount + reserved > max) {
        e['reserved'] = 'Not enough free spots for that many reserved spots';
      }
    }

    if (_category.slug == 'others') {
      final activity = _activity.text.trim();
      if (activity.isEmpty) {
        e['activity'] = 'Name the activity, e.g. Camping';
      } else if (activity.length > 30) {
        e['activity'] = 'Use 30 characters or fewer';
      }
    }
    if (!_end.isAfter(_start)) e['end'] = 'Must be after the start time';
    if (newSession && isStartTooSoon(_start)) e['start'] = startTooSoonMessage;

    final deadlineChanged = _deadlineHours != _originalDeadlineHours;
    final deadline = _start.subtract(Duration(hours: _deadlineHours));
    if ((newSession || deadlineChanged) &&
        !e.containsKey('start') &&
        !deadline.isAfter(now)) {
      e['deadline'] = 'This deadline has already passed. Pick a shorter one.';
    }

    setState(() => _errors = e);
    return e.isEmpty;
  }

  /// Typing in a field clears its error, and those checked against it, as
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
          body: _start.isAtSameMomentAs(_o.startTime)
              ? 'Participants need to accept the changes.'
              : 'Participants need to accept the new time.',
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
      'A new session is created for ${dayTimeLabel(_start)}',
      'This session is marked Rescheduled and its chat is archived',
      if (others == 1)
        'The 1 participant gets an invitation and decides again'
      else if (others > 1)
        'The $others participants get an invitation and decide again',
      'The new session is also open to new people',
    ];
  }

  Future<void> _update(Map<String, Object?> changes) async {
    setState(() => _saving = true);
    try {
      await ref.read(hostActionsProvider).update(_o.id, changes);
      if (!mounted) return;
      _saved = true;
      showTikumToast(context, 'Changes saved. Participants were notified.');
      Navigator.of(context).maybePop();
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
      showTikumToast(
        context,
        'New session created. Participants were invited.',
      );
      final router = GoRouter.maybeOf(context);
      if (router == null) {
        Navigator.of(context).maybePop();
        return;
      }
      // Edit screen and old session -> the new session.
      router.pop();
      router.pushReplacement('/session/${created.id}');
    } on TikumApiException catch (e) {
      if (mounted) _showSaveError(e);
    }
  }

  // ------------------------------------------------------------ pickers

  Future<void> _pickDeadline() async {
    final picked = await pickDeadlineHours(context, _deadlineHours);
    if (picked == null || !mounted) return;
    setState(() => _deadlineHours = picked);
  }

  Future<void> _pickStart() async {
    final picked = await pickJakartaDateTime(context, _start);
    if (picked == null || !mounted) return;
    final duration = _end.difference(_start);
    setState(() {
      _start = picked;
      _end = picked.add(duration);
    });
  }

  Future<void> _pickEnd() async {
    final picked = await pickJakartaEndTime(
      context,
      start: _start,
      current: _end,
    );
    if (picked == null || !mounted) return;
    setState(() => _end = picked);
  }

  Future<void> _pickCategory() async {
    final List<cat.Category> categories;
    try {
      categories = await ref.read(categoriesProvider.future);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final picked = await showTikumSheet<cat.Category>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Category',
        children: [
          for (final c in categories)
            TikumRadioRow(
              label: c.name,
              selected: c.id == _category.id,
              onTap: () => Navigator.of(sheetContext).pop(c),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _category = picked);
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
    setState(() {
      _placeName = picked.placeName;
      _address = picked.address;
      _locationNote = picked.locationNote;
      _area = picked.area;
      _placeId = picked.placeId;
      _location = picked.location;
    });
  }

  // ------------------------------------------------------------ build

  /// "This change creates a new session" under a field: grows in when an
  /// edit triggers it, tinted like the NEW SESSION tag. Hidden while the
  /// field shows an error.
  Widget _newSessionLine(bool visible) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return TikumReveal(
      visible: visible,
      child: Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Text(
          _newSessionHint,
          style: TikumText.body11.copyWith(
            color: dark ? newSessionTintDark : TikumColors.accent,
          ),
        ),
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
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onClose();
      },
      child: Scaffold(
        appBar: const TikumPageHeader(
          title: 'Edit session',
          leading: TikumHeaderLeading.close,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              const TikumNotice(
                tone: TikumTone.neutral,
                icon: TikumIcons.info,
                title: 'Participants are notified of every change',
                body:
                    'Fields marked NEW SESSION create a new session and '
                    're-invite everyone. So do a higher price, a higher '
                    'minimum, a lower maximum, fewer reserved spots and an '
                    'earlier deadline.',
              ),
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: TikumSectionTitle('Saved in place'),
              ),
              TikumTextField(
                key: _fieldKeys['name'],
                label: 'Session name',
                hint: 'e.g. Badminton Doubles',
                controller: _name,
                errorText: e['name'],
                onChanged: (_) => _edited(['name']),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TikumTextField(
                    label: 'Description',
                    hint: 'What will you do and what should people bring?',
                    controller: _description,
                    multiline: true,
                  ),
                  TikumReveal(
                    visible: _feeType != 'free',
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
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
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TikumTextField(
                          key: _fieldKeys['min'],
                          label: 'Min participants',
                          controller: _min,
                          keyboardType: TextInputType.number,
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
                        TikumTextField(
                          key: _fieldKeys['max'],
                          label: 'Max participants',
                          controller: _max,
                          keyboardType: TextInputType.number,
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
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TikumTextField(
                    key: _fieldKeys['reserved'],
                    label: 'Reserved spots',
                    controller: _reserved,
                    keyboardType: TextInputType.number,
                    errorText: e['reserved'],
                    onChanged: (_) => _edited(['reserved']),
                  ),
                  _newSessionLine(
                    isNew('reserved_slots') && e['reserved'] == null,
                  ),
                ],
              ),
              TikumToggleRow(
                label: 'Auto-cancel if under minimum',
                description:
                    'Cancel if fewer than $minForText have joined at the '
                    'confirmation deadline',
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
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: TikumDivider(),
              ),
              const TikumSectionTitle('Creates a new session'),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KeyedSubtree(
                    key: _fieldKeys['category'],
                    child: HostPickerField(
                      label: 'Category',
                      tagLabel: _newTag,
                      value: _category.name,
                      hint: 'Choose a category',
                      errorText: e['category'],
                      onTap: _pickCategory,
                    ),
                  ),
                  TikumReveal(
                    visible: _category.slug == 'others',
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: TikumTextField(
                        key: _fieldKeys['activity'],
                        label: 'Activity',
                        hint: 'e.g. Camping',
                        controller: _activity,
                        helperText:
                            'Shown instead of Others on cards and the '
                            'session page. Saved in place.',
                        errorText: e['activity'],
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: KeyedSubtree(
                      key: _fieldKeys['start'],
                      child: HostPickerField(
                        label: 'Start time',
                        tagLabel: _newTag,
                        value: dayTimeLabel(_start),
                        errorText: e['start'],
                        onTap: _pickStart,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: KeyedSubtree(
                      key: _fieldKeys['end'],
                      child: HostPickerField(
                        label: 'End time',
                        tagLabel: _newTag,
                        value: dayTimeLabel(_end),
                        errorText: e['end'],
                        onTap: _pickEnd,
                      ),
                    ),
                  ),
                ],
              ),
              KeyedSubtree(
                key: _fieldKeys['location'],
                child: HostPickerField(
                  label: 'Location',
                  tagLabel: _newTag,
                  value: _placeName,
                  hint: 'Search a place or drop a pin',
                  helperText: _area.id == Area.none.id
                      ? null
                      : _area.nameWithCity,
                  errorText: e['location'],
                  onTap: _pickLocation,
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 5,
                children: [
                  _labelWithTag('Fee type'),
                  TikumSegmentedControl(
                    segments: const ['Free', 'Per person', 'Split total'],
                    selectedIndex: _feeTypes.indexOf(_feeType),
                    onChanged: (i) => setState(() => _feeType = _feeTypes[i]),
                  ),
                  Text('Switching to Free is saved in place', style: muted11),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 5,
                children: [
                  _labelWithTag('Privacy'),
                  TikumSegmentedControl(
                    segments: const ['Open', 'Request', 'Friend only'],
                    selectedIndex: _privacies.indexOf(_privacy),
                    onChanged: (i) => setState(() => _privacy = _privacies[i]),
                  ),
                ],
              ),
            ],
          ),
        ),
        bottomNavigationBar: TikumActionBar(
          primaryLabel: 'Save changes',
          onPrimary: _saving ? null : _save,
        ),
      ),
    );
  }
}

/// "Create a new session?" (10b): summary bullets and stacked buttons.
/// Pops true for "Create new session".
class _NewSessionDialog extends StatelessWidget {
  const _NewSessionDialog({required this.body, required this.lines});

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
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Create a new session?',
                      style: TikumText.title18Bold,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      body,
                      style: TikumText.body14.copyWith(
                        color: context.colors.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TikumBulletBox(lines: lines),
                    const SizedBox(height: 16),
                    TikumButton(
                      label: 'Create new session',
                      onPressed: () => Navigator.of(context).pop(true),
                    ),
                    const SizedBox(height: 12),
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
