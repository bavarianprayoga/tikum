import 'dart:async' show unawaited;
import 'dart:convert' show jsonEncode;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'my_sessions_screen.dart' show newSessionProvider;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/clock.dart';
import '../../core/api/api_client.dart' show apiErrorCopy;
import '../../core/api/media_uploader.dart';
import '../../core/api/tikum_api.dart' show ApiIssue;
import '../../core/models/models.dart' as models show Session, geoPointToJson;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/image.dart' show isNetworkImagePath;
import '../../core/widgets/photo_sheet.dart';
import 'create_widgets.dart';
import 'host_pickers.dart' show deadlineHourOptions;
import 'session_detail_screen.dart' show SessionRouteExtra;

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

/// Under a field the API refused (`400 VALIDATION_FAILED`); its own message
/// is English for developers and isn't shown (conventions.md § Errors).
const String apiFieldError = 'Check this field';

/// `400 VALIDATION_FAILED` issues as Create and Edit session field errors,
/// keyed by the form field that holds the body field each issue names
/// (architecture.md § API client).
Map<String, String> sessionFieldErrors(List<ApiIssue> issues) => {
  for (final issue in issues)
    ?switch (issue.path.firstOrNull) {
      'name' => 'name',
      'description' => 'description',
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

/// Create session: one page, the required fields first and the rarely
/// changed ones folded under More options (app-structure.md § Create
/// session; Figma 6a, 6b, 6c, 6i, 6l). With [draftId] it opens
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
  late final SessionForm _form;

  String? _cover;

  /// The new session's id, the same each time this form is sent
  /// (sessions.md § Repeating a create).
  final String _newId = const Uuid().v4();

  /// Live: a device photo for the cover, uploaded just before the session
  /// is saved, and its path once it's up (uploads.md).
  PickedImage? _coverImage;
  String? _coverPath;

  /// A draft's stored cover and its URL, which the header shows while
  /// [_cover] is still that path (it's no app asset).
  String? _savedCover;
  String? _savedCoverUrl;

  // Keep server rejections until the relevant field changes. Local errors
  // are derived from the current values, including dependent fields.
  final Map<String, String> _apiErrors = {};
  final Set<String> _touched = {};

  bool _loading = false;
  Object? _loadError;
  bool _busy = false;

  /// Create also uploads a cover photo: the button fills as it goes up
  /// instead of showing a spinner.
  bool _hasUpload = false;
  double _coverProgress = 0;

  /// Create session was sent before: its answer may have been lost, so the
  /// session may be published already.
  bool _createTried = false;

  /// The session exists: the button shows its check before the page leaves.
  bool _created = false;
  Map<String, Object?> _initial = const {};

  @override
  void initState() {
    super.initState();
    // Default: tomorrow 19:00-21:00 in Asia/Jakarta.
    final j = toJakarta(tikumNow());
    final start = DateTime.utc(
      j.year,
      j.month,
      j.day + 1,
      19,
    ).subtract(jakartaOffset);
    _form = SessionForm(start: start, end: start.add(const Duration(hours: 2)));

    final sourceId = widget.draftId ?? widget.hostAgainId;
    if (sourceId == null) {
      _initial = _body(draft: true);
    } else {
      _loading = true;
      _load(sourceId);
    }
  }

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ data

  Future<void> _load(String id) async {
    try {
      final session = await readAnswer(ref, sessionProvider(id).future);
      // Live Host again: the old cover's path is in the old session's
      // folder, which the new session can't use (uploads.md), so the photo
      // is copied: downloaded here, uploaded as the new session is created.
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
        _initial = _body(draft: true);
        _initialCoverImage = _coverImage;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e;
      });
    }
  }

  void _loadAgain(String id) {
    ref.invalidate(sessionProvider(id));
    setState(() {
      _loading = true;
      _loadError = null;
    });
    _load(id);
  }

  void _prefill(models.Session s, {required bool hostAgain}) {
    _form.fill(s);
    _cover = s.coverPhotoPath;
    _savedCover = s.coverPhotoPath;
    _savedCoverUrl = s.coverPhotoUrl;
    // A draft without times (none chosen, or its start has passed) opens
    // with the date and time cleared (app-structure.md § Drafts); picking
    // a day starts from the default time.
    if (!s.hasTime) return;
    var duration = s.endTime.difference(s.startTime);
    if (duration <= Duration.zero) duration = const Duration(hours: 2);
    if (hostAgain) {
      // Same weekday and time, the first week that is at least 1 hour
      // away (app-structure.md § Host again).
      while (isStartTooSoon(_form.start)) {
        _form.start = _form.start.add(const Duration(days: 7));
      }
    }
    _form.end = _form.start.add(duration);

    final hours = s.startTime.difference(s.confirmationDeadline).inHours;
    // Hours that would put the deadline in the past (e.g. Host again on
    // the source's weekday, hours before its start) give the default.
    final passed = _form.start
        .subtract(Duration(hours: hours))
        .isBefore(tikumNow());
    if (deadlineHourOptions.contains(hours) && !passed) {
      _form.pickedDeadlineHours = hours;
    }
  }

  /// The `sessions` columns for POST /sessions (create or [draft]). A draft
  /// is saved without a deadline until the host picks one, so it reopens
  /// with the default for its start.
  Map<String, Object?> _body({bool draft = false}) {
    final location = _form.location;
    return {
      'category_id': _form.category?.id,
      'custom_category': _form.isOthers ? _blank(_form.activity.text) : null,
      'area_id': location?.area.id,
      'name': _blank(_form.name.text),
      'description': _blank(_form.description.text),
      'cover_photo_path': _cover,
      'start_time': _form.noTime ? null : jakartaIso(_form.start),
      'end_time': _form.noTime ? null : jakartaIso(_form.end),
      'place_name': location?.placeName,
      'address': location == null ? null : _blank(location.address),
      'location_note': location?.locationNote,
      'place_id': location?.placeId,
      'location': switch (location?.location) {
        final l? => models.geoPointToJson(l),
        null => null,
      },
      'fee_type': _form.feeType,
      'fee_amount': _form.feeAmount ?? 0,
      'min_participants': int.tryParse(_form.min.text.trim()),
      'max_participants': int.tryParse(_form.max.text.trim()),
      'reserved_slots': int.tryParse(_form.reserved.text.trim()) ?? 0,
      'privacy': _form.privacy,
      'auto_cancel': _form.autoCancel,
      'confirmation_deadline':
          _form.noTime || (draft && _form.pickedDeadlineHours == null)
          ? null
          : jakartaIso(_form.deadline),
    };
  }

  /// [_initial]'s device photo: a picked one isn't in the body until it's
  /// uploaded. The body is compared as JSON, since `location` is a new map
  /// each time, and as a draft, whose deadline tells a picked one from the
  /// default.
  PickedImage? _initialCoverImage;

  bool get _hasChanges =>
      !identical(_coverImage, _initialCoverImage) ||
      jsonEncode(_body(draft: true)) != jsonEncode(_initial);

  /// The rules the API checks on publishing (sessions.md § Validation for
  /// `status: "open"`). A [draft] may leave fields empty and start at any
  /// time, so it gets only the rules the API checks on a draft too: the
  /// lengths, the numbers, the end after the start, the minimum within the
  /// maximum and room beside the reserved spots.
  Map<String, String> _validate({bool draft = false}) {
    final e = <String, String>{};
    final name = _form.name.text.trim();
    if (name.isEmpty) {
      if (!draft) e['name'] = 'Give your session a name';
    } else if (name.length > 80) {
      e['name'] = sessionNameTooLongMessage;
    }
    if (_form.category == null) {
      if (!draft) e['category'] = 'Choose a category so people can find it';
    } else if (_form.isOthers) {
      final activity = _form.activity.text.trim();
      if (activity.isEmpty) {
        if (!draft) e['activity'] = 'Name the activity, e.g. Camping';
      } else if (activity.length > 30) {
        e['activity'] = activityTooLongMessage;
      }
    }
    if (!draft && _form.location == null) {
      e['location'] = 'Add where the session happens';
    }

    final now = tikumNow();
    if (_form.noTime) {
      if (!draft) e['start'] = 'Choose a date and time';
    } else {
      if (!draft && isStartTooSoon(_form.start)) {
        e['start'] = startTooSoonMessage;
      }
      if (!_form.end.isAfter(_form.start)) e['end'] = endBeforeStartMessage;
    }

    final min = int.tryParse(_form.min.text.trim());
    final max = int.tryParse(_form.max.text.trim());
    final reservedText = _form.reserved.text.trim();
    final reserved = reservedText.isEmpty ? 0 : int.tryParse(reservedText);
    if (min == null ? !draft : min < 2) {
      e['min'] = minTooLowMessage;
    }
    if (max == null ? !draft : max < 1) {
      e['max'] = maxRequiredMessage;
    } else if (max != null && max > 100) {
      e['max'] = maxTooHighMessage;
    }
    if (min != null &&
        max != null &&
        !e.containsKey('min') &&
        !e.containsKey('max') &&
        min > max) {
      e['min'] = minAboveMaxMessage;
    }
    if (reserved == null || reserved < 0) {
      e['reserved'] = reservedRequiredMessage;
    } else if (max != null && max >= 1 && reserved >= max) {
      e['reserved'] = 'Reserve fewer spots to leave room for you and others';
    }

    if (!draft && _form.feeType != 'free') {
      final fee = _form.feeAmount;
      if (fee == null || fee < 1000) {
        e['price'] = priceTooLowMessage;
      }
    }

    if (!draft && e['start'] == null && !_form.deadline.isAfter(now)) {
      e['deadline'] = deadlinePassedMessage;
    }
    return e;
  }

  // ------------------------------------------------------------ actions

  void _touch(String key) => setState(() => _touched.add(key));

  void _edited(String field) => setState(() {
    _touched.add(field);
    // The amount of another fee type starts without an error.
    if (field == 'fee_type') _touched.remove('price');
    errorsClearedBy(field).forEach(_apiErrors.remove);
  });

  Map<String, String> _publishErrors() => {..._apiErrors, ..._validate()};

  void _showErrors(Map<String, String> errors) {
    setState(() => _touched.addAll(errors.keys));
    unawaited(
      scrollToSessionError(
        context,
        _form,
        errors,
        openMore: () => setState(() => _form.moreOpen = true),
      ),
    );
  }

  Future<void> _create() async {
    if (_busy) return;
    final errors = _publishErrors();
    if (errors.isNotEmpty) return _showErrors(errors);

    setState(() {
      _busy = true;
      _coverProgress = 0;
      _hasUpload =
          _coverImage != null &&
          _coverPath == null &&
          ref.read(mediaUploaderProvider) != null;
    });
    try {
      await _uploadCover(
        onProgress: (sent, total) {
          if (!mounted || total <= 0) return;
          setState(() => _coverProgress = (sent / total).clamp(0.0, 1.0));
        },
      );
      if (!mounted) return;
      _createTried = true;
      final session = await ref
          .read(hostActionsProvider)
          .create(_savedBody(), id: _newId, draftId: widget.draftId);
      if (!mounted) return;
      setState(() => _created = true);
      await Future<void>.delayed(TikumMotion.doneHold);
      if (!mounted) return;
      ref.read(newSessionProvider.notifier).remember(session.id);
      // The host view plays the published moment and its toast offers
      // Share or Invite friends. It draws the API's answer until the session
      // has loaded.
      context.go(
        '/session/${session.id}?created=1',
        extra: SessionRouteExtra(session: session),
      );
    } on SessionAlreadyCreated catch (e) {
      _openCreated(e.id);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      _refused(e);
      if (_apiErrors.isEmpty) showTikumToast(context, e.message);
    } finally {
      // Whatever failed, Close and Back work again. Once created, the page
      // is leaving and stays busy.
      if (mounted && !_created) setState(() => _busy = _hasUpload = false);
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
      await _saveDraft();
    }
  }

  /// Saves the form as a draft, then leaves. What the API refuses in a
  /// draft too stays on the form under its field, as on Create session,
  /// with the toast of the API's refusal.
  Future<void> _saveDraft() async {
    final errors = _validate(draft: true);
    if (errors.isNotEmpty) {
      _showErrors(errors);
      showTikumToast(context, apiErrorCopy['VALIDATION_FAILED']!);
      return;
    }
    setState(() => _busy = true);
    var saved = false;
    try {
      await _uploadCover();
      if (!mounted) return;
      await ref
          .read(hostActionsProvider)
          .saveDraft(
            _savedBody(draft: true),
            id: _newId,
            draftId: widget.draftId,
            createTried: _createTried,
          );
      if (!mounted) return;
      saved = true;
      _leave();
    } on SessionAlreadyCreated catch (e) {
      _openCreated(e.id);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      _refused(e);
      showTikumToast(context, e.message);
    } finally {
      if (mounted && !saved) setState(() => _busy = false);
    }
  }

  /// Shows the API's refusal under its fields. A cover it no longer finds
  /// (Storage drops unused files after a day) goes up again on the next try.
  void _refused(TikumApiException e) {
    if (e.code == 'INVALID_FILE_PATH') _coverPath = null;
    setState(() => _apiErrors.addAll(sessionFieldErrors(e.issues)));
    _showErrors(_apiErrors);
  }

  /// Leaves for the session an earlier Create stored, saying so. The last
  /// changes aren't in it.
  void _openCreated(String id) {
    if (!mounted) return;
    unawaited(
      toastAfterLeaving(
        Navigator.of(context),
        'This session was already created. Check the details.',
      ),
    );
    context.go('/session/$id');
  }

  /// [_body] with the uploaded cover, which replaces a draft's saved one.
  Map<String, Object?> _savedBody({bool draft = false}) => {
    ..._body(draft: draft),
    'cover_photo_path': ?_coverPath,
  };

  /// Uploads [_coverImage] for the session about to be saved, unless an
  /// earlier try did. When it fails nothing is saved, and the form stays
  /// open to try again or to remove the photo.
  Future<void> _uploadCover({UploadProgress? onProgress}) async {
    final image = _coverImage;
    final uploader = ref.read(mediaUploaderProvider);
    if (image == null || _coverPath != null || uploader == null) return;
    final fields = {'session_id': widget.draftId ?? _newId};
    _coverPath = uploader is ProgressMediaUploader
        ? await uploader.uploadWithProgress(
            image,
            purpose: 'session_cover',
            fields: fields,
            onProgress: onProgress,
          )
        : await uploader.upload(
            image,
            purpose: 'session_cover',
            fields: fields,
          );
  }

  /// Live: a cover from the camera or the device (or none).
  Future<void> _pickDeviceCover(MediaUploader uploader) async {
    final choice = await showPhotoSheet(
      context,
      title: 'Cover photo',
      canRemove: _cover != null || _coverImage != null,
    );
    if (choice == null || !mounted) return;
    if (choice == PhotoChoice.remove) {
      setState(() {
        _cover = null;
        _coverImage = null;
        _coverPath = null;
      });
      return;
    }
    final image = await pickPhoto(
      context,
      uploader,
      camera: choice == PhotoChoice.camera,
    );
    if (image == null || !mounted) return;
    setState(() {
      _coverImage = image;
      _coverPath = null;
    });
  }

  Future<void> _pickCover() async {
    // The cover on its way up is the one that gets saved.
    if (_busy) return;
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
              padding: const EdgeInsets.symmetric(vertical: TikumSpace.sm),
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

  // ------------------------------------------------------------ view

  @override
  Widget build(BuildContext context) {
    final errors = _publishErrors();
    final canSubmit = !_busy && errors.isEmpty;
    final Widget body;
    if (_loading) {
      body = Center(
        child: CircularProgressIndicator(color: context.colors.accent),
      );
    } else if (_loadError != null) {
      body = TikumLoadError(
        title: "Couldn't load this session",
        onRetry: () => _loadAgain((widget.draftId ?? widget.hostAgainId)!),
      );
    } else {
      body = _buildForm({
        for (final entry in errors.entries)
          if (_touched.contains(entry.key)) entry.key: entry.value,
      });
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onClose();
      },
      child: Scaffold(
        appBar: TikumPageHeader(
          title: 'Create session',
          leading: TikumHeaderLeading.close,
          onLeading: _onClose,
        ),
        body: body,
        bottomNavigationBar: (_loading || _loadError != null)
            ? null
            : TikumActionBar(
                primaryLabel: 'Create session',
                onPrimary: canSubmit ? _create : null,
                onInvalidPrimary: () => _showErrors(errors),
                primaryBusy: _busy && !_hasUpload && !_created,
                primaryDone: _created,
                primaryProgress: _busy && _hasUpload ? _coverProgress : null,
                primaryProgressLabel: _coverProgress == 0
                    ? 'Creating…'
                    : 'Adding your photo '
                          '${(_coverProgress * 100).round()}%',
              ),
      ),
    );
  }

  Widget _buildForm(Map<String, String> errors) {
    final cover = _cover;
    final coverImage = _coverImage;

    return SingleChildScrollView(
      padding: TikumInsets.pageAboveBar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CoverHeader(
            image: coverImage != null
                ? MemoryImage(coverImage.bytes)
                : cover != null
                ? switch (cover == _savedCover ? _savedCoverUrl : null) {
                    // A draft's uploaded cover is a Storage path.
                    final url? when isNetworkImagePath(url) => NetworkImage(
                      url,
                    ),
                    _ => AssetImage(cover),
                  }
                : switch (_form.category) {
                    final c? => AssetImage(c.imagePath),
                    null => null,
                  },
            chosen: cover != null || coverImage != null,
            onTap: _pickCover,
          ),
          const SizedBox(height: TikumSpace.lg),
          SessionFormFields(
            form: _form,
            errors: errors,
            onTouched: _touch,
            onEdited: _edited,
            onToggleMore: () =>
                setState(() => _form.moreOpen = !_form.moreOpen),
          ),
        ],
      ),
    );
  }
}

