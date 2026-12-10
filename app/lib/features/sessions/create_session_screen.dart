import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/clock.dart';
import '../../core/format.dart'
    show dayTimeLabel, formatRupiahShort, shortDateLabel;
import '../../core/api/media_uploader.dart';
import '../../core/api/tikum_api.dart' show ApiIssue;
import '../../core/models/models.dart'
    as models
    show Category, Session, geoPointToJson;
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
import 'create_widgets.dart';
import 'location_screens.dart';

const List<String> _feeTypes = ['free', 'per_person', 'split_total'];
const List<String> _privacies = ['open', 'request', 'friend_only'];

/// Confirmation deadline options, in hours before the start.
const List<int> _deadlineOptions = [1, 2, 3, 6, 12, 24];

/// Bundled session photos offered as cover photos (the category photos are
/// added from the categories list).
const List<String> _sessionImages = [
  'assets/images/sessions/basketball-3x3.jpg',
  'assets/images/sessions/board-game-night.jpg',
  'assets/images/sessions/coffee-cupping.jpg',
  'assets/images/sessions/futsal-5v5.jpg',
  'assets/images/sessions/karaoke-night.jpg',
  'assets/images/sessions/morning-run-5k.jpg',
  'assets/images/sessions/night-ride-to-ancol.jpg',
  'assets/images/sessions/padel-for-beginners.jpg',
  'assets/images/sessions/padel-fun-match.jpg',
  'assets/images/sessions/ramen-hunting.jpg',
];

const String _othersSlug = 'others';

String _deadlineLabel(int hours) =>
    hours == 1 ? '1 hour before start' : '$hours hours before start';

/// Under a field the API refused (`400 VALIDATION_FAILED`); its own message
/// is English for developers and isn't shown (conventions.md § Errors).
const String apiFieldError = 'Check this field.';

/// `400 VALIDATION_FAILED` issues as Create and Edit session field errors,
/// keyed by the form field that holds the body field each issue names
/// (architecture.md § API client).
Map<String, String> sessionFieldErrors(List<ApiIssue> issues) => {
  for (final issue in issues)
    ?switch (issue.path.firstOrNull) {
      'name' => 'name',
      'category_id' => 'category',
      'custom_category' => 'activity',
      'start_time' => 'start',
      'end_time' => 'end',
      'place_name' ||
      'address' ||
      'area_id' ||
      'place_id' ||
      'location' ||
      'location_note' => 'location',
      'fee_type' || 'fee_amount' => 'price',
      'min_participants' => 'min',
      'max_participants' => 'max',
      'reserved_slots' => 'reserved',
      'confirmation_deadline' => 'deadline',
      _ => null,
    }: apiFieldError,
};

String? _blank(String text) {
  final t = text.trim();
  return t.isEmpty ? null : t;
}

enum _LeaveChoice { save, delete, keep }

/// Create session form (Figma 6a, 6b, 6c, 6i, 6l). With [draftId] it opens
/// that draft and "Create session" publishes it; with [hostAgainId] it is
/// prefilled from an ended session (6k).
class CreateSessionScreen extends ConsumerStatefulWidget {
  const CreateSessionScreen({super.key, this.draftId, this.hostAgainId});

  final String? draftId;
  final String? hostAgainId;

  @override
  ConsumerState<CreateSessionScreen> createState() =>
      _CreateSessionScreenState();
}

class _CreateSessionScreenState extends ConsumerState<CreateSessionScreen> {
  final _name = TextEditingController();
  final _activity = TextEditingController();
  final _description = TextEditingController();
  final _price = TextEditingController();
  final _total = TextEditingController();
  final _min = TextEditingController(text: '4');
  final _max = TextEditingController(text: '8');
  final _reserved = TextEditingController(text: '0');

  models.Category? _category;
  String? _cover;

  /// Live: a device photo for the cover, uploaded once the session has an
  /// id (the object path contains it, uploads.md) and attached with PATCH.
  PickedImage? _coverImage;
  late DateTime _start;
  late DateTime _end;
  PickedLocation? _location;
  int _feeIndex = 0;
  int _privacyIndex = 0;
  bool _autoCancel = false;

  /// Hours before the start the host picked; null until they pick one.
  int? _deadlineHours;

