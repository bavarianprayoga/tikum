import 'dart:async' show unawaited;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show initialsOf;
import '../../core/models/models.dart' show Me;
import '../../core/api/media_uploader.dart';
import '../../core/auth/auth_state.dart'
    show
        invalidUsernameMessage,
        isValidUsername,
        nameRequiredMessage,
        nameTooLongMessage,
        usernameRequiredMessage;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/photo_sheet.dart';

/// Bundled images offered by the sample photo picker (no gallery in sample
/// mode).
const List<String> _samplePhotos = [
  'assets/images/categories/sports.jpg',
  'assets/images/categories/games.jpg',
  'assets/images/categories/automotive.jpg',
];

/// Edit profile (Figma 2b): photo, name, username and interests. Leaving
/// with unsaved edits asks "Discard profile changes?".
class EditProfileScreen extends ConsumerWidget {
  const EditProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meAsync = ref.watch(meProvider);
    final me = meAsync.value;
    // Not on the device copy: saving sends every field.
    if (me == null || ref.read(meProvider.notifier).showsCopy) {
      return Scaffold(
        appBar: const TikumPageHeader(title: 'Edit profile'),
        body: meAsync.hasError
            ? TikumLoadError(
                title: "Couldn't load your profile",
                onRetry: () => ref.invalidate(meProvider),
                retrying: meAsync.isLoading,
              )
            : Center(
                child: CircularProgressIndicator(color: context.colors.accent),
              ),
      );
    }
    return _EditProfileForm(me: me);
  }
}

class _EditProfileForm extends ConsumerStatefulWidget {
  const _EditProfileForm({required this.me});

  final Me me;

  @override
  ConsumerState<_EditProfileForm> createState() => _EditProfileFormState();
}