/// The cover as cards will show it: the chosen photo, else the category's
/// default image, else a blank with a photo icon. Tapping opens the cover
/// sheet.
class _CoverHeader extends StatelessWidget {
  const _CoverHeader({
    required this.image,
    required this.chosen,
    required this.onTap,
  });

  final ImageProvider? image;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final blank = ColoredBox(
      color: colors.surfaceMuted,
      child: Center(
        child: TikumIcon(TikumIcons.image, size: 28, color: colors.inkMuted),
      ),
    );
    final image = this.image;
    return Semantics(
      button: true,
      label: 'Cover photo',
      value: chosen ? 'Chosen' : 'Default',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 140,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (image == null)
                  blank
                else
                  Image(
                    image: image,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => blank,
                  ),
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          TikumIcon(TikumIcons.camera, size: 16),
                          const Text(
                            'Cover photo',
                            style: TikumText.body13Medium,
                          ),
                        ],
                      ),
                    ),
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
                    border: Border.all(color: context.colors.accent, width: 3),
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
                      child: const Text(
                        'Leave without creating?',
                        style: TikumText.title18Bold,
                      ),
                    ),
                    const SizedBox(height: TikumSpace.sm),
                    Text(
                      'Save it as a draft to finish later',
                      style: TikumText.body14.copyWith(
                        color: context.colors.inkMuted,
                      ),
                    ),
                    const SizedBox(height: TikumSpace.lg),
                    Row(
                      children: [
                        Expanded(
                          child: TikumButton(
                            label: 'Discard',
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
                    const SizedBox(height: TikumSpace.sm),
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
      ),
    );
  }
}