  final Map<String, String> _errors = {};

  /// The fields that can show an error, in screen order, so submitting
  /// scrolls to the first one. 'total' is the split total's price field.
  final Map<String, GlobalKey> _fieldKeys = {
    for (final k in const [
      'name',
      'category',
      'activity',
      'start',
      'end',
      'location',
      'price',
      'total',
      'min',
      'max',
      'reserved',
      'deadline',
    ])
      k: GlobalKey(),
  };
  bool _loading = false;
  Object? _loadError;
  bool _busy = false;
  String? _subtitle;
  Map<String, Object?> _initial = const {};

  @override
  void initState() {
    super.initState();
    // Default: tomorrow 19:00-21:00 in Asia/Jakarta.
    final j = toJakarta(tikumNow());
    _start = DateTime.utc(
      j.year,
      j.month,
      j.day + 1,
      19,
    ).subtract(jakartaOffset);
    _end = _start.add(const Duration(hours: 2));

    final sourceId = widget.draftId ?? widget.hostAgainId;
    if (sourceId == null) {
      _initial = _body();
    } else {
      _loading = true;
      _load(sourceId);
    }
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _activity,
      _description,
      _price,
      _total,
      _min,
      _max,
      _reserved,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------ data

  Future<void> _load(String id) async {
    try {
      final session = await ref.read(sessionProvider(id).future);
      // Live Host again: the old cover's path is in the old session's
      // folder, which the new session can't use (uploads.md), so the photo
      // is copied: downloaded here, uploaded once the new session exists.
      final uploader = widget.draftId == null
          ? ref.read(mediaUploaderProvider)
          : null;
      final coverUrl = session.coverPhotoUrl;
      final coverCopy = uploader == null || coverUrl == null
          ? null
          : await uploader.fetchImage(coverUrl);
      if (!mounted) return;
      setState(() {
        _prefill(session, hostAgain: widget.draftId == null);
        if (uploader != null) {
          _cover = null;
          _coverImage = coverCopy;
        }
        _loading = false;
        _initial = _body();
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e;
      });
    }
  }

  void _prefill(models.Session s, {required bool hostAgain}) {
    _name.text = s.name;
    _category = s.hasCategory ? s.category : null;
    _activity.text = s.customCategory ?? '';
    _cover = s.coverPhotoPath;
    _description.text = s.description;
    if (s.hasLocation) {
      _location = PickedLocation(
        placeName: s.placeName,
        address: s.address,
        area: s.area,
        locationNote: s.locationNote,
        placeId: s.placeId,
        location: s.location,
      );
    }

    // A draft without times (none chosen, or its start has passed) keeps
    // the default times.
    if (s.hasTime) {
      var duration = s.endTime.difference(s.startTime);
      if (duration <= Duration.zero) duration = const Duration(hours: 2);
      var start = s.startTime;
      if (hostAgain) {
        // Same weekday and time, the first week that is at least 1 hour
        // away (app-structure.md § Host again).
        while (isStartTooSoon(start)) {
          start = start.add(const Duration(days: 7));
        }
        _subtitle = 'From ${s.name}, ${shortDateLabel(s.startTime)}';
      }
      _start = start;
      _end = start.add(duration);
    }

    final feeIndex = _feeTypes.indexOf(s.feeType);
    _feeIndex = feeIndex < 0 ? 0 : feeIndex;
    final amount = s.feeAmount > 0 ? '${s.feeAmount}' : '';
    if (s.isPerPerson) _price.text = amount;
    if (s.isSplitTotal) _total.text = amount;
    _min.text = '${s.minParticipants}';
    _max.text = '${s.maxParticipants}';
    _reserved.text = '${s.reservedSlots}';
    final privacyIndex = _privacies.indexOf(s.privacy);
    _privacyIndex = privacyIndex < 0 ? 0 : privacyIndex;
    _autoCancel = s.autoCancel;
    if (s.hasTime) {
      final hours = s.startTime.difference(s.confirmationDeadline).inHours;
      // Hours that would put the deadline in the past (e.g. Host again on
      // the source's weekday, hours before its start) give the default.
      final passed = _start
          .subtract(Duration(hours: hours))
          .isBefore(tikumNow());
      _deadlineHours = _deadlineOptions.contains(hours) && !passed
          ? hours
          : null;
    }
  }

  bool get _isOthers => _category?.slug == _othersSlug;

  int? _fee() => switch (_feeTypes[_feeIndex]) {
    'per_person' => parseRupiah(_price.text),
    'split_total' => parseRupiah(_total.text),
    _ => 0,
  };

  /// The picked hours, else the default (app-structure.md § Create
  /// session): 24 for a start at least 48 hours away, else 1.
  int get _deadlineHoursOrDefault =>
      _deadlineHours ??
      (_start.difference(tikumNow()) >= const Duration(hours: 48) ? 24 : 1);

  DateTime get _deadline =>
      _start.subtract(Duration(hours: _deadlineHoursOrDefault));

  /// The `sessions` columns for POST /sessions (create or draft).
  Map<String, Object?> _body() {
    final location = _location;
    return {
      'category_id': _category?.id,
      'custom_category': _isOthers ? _blank(_activity.text) : null,
      'area_id': location?.area.id,
      'name': _blank(_name.text),
      'description': _blank(_description.text),
      'cover_photo_path': _cover,
      'start_time': jakartaIso(_start),
      'end_time': jakartaIso(_end),
      'place_name': location?.placeName,
      'address': location == null ? null : _blank(location.address),
      'location_note': location?.locationNote,
      'place_id': location?.placeId,
      'location': switch (location?.location) {
        final l? => models.geoPointToJson(l),
        null => null,
      },
      'fee_type': _feeTypes[_feeIndex],
      'fee_amount': _fee() ?? 0,
      'min_participants': int.tryParse(_min.text.trim()),
      'max_participants': int.tryParse(_max.text.trim()),
      'reserved_slots': int.tryParse(_reserved.text.trim()) ?? 0,
      'privacy': _privacies[_privacyIndex],
      'auto_cancel': _autoCancel,
      'confirmation_deadline': jakartaIso(_deadline),
    };
  }

  bool get _hasChanges => !mapEquals(_body(), _initial);

  /// The rules the API checks on publishing (sessions.md § Validation for
  /// `status: "open"`).
  Map<String, String> _validate() {
    final e = <String, String>{};
    final name = _name.text.trim();
    if (name.isEmpty) {
      e['name'] = 'Give your session a name';
    } else if (name.length > 80) {
      e['name'] = 'Use 80 characters or fewer.';
    }
    if (_category == null) {
      e['category'] = 'Choose a category so people can find it';
    } else if (_isOthers) {
      final activity = _activity.text.trim();
      if (activity.isEmpty) {
        e['activity'] = 'Name the activity, e.g. Camping';
      } else if (activity.length > 30) {
        e['activity'] = 'Use 30 characters or fewer.';
      }
    }
    if (_location == null) e['location'] = 'Add where the session happens';

    final now = tikumNow();
    if (isStartTooSoon(_start)) e['start'] = startTooSoonMessage;
    if (!_end.isAfter(_start)) {
      e['end'] = 'The end time must be after the start time.';
    }

    final min = int.tryParse(_min.text.trim());
    final max = int.tryParse(_max.text.trim());
    final reservedText = _reserved.text.trim();
    final reserved = reservedText.isEmpty ? 0 : int.tryParse(reservedText);
    if (min == null || min < 2) {
      e['min'] = 'The minimum must be at least 2.';
    }
    if (max == null || max < 1) {
      e['max'] = 'Enter the maximum number of people.';
    } else if (max > 100) {
      e['max'] = 'The maximum is 100.';
    }
    if (min != null &&
        max != null &&
        !e.containsKey('min') &&
        !e.containsKey('max') &&
        min > max) {
      e['min'] = "The minimum can't be more than the maximum.";
    }
    if (reserved == null || reserved < 0) {
      e['reserved'] = 'Enter a number of spots, or 0.';
    } else if (max != null && max >= 1 && reserved >= max) {
      e['reserved'] =
          'Reserved spots must leave room for you and other participants.';
    }

    if (_feeTypes[_feeIndex] != 'free') {
      final fee = _fee();
      if (fee == null || fee < 1000) {
        e['price'] = 'Enter a price of at least Rp1.000.';
      }
    }

    if (e['start'] == null && !_deadline.isAfter(now)) {
      e['deadline'] =
          'The confirmation deadline has already passed. Pick a later time.';
    }
    return e;
  }

  // ------------------------------------------------------------ actions

  void _clearError(String key) {
    if (_errors.containsKey(key)) setState(() => _errors.remove(key));
  }

  /// Scrolls the first field with an error into view.
  void _scrollToFirstError() {
    final fee = _feeTypes[_feeIndex];
    unawaited(
      scrollToFirstError(context, [
        for (final MapEntry(:key, :value) in _fieldKeys.entries)
          (
            switch (key) {
              'price' => fee == 'per_person' && _errors.containsKey('price'),
              'total' => fee == 'split_total' && _errors.containsKey('price'),
              _ => _errors.containsKey(key),
            },
            value,
          ),
      ]),
    );
  }

  Future<void> _create() async {
    if (_busy) return;
    final errors = _validate();
    setState(() {
      _errors
        ..clear()
        ..addAll(errors);
    });
    if (errors.isNotEmpty) {
      _scrollToFirstError();
      return;
    }

    setState(() => _busy = true);
    try {
      final session = await ref
          .read(hostActionsProvider)
          .create(_body(), draftId: widget.draftId);
      // The session exists now: leave Create even if the cover fails, so
      // tapping Create again can't publish a second one.
      final coverError = await _tryAttachCover(session);
      if (!mounted) return;
      context.go('/session/${session.id}');
      showTikumToast(
        context,
        coverError ??
            (session.isFriendOnly
                // Friend-only sessions have no link to share.
                ? 'Session created. Invite friends from Manage participants '
                      'to fill your slots.'
                : 'Session created. Share the invite link to fill your slots.'),
      );
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errors.addAll(sessionFieldErrors(e.issues));
      });
      _scrollToFirstError();
      showTikumToast(context, e.message);
    }
  }

  void _leave() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  Future<void> _onClose() async {
    if (_busy) return;
    if (_loading || _loadError != null || !_hasChanges) {
      _leave();
      return;
    }
    final choice = await showTikumDialog<_LeaveChoice>(
      context,
      builder: (_) => const _LeaveDialog(),
    );
    if (!mounted) return;
    if (choice == _LeaveChoice.delete) {
      _leave();
    } else if (choice == _LeaveChoice.save) {
      setState(() => _busy = true);
      try {
        final draft = await ref
            .read(hostActionsProvider)
            .saveDraft(_body(), draftId: widget.draftId);
        final coverError = await _tryAttachCover(draft);
        if (!mounted) return;
        _leave();
        if (coverError != null) showTikumToast(context, coverError);
      } on TikumApiException catch (e) {
        if (!mounted) return;
        setState(() => _busy = false);
        showTikumToast(context, e.message);
      }
    }
  }

  Future<DateTime?> _pickDateTime(DateTime current) async {
    final j = toJakarta(current);
    final today = toJakarta(tikumNow());
    final first = DateTime(today.year, today.month, today.day);
    final last = first.add(const Duration(days: 365));
    var initial = DateTime(j.year, j.month, j.day);
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;

    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: j.hour, minute: j.minute),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (time == null) return null;
    return DateTime.utc(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    ).subtract(jakartaOffset);
  }

  Future<void> _pickStart() async {
    final picked = await _pickDateTime(_start);
    if (picked == null || !mounted) return;
    setState(() {
      var duration = _end.difference(_start);
      if (duration <= Duration.zero) duration = const Duration(hours: 2);
      _start = picked;
      _end = picked.add(duration);
      _errors
        ..remove('start')
        ..remove('end')
        ..remove('deadline');
    });
  }

  Future<void> _pickEnd() async {
    final picked = await _pickDateTime(_end);
    if (picked == null || !mounted) return;
    setState(() {
      _end = picked;
      _errors.remove('end');
    });
  }

  Future<void> _pickCategory() async {
    List<models.Category> categories;
    try {
      categories = await ref.read(categoriesProvider.future);
    } on Object {
      return;
    }
    if (!mounted) return;
    final picked = await showTikumSheet<models.Category>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Choose a category',
        showCancel: false,
        children: [
          _SheetList(
            children: [
              for (final c in categories)
                TikumAreaRow(
                  name: c.name,
                  detail: c.activities,
                  selected: c.id == _category?.id,
                  onTap: () => Navigator.of(sheetContext).pop(c),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _category = picked;
      _errors.remove('category');
    });
  }

  /// Uploads [_coverImage] for [session] (purpose session_cover) and sets
  /// it with PATCH /sessions/{id}. Returns the message to show when that
  /// fails, null otherwise.
  Future<String?> _tryAttachCover(models.Session session) async {
    final image = _coverImage;
    final uploader = ref.read(mediaUploaderProvider);
    if (image == null || uploader == null) return null;
    try {
      final path = await uploader.upload(
        image,
        purpose: 'session_cover',
        fields: {'session_id': session.id},
      );
      _coverImage = null;
      await ref.read(hostActionsProvider).update(session.id, {
        'cover_photo_path': path,
      });
      return null;
    } on TikumApiException catch (e) {
      return "Saved, but the cover photo wasn't added: ${e.message}";
    }
  }

  /// Live: a cover from the device (or none).
  Future<void> _pickDeviceCover(MediaUploader uploader) async {
    final hasCover = _cover != null || _coverImage != null;
    final remove = await showTikumSheet<bool>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Cover photo',
        children: [
          TikumSheetActionRow(
            icon: TikumIcons.image,
            label: 'Choose from device',
            onTap: () => Navigator.of(sheetContext).pop(false),
          ),
          if (hasCover)
            TikumSheetActionRow(
              icon: TikumIcons.trash,
              label: 'Remove photo',
              tone: TikumTone.alert,
              onTap: () => Navigator.of(sheetContext).pop(true),
            ),
        ],
      ),
    );
    if (remove == null || !mounted) return;
    if (remove) {
      setState(() {
        _cover = null;
        _coverImage = null;
      });
      return;
    }
    final image = await uploader.pickImage();
    if (image == null || !mounted) return;
    setState(() {
      _coverImage = image;
      _cover = null;
    });
  }

  Future<void> _pickCover() async {
    final uploader = ref.read(mediaUploaderProvider);
    if (uploader != null) return _pickDeviceCover(uploader);
    final categories = ref.read(categoriesProvider).value ?? const [];
    final images = [..._sessionImages, for (final c in categories) c.imagePath];
    // '' = remove the photo.
    final picked = await showTikumSheet<String>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Cover photo',
        showCancel: false,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.5,
            ),
            child: GridView.count(
              shrinkWrap: true,
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                for (final path in images)
                  _CoverTile(
                    path: path,
                    selected: path == _cover,
                    onTap: () => Navigator.of(sheetContext).pop(path),
                  ),
              ],
            ),
          ),
          TikumSheetActionRow(
            icon: TikumIcons.trash,
            label: 'Remove photo',
            tone: TikumTone.alert,
            onTap: _cover == null
                ? null
                : () => Navigator.of(sheetContext).pop(''),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _cover = picked.isEmpty ? null : picked);
  }

  Future<void> _pickLocation() async {
    final picked = await context.push<PickedLocation>(
      '/create/location',
      extra: _location,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _location = picked;
      _errors.remove('location');
    });
  }

  Future<void> _pickDeadline() async {
    final picked = await showTikumSheet<int>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Confirmation deadline',
        showCancel: false,
        children: [
          _SheetList(
            children: [
              for (final h in _deadlineOptions)
                TikumAreaRow(
                  name: _deadlineLabel(h),
                  selected: h == _deadlineHoursOrDefault,
                  onTap: () => Navigator.of(sheetContext).pop(h),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _deadlineHours = picked;
      _errors.remove('deadline');
    });
  }

  // ------------------------------------------------------------ view

  /// "Rp50k–100k per person" for a split total, or null when the total or
  /// the participant numbers are missing.
  String? _splitRange() {
    final total = parseRupiah(_total.text);
    final min = int.tryParse(_min.text.trim());
    final max = int.tryParse(_max.text.trim());
    if (total == null || total <= 0 || min == null || max == null) {
      return null;
    }
    if (min < 1 || max < min) return null;
    final low = total ~/ max;
    final high = total ~/ min;
    if (low == high) return '${formatRupiahShort(low)} per person';
    return '${formatRupiahShort(low)}–'
        '${formatRupiahShort(high).substring(2)} per person';
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_loading) {
      body = const Center(
        child: CircularProgressIndicator(color: TikumColors.accent),
      );
    } else if (_loadError != null) {
      body = const SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load this session",
        ),
      );
    } else {
      body = _buildForm();
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onClose();
      },
      child: Scaffold(
        appBar: TikumPageHeader(
          title: 'Create session',
          subtitle: _subtitle,
          leading: TikumHeaderLeading.close,
          onLeading: _onClose,
        ),
        body: body,
        bottomNavigationBar: (_loading || _loadError != null)
            ? null
            : TikumActionBar(
                primaryLabel: 'Create session',
                onPrimary: _busy ? null : _create,
              ),
      ),
    );
  }

  Widget _buildForm() {
    final muted11 = TikumText.body11.copyWith(color: context.colors.inkMuted);
    final location = _location;
    final cover = _cover;
    final split = _feeIndex == 2 ? _splitRange() : null;
    final minForText = int.tryParse(_min.text.trim()) ?? 4;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            'Fields marked * are required',
            style: TikumText.body12.copyWith(color: context.colors.inkMuted),
          ),
          SessionPickerField(
            label: 'Cover photo (optional)',
            value: cover == null && _coverImage == null ? null : 'Change photo',
            hint: 'Add a photo',
            leading: _coverImage != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.memory(
                      _coverImage!.bytes,
                      width: 28,
                      height: 28,
                      fit: BoxFit.cover,
                    ),
                  )
                : cover == null
                ? TikumIcon(
                    TikumIcons.image,
                    size: 18,
                    color: context.colors.inkMuted,
                  )
                : ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.asset(
                      cover,
                      width: 28,
                      height: 28,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => SizedBox(
                        width: 28,
                        height: 28,
                        child: ColoredBox(color: context.colors.surfaceMuted),
                      ),
                    ),
                  ),
            onTap: _pickCover,
          ),
          TikumTextField(
            key: _fieldKeys['name'],
            label: 'Session name *',
            hint: 'e.g. Badminton Doubles',
            controller: _name,
            errorText: _errors['name'],
            textInputAction: TextInputAction.next,
            onChanged: (_) => _clearError('name'),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SessionPickerField(
                key: _fieldKeys['category'],
                label: 'Category *',
                value: _category?.name,
                hint: 'Choose a category',
                errorText: _errors['category'],
                onTap: _pickCategory,
              ),
              TikumReveal(
                visible: _isOthers,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TikumTextField(
                    key: _fieldKeys['activity'],
                    label: 'Activity',
                    hint: 'e.g. Camping',
                    helperText:
                        'Shown instead of Others on cards and the session '
                        'page',
                    controller: _activity,
                    errorText: _errors['activity'],
                    onChanged: (_) => _clearError('activity'),
                  ),
                ),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SessionPickerField(
                  key: _fieldKeys['start'],
                  label: 'Start time *',
                  value: dayTimeLabel(_start),
                  errorText: _errors['start'],
                  onTap: _pickStart,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SessionPickerField(
                  key: _fieldKeys['end'],
                  label: 'End time *',
                  value: dayTimeLabel(_end),
                  errorText: _errors['end'],
                  onTap: _pickEnd,
                ),
              ),
            ],
          ),
          SessionPickerField(
            key: _fieldKeys['location'],
            label: 'Location *',
            value: location?.placeName,
            subValue: location?.area.name,
            hint: 'Search a place or drop a pin',
            errorText: _errors['location'],
            onTap: _pickLocation,
          ),
          TikumTextField(
            label: 'Description',
            hint: 'What will you do and what should people bring?',
            controller: _description,
            multiline: true,
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 5,
                children: [
                  const SessionFormLabel('Fee type'),
                  TikumSegmentedControl(
                    segments: const ['Free', 'Per person', 'Split total'],
                    selectedIndex: _feeIndex,
                    onChanged: (i) => setState(() {
                      _feeIndex = i;
                      _errors.remove('price');
                    }),
                  ),
                ],
              ),
              TikumReveal(
                visible: _feeIndex == 1,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TikumTextField(
                    key: _fieldKeys['price'],
                    label: 'Price per person *',
                    hint: 'Rp50k',
                    controller: _price,
                    keyboardType: TextInputType.number,
                    errorText: _errors['price'],
                    onChanged: (_) => _clearError('price'),
                  ),
                ),
              ),
              TikumReveal(
                visible: _feeIndex == 2,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TikumTextField(
                        key: _fieldKeys['total'],
                        label: 'Total cost *',
                        hint: 'Rp400k',
                        controller: _total,
                        keyboardType: TextInputType.number,
                        errorText: _errors['price'],
                        onChanged: (_) =>
                            setState(() => _errors.remove('price')),
                      ),
                      // Only its appearance animates; the range follows
                      // each keystroke.
                      TikumReveal(
                        visible: split != null,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: split == null
                              ? const SizedBox.shrink()
                              : TikumCallout(
                                  title: split,
                                  body:
                                      'The final price follows the final '
                                      'participant count.',
                                ),
                        ),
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
                child: TikumTextField(
                  key: _fieldKeys['min'],
                  label: 'Min participants',
                  controller: _min,
                  keyboardType: TextInputType.number,
                  errorText: _errors['min'],
                  onChanged: (_) => setState(() => _errors.remove('min')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TikumTextField(
                  key: _fieldKeys['max'],
                  label: 'Max participants',
                  controller: _max,
                  keyboardType: TextInputType.number,
                  errorText: _errors['max'],
                  onChanged: (_) => setState(() {
                    _errors
                      ..remove('max')
                      ..remove('min')
                      ..remove('reserved');
                  }),
                ),
              ),
            ],
          ),
          TikumTextField(
            key: _fieldKeys['reserved'],
            label: 'Reserved spots',
            controller: _reserved,
            keyboardType: TextInputType.number,
            helperText:
                'People joining outside Tikum count toward min and '
                'max.',
            errorText: _errors['reserved'],
            onChanged: (_) => _clearError('reserved'),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 5,
            children: [
              const SessionFormLabel('Privacy'),
              TikumSegmentedControl(
                segments: const ['Open', 'Request', 'Friend only'],
                selectedIndex: _privacyIndex,
                onChanged: (i) => setState(() => _privacyIndex = i),
              ),
              Text(
                'Open: anyone can join.  Request: you approve each person.  '
                'Friend only: only your friends can see and join.',
                style: muted11,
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
          SessionPickerField(
            key: _fieldKeys['deadline'],
            label: 'Confirmation deadline',
            value: _deadlineLabel(_deadlineHoursOrDefault),
            errorText: _errors['deadline'],
            onTap: _pickDeadline,
          ),
        ],
      ),
    );
  }
}