class _EditProfileFormState extends ConsumerState<_EditProfileForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.me.name,
  );
  late final TextEditingController _username = TextEditingController(
    text: '@${widget.me.username}',
  );
  late String? _photoPath = widget.me.photoPath;

  /// A photo picked on the device (live), shown until saved.
  Uint8List? _photoBytes;
  bool _uploading = false;

  /// The photo being uploaded, shown under the progress layer; null once
  /// the upload ends (the previous photo shows again if it failed).
  Uint8List? _pendingBytes;

  /// How far the upload is, 0 to 1.
  double _progress = 0;
  late final List<String> _initialInterests = [
    for (final c in widget.me.interests) c.slug,
  ];
  late final List<String> _interests = List.of(_initialInterests);

  bool _nameTouched = false;
  bool _usernameTouched = false;
  String? _takenError;
  bool _saving = false;

  /// Saved: the button shows its check before the page closes.
  bool _done = false;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    super.dispose();
  }

  String get _handle => _username.text.trim().replaceFirst('@', '');

  String? get _nameError {
    final name = _name.text.trim();
    if (name.isEmpty) return nameRequiredMessage;
    return name.length > 50 ? nameTooLongMessage : null;
  }

  String? get _usernameError {
    final handle = _handle.toLowerCase();
    if (handle.isEmpty) return usernameRequiredMessage;
    return isValidUsername(handle) ? _takenError : invalidUsernameMessage;
  }

  bool get _valid => _nameError == null && _usernameError == null;

  void _showErrors() => setState(() => _nameTouched = _usernameTouched = true);

  bool get _dirty {
    final sortedNow = [..._interests]..sort();
    final sortedBefore = [..._initialInterests]..sort();
    return _uploading ||
        _name.text.trim() != widget.me.name ||
        _handle != widget.me.username ||
        _photoPath != widget.me.photoPath ||
        !listEquals(sortedNow, sortedBefore);
  }

  void _toggleInterest(String slug) {
    setState(() {
      if (!_interests.remove(slug)) _interests.add(slug);
    });
  }

  Future<void> _changePhoto() async {
    final uploader = ref.read(mediaUploaderProvider);
    if (uploader != null) return _changeDevicePhoto(uploader);
    final choice = await showTikumSheet<String>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Change photo',
        children: [
          for (final (i, path) in _samplePhotos.indexed)
            TikumSheetActionRow(
              icon: TikumIcons.image,
              label: 'Sample photo ${i + 1}',
              onTap: () => Navigator.of(sheetContext).pop(path),
            ),
          if (_photoPath != null)
            TikumSheetActionRow(
              icon: TikumIcons.trash,
              label: 'Remove photo',
              tone: TikumTone.alert,
              onTap: () => Navigator.of(sheetContext).pop(''),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    setState(() => _photoPath = choice.isEmpty ? null : choice);
  }

  /// Live: a photo from the camera or the device, uploaded to `avatars` (POST /uploads, purpose
  /// avatar); Save sends its path as photo_path.
  Future<void> _changeDevicePhoto(MediaUploader uploader) async {
    final choice = await showPhotoSheet(
      context,
      title: 'Change photo',
      canRemove: _photoPath != null,
    );
    if (choice == null || !mounted) return;
    if (choice == PhotoChoice.remove) {
      setState(() {
        _photoPath = null;
        _photoBytes = null;
      });
      return;
    }
    final image = await pickPhoto(
      context,
      uploader,
      camera: choice == PhotoChoice.camera,
      maxWidth: profilePhotoMaxWidth,
    );
    if (image == null || !mounted) return;
    // The picked photo shows at once under a dim layer with the upload's
    // progress; a failed upload brings the previous photo back.
    setState(() {
      _uploading = true;
      _pendingBytes = image.bytes;
      _progress = 0;
    });
    void onProgress(int sent, int total) {
      if (!mounted || total <= 0) return;
      setState(() => _progress = (sent / total).clamp(0.0, 1.0));
    }

    try {
      final path = uploader is ProgressMediaUploader
          ? await uploader.uploadWithProgress(
              image,
              purpose: 'avatar',
              onProgress: onProgress,
            )
          : await uploader.upload(image, purpose: 'avatar');
      if (!mounted) return;
      setState(() {
        _photoPath = path;
        _photoBytes = image.bytes;
        _pendingBytes = null;
        _progress = 1;
        _uploading = false;
      });
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _pendingBytes = null;
        _uploading = false;
      });
      showTikumToast(context, e.message);
    }
  }

  Future<void> _save() async {
    if (_saving || _uploading) return;
    if (!_valid) return _showErrors();
    final name = _name.text.trim();
    final handle = _handle.toLowerCase();
    setState(() => _saving = true);
    // Interests are picked by slug; PATCH /me takes category ids.
    final categories = ref.read(categoriesProvider).value ?? const [];
    final ids = <String, int>{
      for (final c in widget.me.interests) c.slug: c.id,
      for (final c in categories) c.slug: c.id,
    };
    try {
      await ref
          .read(settingsActionsProvider)
          .updateProfile(
            name: name,
            username: handle,
            photoPath: _photoPath,
            interestCategoryIds: [for (final slug in _interests) ?ids[slug]],
          );
      if (!mounted) return;
      setState(() => _done = true);
      await Future<void>.delayed(TikumMotion.doneHold);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      unawaited(toastAfterLeaving(navigator, 'Profile saved'));
      navigator.pop();
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        if (e.code == 'USERNAME_TAKEN' || e.message == usernameTakenError) {
          if (_handle.toLowerCase() == handle) {
            _usernameTouched = true;
            _takenError = e.message;
          }
        } else {
          showTikumToast(context, e.message);
        }
      });
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await showTikumDialog<bool>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: 'Discard profile changes?',
        body: "Your changes won't be saved",
        cancelLabel: 'Keep editing',
        confirmLabel: 'Discard',
        confirmVariant: TikumButtonVariant.secondaryDestructive,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop(false);
  }

  Widget _photo() {
    final pending = _pendingBytes;
    final Widget image;
    if (pending != null) {
      image = ClipOval(
        child: Image.memory(pending, width: 88, height: 88, fit: BoxFit.cover),
      );
    } else {
      image = _savedPhoto();
    }
    return SizedBox(
      width: 88,
      height: 88,
      child: Stack(
        fit: StackFit.expand,
        children: [
          image,
          // Appears at once while uploading, fades away (medium) after.
          IgnorePointer(
            child: AnimatedOpacity(
              key: const ValueKey('photo-upload-layer'),
              opacity: _uploading ? 1 : 0,
              duration: _uploading
                  ? Duration.zero
                  : TikumMotion.fadeOf(context, TikumMotion.medium),
              curve: TikumMotion.standard,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0x80000000),
                ),
                child: Center(
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: CircularProgressIndicator(
                      value: _progress,
                      strokeWidth: 3,
                      color: TikumColors.onColor,
                      backgroundColor: TikumColors.onColor.withValues(
                        alpha: 0.3,
                      ),
                      semanticsLabel: 'Uploading photo',
                      semanticsValue: '${(_progress * 100).round()}%',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _savedPhoto() {
    final bytes = _photoBytes;
    if (bytes != null && _photoPath != null) {
      return ClipOval(
        child: Image.memory(bytes, width: 88, height: 88, fit: BoxFit.cover),
      );
    }
    // The saved photo shows from its URL; a newly picked one from its asset.
    final path = _photoPath == widget.me.photoPath
        ? widget.me.photoUrl
        : _photoPath;
    return TikumAvatar(
      initialsOf(_name.text.trim().isEmpty ? widget.me.name : _name.text),
      size: 88,
      isSelf: true,
      photoUrl: path,
    );
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(categoriesProvider).value ?? const [];

    return PopScope(
      canPop: !_dirty || _done,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _confirmDiscard();
      },
      child: Scaffold(
        appBar: const TikumPageHeader(title: 'Edit profile'),
        body: SingleChildScrollView(
          padding: TikumInsets.pageAboveBar,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: TikumSpace.lg,
            children: [
              Center(
                child: Column(
                  spacing: TikumSpace.sm,
                  children: [
                    _photo(),
                    Semantics(
                      button: true,
                      child: InkWell(
                        onTap: _changePhoto,
                        borderRadius: BorderRadius.circular(8),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: 48),
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            child: Center(
                              widthFactor: 1,
                              child: Text(
                                'Change photo',
                                style: TikumText.body14Medium,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              TikumTextField(
                label: 'Name',
                controller: _name,
                errorText: _nameTouched ? _nameError : null,
                onTap: () => setState(() => _nameTouched = true),
                onChanged: (_) => setState(() => _nameTouched = true),
                textInputAction: TextInputAction.next,
              ),
              TikumTextField(
                label: 'Username',
                controller: _username,
                errorText: _usernameTouched ? _usernameError : null,
                onTap: () => setState(() => _usernameTouched = true),
                onChanged: (_) => setState(() {
                  _usernameTouched = true;
                  _takenError = null;
                }),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: TikumSpace.sm,
                children: [
                  Text(
                    'Interests',
                    style: TikumText.body13Medium.copyWith(
                      color: context.colors.inkMuted,
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in categories)
                        TikumChip(
                          label: c.name,
                          selected: _interests.contains(c.slug),
                          style: TikumChipStyle.category,
                          categorySlug: c.slug,
                          onTap: () => _toggleInterest(c.slug),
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
          onPrimary: _valid && !_saving && !_uploading ? _save : null,
          onInvalidPrimary: _uploading ? null : _showErrors,
          primaryBusy: _saving && !_done,
          primaryDone: _done,
        ),
      ),
    );
  }
}
