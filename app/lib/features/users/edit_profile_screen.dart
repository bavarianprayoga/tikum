import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show initialsOf;
import '../../core/models/models.dart' show Me;
import '../../core/api/media_uploader.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/image.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';

/// Bundled images offered by the sample photo picker (no gallery in sample
/// mode).
const List<String> _samplePhotos = [
  'assets/images/categories/sports.jpg',
  'assets/images/categories/games.jpg',
  'assets/images/categories/automotive.jpg',
];

/// Edit profile (Figma 2b): photo, name, username and interests. Leaving
/// with unsaved edits asks "Discard changes?". Pops true after saving.
class EditProfileScreen extends ConsumerWidget {
  const EditProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meAsync = ref.watch(meProvider);
    final me = meAsync.value;
    if (me == null) {
      return Scaffold(
        appBar: const TikumPageHeader(title: 'Edit profile'),
        body: meAsync.hasError
            ? const TikumEmptyState(
                icon: TikumIcons.alert,
                title: "Couldn't load your profile",
              )
            : const Center(
                child: CircularProgressIndicator(color: TikumColors.accent),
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
  late final List<String> _initialInterests = [
    for (final c in widget.me.interests) c.slug,
  ];
  late final List<String> _interests = List.of(_initialInterests);

  String? _nameError;
  String? _usernameError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(_changed);
    _username.addListener(_changed);
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  String get _handle => _username.text.trim().replaceFirst('@', '');

  bool get _dirty {
    final sortedNow = [..._interests]..sort();
    final sortedBefore = [..._initialInterests]..sort();
    return _name.text.trim() != widget.me.name ||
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

  /// Live: a device photo uploaded to `avatars` (POST /uploads, purpose
  /// avatar); Save sends its path as photo_path.
  Future<void> _changeDevicePhoto(MediaUploader uploader) async {
    final remove = await showTikumSheet<bool>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Change photo',
        children: [
          TikumSheetActionRow(
            icon: TikumIcons.image,
            label: 'Choose from device',
            onTap: () => Navigator.of(sheetContext).pop(false),
          ),
          if (_photoPath != null)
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
        _photoPath = null;
        _photoBytes = null;
      });
      return;
    }
    final image = await uploader.pickImage();
    if (image == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final path = await uploader.upload(image, purpose: 'avatar');
      if (!mounted) return;
      setState(() {
        _photoPath = path;
        _photoBytes = image.bytes;
        _uploading = false;
      });
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      showTikumToast(context, e.message);
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final handle = _handle.toLowerCase();
    setState(() {
      _nameError = name.isEmpty ? 'Enter your name.' : null;
      _usernameError = handle.isEmpty ? 'Enter a username.' : null;
    });
    if (_nameError != null || _usernameError != null) return;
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
            interestCategoryIds: [
              for (final slug in _interests) ?ids[slug],
            ],
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        if (e.code == 'USERNAME_TAKEN' || e.message == usernameTakenError) {
          _usernameError = e.message;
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
        title: 'Discard changes?',
        body: "Your edits to your profile won't be saved.",
        cancelLabel: 'Keep editing',
        confirmLabel: 'Discard',
        onConfirm: () => Navigator.of(dialogContext).pop(true),
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop(false);
  }

  Widget _photo() {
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
    if (path == null) {
      return TikumAvatar(
        initialsOf(_name.text.trim().isEmpty ? widget.me.name : _name.text),
        size: 88,
        isSelf: true,
      );
    }
    return ClipOval(
      child: tikumImage(
        path,
        width: 88,
        height: 88,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) =>
            TikumAvatar(widget.me.initials, size: 88, isSelf: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(categoriesProvider).value ?? const [];

    return PopScope(
      canPop: !_dirty || _saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        appBar: const TikumPageHeader(title: 'Edit profile'),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Center(
                child: Column(
                  spacing: 8,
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
                errorText: _nameError,
                textInputAction: TextInputAction.next,
              ),
              TikumTextField(
                label: 'Username',
                controller: _username,
                errorText: _usernameError,
                onChanged: (_) {
                  if (_usernameError != null) {
                    setState(() => _usernameError = null);
                  }
                },
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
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
          onPrimary: _saving || _uploading ? null : _save,
        ),
      ),
    );
  }
}