/// Option rows separated by dividers, scrollable when the sheet is short.
class _SheetList extends StatelessWidget {
  const _SheetList({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.6,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const TikumDivider(),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Square cover photo choice; the selected one has an Accent frame.
class _CoverTile extends StatelessWidget {
  const _CoverTile({
    required this.path,
    required this.selected,
    required this.onTap,
  });

  final String path;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: 'Cover photo',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                path,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    ColoredBox(color: context.colors.surfaceMuted),
              ),
              if (selected)
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: TikumColors.accent, width: 3),
                  ),
                  // On the photo, so it keeps the light check in both modes.
                  child: const Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: EdgeInsets.all(4),
                      child: TikumIcon(
                        TikumIcons.check,
                        size: 16,
                        color: TikumColors.onColor,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Figma 6d: "Leave without creating?".
class _LeaveDialog extends StatelessWidget {
  const _LeaveDialog();

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final maxWidth = media.size.width - 32;
    final width = maxWidth < 348 ? maxWidth : 348.0;
    void choose(_LeaveChoice c) => Navigator.of(context).pop(c);

    return SafeArea(
      child: Center(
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
                    'Leave without creating?',
                    style: TikumText.title18Bold,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Save it as a draft to finish later.',
                    style: TikumText.body14.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TikumButton(
                          label: 'Delete',
                          variant: TikumButtonVariant.secondaryDestructive,
                          onPressed: () => choose(_LeaveChoice.delete),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TikumButton(
                          label: 'Save as draft',
                          onPressed: () => choose(_LeaveChoice.save),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: TikumTextButton(
                      label: 'Keep editing',
                      onPressed: () => choose(_LeaveChoice.keep),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
