import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart'
    show ChatMessage, ChatRoom, MessageAttachment, NewAttachment, Session;
import '../../core/api/chat_live.dart';
import '../../core/api/media_uploader.dart';
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/motion_widgets.dart';
import '../participants/participant_avatars.dart';
import '../users/report_sheet.dart';

const _white = Color(0xFFFFFFFF);
const _black40 = Color(0x66000000);

/// Bundled images offered by the sample photo picker (no real camera or
/// gallery in sample mode). The games image stands in for a 0:12 video.
const List<NewAttachment> sampleMediaLibrary = [
  NewAttachment.photo('assets/images/sessions/board-game-night.jpg'),
  NewAttachment.video(
    'assets/images/categories/games.jpg',
    durationSeconds: 12,
  ),
  NewAttachment.photo('assets/images/sessions/futsal-5v5.jpg'),
  NewAttachment.photo('assets/images/sessions/basketball-3x3.jpg'),
  NewAttachment.photo('assets/images/sessions/coffee-cupping.jpg'),
  NewAttachment.photo('assets/images/sessions/morning-run-5k.jpg'),
  NewAttachment.photo('assets/images/sessions/karaoke-night.jpg'),
  NewAttachment.photo('assets/images/sessions/night-ride-to-ancol.jpg'),
  NewAttachment.photo('assets/images/sessions/ramen-hunting.jpg'),
  NewAttachment.photo('assets/images/sessions/padel-for-beginners.jpg'),
  NewAttachment.photo('assets/images/sessions/padel-fun-match.jpg'),
  NewAttachment.photo('assets/images/categories/sports.jpg'),
  NewAttachment.photo('assets/images/categories/automotive.jpg'),
  NewAttachment.photo('assets/images/categories/food_drinks.jpg'),
  NewAttachment.photo('assets/images/categories/entertainment.jpg'),
  NewAttachment.photo('assets/images/categories/creative_learning.jpg'),
];

TikumMediaItem _mediaItem(String path, bool isVideo, int? seconds) =>
    TikumMediaItem(
      imagePath: path,
      isVideo: isVideo,
      durationLabel: isVideo && seconds != null ? durationLabel(seconds) : null,
    );

TikumMediaItem _attachmentItem(MessageAttachment a) =>
    _mediaItem(a.imagePath, a.isVideo, a.durationSeconds);

TikumMediaItem _pickedItem(NewAttachment a) =>
    _mediaItem(a.filePath, a.isVideo, a.durationSeconds);

/// One chat (Figma 12a session, 12c archived, 12d direct, 12e group, 12i /
/// 12j other session chats, message requests): messages grouped by day,
/// the pinned session, long-press sheets, the options sheet and the
/// composer with photo / video attachments (12p-12r).
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final TextEditingController _text = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<NewAttachment> _picked = [];

  /// Live: device photos and compressed videos in the tray, uploaded when
  /// the message is sent.
  final List<PickedMedia> _devicePicked = [];
  bool _sending = false;

  /// While device media uploads: the uploaded fraction (0–1) and the
  /// composer hint ("Uploading 1 of 2…"). Null otherwise.
  double? _uploadProgress;
  String? _uploadLabel;

  /// Message ids loaded when the chat opened. Rows for any other id (sent
  /// here or arriving) rise in, and fold away if their send fails.
  Set<String>? _initialIds;

  /// Pending messages this screen has shown; a failed one it never showed
  /// (left over from an earlier visit) isn't shown at all.
  final Set<String> _shownPending = {};

  /// Pending messages whose send failed, folding away.
  Set<String> _failed = const {};

  /// A picked video is being compressed; Send waits for it.
  bool _compressing = false;

  /// After a failed send: its message id and the stored path of each file
  /// already uploaded under it (a video's poster has its own entry). Send
  /// reuses both, so the retry neither duplicates the message nor uploads
  /// a file twice (architecture.md § Uploads).
  String? _retryId;
  final Map<PickedMedia, String> _uploaded = {};

  /// Kept for [dispose], where `ref` can't be used.
  late final MediaUploader? _uploader;
  late final ChatActions _actions;

  /// Messages unsent on screen whose DELETE waits for the Undo toast to
  /// close (chats.md: unsending is final, so Undo delays the request).
  final Set<String> _unsending = {};

  /// Messages unsent on screen, folded away until the reloaded list drops
  /// them; Undo or a failed DELETE opens them back (motion #26).
  final Set<String> _hidden = {};

  /// [_hidden] messages whose fold has finished; only an empty box is left.
  final Set<String> _folded = {};

  /// A message from someone else arrived while the list was scrolled up:
  /// the "New messages ↓" pill shows (motion #24).
  final ValueNotifier<bool> _newMessages = ValueNotifier(false);

  /// Within this distance of the newest message the list counts as at the
  /// bottom: arrivals don't show the pill, and scrolling here hides it.
  static const _nearBottom = 200.0;

  /// Farther than this, the pill jumps to the newest message.
  static const _jumpDistance = 2000.0;

  static const _pillKey = ValueKey('chat-new-messages-pill');

  /// Removes the Realtime channel of this chat (null on sample data).
  void Function()? _unwatch;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _uploader = ref.read(mediaUploaderProvider);
    _actions = ref.read(chatActionsProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _markRead();
      // realtime.md: a change (or a resubscribe, which replays nothing) is
      // a signal to reload through the API; reading marks the room read.
      _unwatch = ref.read(chatLiveProvider)?.watch(widget.chatId, () {
        if (mounted) _markRead();
      });
    });
  }

  /// POST /chats/{id}/read, which also reloads the room and its messages.
  void _markRead() => ref
      .read(chatActionsProvider)
      .markRead(widget.chatId)
      .catchError((Object _) {});

  @override
  void dispose() {
    _unwatch?.call();
    // Leaving the chat sends the unsends still waiting.
    for (final id in _unsending) {
      _actions.unsend(widget.chatId, id).catchError((Object _) {});
    }
    _unsending.clear();
    // Compressed videos still in the tray aren't needed any more. A send in
    // flight (the tray is locked) still uploads them and discards them.
    if (!_sending) _devicePicked.forEach(_discard);
    _text.dispose();
    _scroll.dispose();
    _newMessages.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ sending

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _toLatest();
    });
  }

  /// Scrolls to the newest message (long, enter); jumps when it is more
  /// than [_jumpDistance] away or under reduced motion. Hides the pill.
  void _toLatest() {
    _newMessages.value = false;
    if (!_scroll.hasClients) return;
    // The list is reversed: offset 0 is the newest message.
    final duration = TikumMotion.of(context, TikumMotion.long);
    if (duration == Duration.zero || _scroll.offset > _jumpDistance) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: duration, curve: TikumMotion.enter);
    }
  }

  /// Reaching the bottom by hand hides the pill.
  void _onScroll() {
    if (_newMessages.value &&
        _scroll.hasClients &&
        _scroll.offset <= _nearBottom) {
      _newMessages.value = false;
    }
  }

  /// Shows the pill when [next] brings someone else's newest message while
  /// the list is scrolled up.
  void _onMessages(
    AsyncValue<List<ChatMessage>>? previous,
    AsyncValue<List<ChatMessage>> next,
  ) {
    final before = previous?.value;
    final after = next.value;
    if (before == null || after == null || after.isEmpty) return;
    final newest = after.last;
    if (newest.isMine || before.any((m) => m.id == newest.id)) return;
    if (_scroll.hasClients && _scroll.offset > _nearBottom) {
      _newMessages.value = true;
    }
  }

  Future<void> _send() async {
    final typed = _text.text;
    final text = typed.trim();
    final items = List<NewAttachment>.of(_picked);
    final device = List<PickedMedia>.of(_devicePicked);
    if (text.isEmpty && items.isEmpty && device.isEmpty) return;
    if (items.length + device.length > maxAttachmentsPerMessage) {
      showTikumToast(context, tooManyAttachmentsMessage);
      return;
    }
    setState(() => _sending = true);
    try {
      // The message id comes first: it's part of the upload path (chats.md,
      // uploads.md), and a retried send with it can't duplicate the message.
      final messageId = _retryId ??= ChatActions.newMessageId();
      final uploader = ref.read(mediaUploaderProvider);
      if (uploader != null) {
        // Every file to upload; a video's poster is a file of its own.
        final files = [
          for (final m in device)
            ...switch (m) {
              PickedImage() => <PickedMedia>[m],
              PickedVideo() => <PickedMedia>[m, m.thumbnail],
            },
        ];
        int size(PickedMedia m) => math.max(1, switch (m) {
          PickedImage(:final bytes) => bytes.length,
          PickedVideo(:final sizeBytes) => sizeBytes,
        });
        final total = files.fold(0, (sum, m) => sum + size(m));
        // A retry counts the files already uploaded as done.
        var done = files
            .where(_uploaded.containsKey)
            .fold(0, (sum, m) => sum + size(m));
        final showProgress = files.any((m) => !_uploaded.containsKey(m));
        void report(double sending) {
          if (!mounted || !showProgress) return;
          final value = ((done + sending) / total).clamp(0.0, 1.0);
          final shown = _uploadProgress;
          if (shown != null && (value - shown).abs() < 0.01 && value < 1) {
            return;
          }
          setState(() => _uploadProgress = value);
        }

        Future<String> upload(PickedMedia media) async {
          final stored = _uploaded[media];
          if (stored != null) return stored;
          final fields = {
            'chat_room_id': widget.chatId,
            'message_id': messageId,
          };
          final path = uploader is ProgressMediaUploader
              ? await uploader.uploadWithProgress(
                  media,
                  purpose: 'chat_media',
                  fields: fields,
                  onProgress: (sent, of) =>
                      report(of > 0 ? size(media) * sent / of : 0),
                )
              : await uploader.upload(
                  media,
                  purpose: 'chat_media',
                  fields: fields,
                );
          _uploaded[media] = path;
          done += size(media);
          report(0);
          return path;
        }

        report(0);
        for (var i = 0; i < device.length; i++) {
          final media = device[i];
          if (showProgress && mounted) {
            setState(
              () => _uploadLabel = 'Uploading ${i + 1} of ${device.length}…',
            );
          }
          items.add(switch (media) {
            PickedImage() => NewAttachment.photo(await upload(media)),
            // Each video's poster frame goes into the same message folder.
            PickedVideo() => NewAttachment.video(
              await upload(media),
              thumbnailPath: await upload(media.thumbnail),
              durationSeconds: media.durationSeconds,
              width: media.width,
              height: media.height,
            ),
          });
        }
        // Uploaded: the bar fades out while the message is posted.
        if (mounted && _uploadProgress != null) {
          setState(() {
            _uploadProgress = null;
            _uploadLabel = null;
          });
        }
      }
      // _actions: the chat may have been left during the uploads.
      await _actions.send(widget.chatId, text, items, messageId);
      _retryId = null;
      _uploaded.clear();
      // Closed meanwhile: the finally discards the videos.
      if (!mounted) return;
      device.forEach(_discard);
      // The field stays open during uploads: keep what was typed after Send.
      final now = _text.text;
      if (now.startsWith(typed)) _text.text = now.substring(typed.length);
      setState(() {
        _picked.clear();
        _devicePicked.clear();
      });
      _scrollToBottom();
    } on TikumApiException catch (e) {
      // A lost response hid a stored first try that this one doesn't match
      // (chats.md: 409 MESSAGE_ID_CONFLICT): the next Send starts over with
      // a new id. Its files go to the new id's folder, so they're uploaded
      // again.
      if (e.code == 'MESSAGE_ID_CONFLICT') {
        _retryId = null;
        _uploaded.clear();
      }
      if (mounted) showTikumToast(context, e.message);
    } finally {
      // Any other error (e.g. a file that can't be read) unlocks Send too.
      if (mounted && (_sending || _uploadProgress != null)) {
        setState(() {
          _sending = false;
          _uploadProgress = null;
          _uploadLabel = null;
        });
      }
      // Closed meanwhile, sent or not: dispose left this send's videos here.
      // Still open, a failed send keeps them in the tray for the retry.
      if (!mounted) device.forEach(_discard);
    }
  }

  // ------------------------------------------------------------ attachments

  Future<void> _openAttachSheet() async {
    final camera = await showTikumSheet<bool>(
      context,
      builder: (sheetContext) => TikumSheet(
        children: [
          TikumSheetActionRow(
            icon: TikumIcons.camera,
            label: 'Take photo or video',
            onTap: () => Navigator.of(sheetContext).pop(true),
          ),
          TikumSheetActionRow(
            icon: TikumIcons.image,
            label: 'Choose photos or videos',
            onTap: () => Navigator.of(sheetContext).pop(false),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Text(
              'Up to $maxAttachmentsPerMessage items · videos up to 1 minute',
              style: TikumText.body12.copyWith(
                color: sheetContext.colors.inkMuted,
              ),
            ),
          ),
        ],
      ),
    );
    if (camera != null && mounted) await _openPicker(camera: camera);
  }

  Future<void> _openPicker({bool camera = false}) async {
    final uploader = ref.read(mediaUploaderProvider);
    if (uploader != null) {
      // Live: device photos and videos go to the tray; Send uploads them.
      final room =
          maxAttachmentsPerMessage - _picked.length - _devicePicked.length;
      if (room <= 0) {
        showTikumToast(context, tooManyAttachmentsMessage);
        return;
      }
      final source = camera ? await _chooseCamera() : MediaSource.library;
      if (source == null || !mounted) return;
      final picked = await uploader.pickMedia(source, limit: room);
      for (final media in picked.take(room)) {
        if (!mounted) return;
        final ready = switch (media) {
          PickedImage() => media,
          PickedVideo() => await _compress(uploader, media),
        };
        if (ready != null && mounted) setState(() => _devicePicked.add(ready));
      }
      return;
    }
    final picked = await showTikumSheet<List<NewAttachment>>(
      context,
      builder: (_) => const SampleMediaPickerSheet(),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() => _picked.addAll(picked));
    if (_picked.length > maxAttachmentsPerMessage) {
      showTikumToast(context, tooManyAttachmentsMessage);
    }
  }

  /// The camera takes a photo or records a video, not both
  /// (`image_picker`), so the camera row asks which.
  Future<MediaSource?> _chooseCamera() => showTikumSheet<MediaSource>(
    context,
    builder: (sheetContext) => TikumSheet(
      children: [
        TikumSheetActionRow(
          icon: TikumIcons.camera,
          label: 'Take photo',
          onTap: () => Navigator.of(sheetContext).pop(MediaSource.photoCamera),
        ),
        TikumSheetActionRow(
          icon: TikumIcons.camera,
          label: 'Record video',
          onTap: () => Navigator.of(sheetContext).pop(MediaSource.videoCamera),
        ),
      ],
    ),
  );

  /// The video, compressed, for the tray; null when it's refused: longer
  /// than a minute (checked before anything is compressed or uploaded),
  /// or still over the bucket's 50 MB.
  Future<PickedVideo?> _compress(
    MediaUploader uploader,
    PickedVideo video,
  ) async {
    if (video.durationSeconds > maxVideoSeconds) {
      showTikumToast(context, 'Videos can be up to 1 minute long');
      return null;
    }
    setState(() => _compressing = true);
    final PickedVideo? compressed;
    try {
      compressed = await uploader.compressVideo(video);
    } finally {
      if (mounted) setState(() => _compressing = false);
    }
    if (compressed == null) {
      if (mounted) showTikumToast(context, "Couldn't prepare this video");
      return null;
    }
    if (!mounted) {
      uploader.discard(compressed); // the chat closed meanwhile
      return null;
    }
    if (compressed.sizeBytes > maxChatMediaBytes) {
      uploader.discard(compressed);
      showTikumToast(context, 'This video is still over 50 MB');
      return null;
    }
    // Re-encoding can nudge the length (60.4 s measures 61 s): the checked
    // original's goes with it, so the API's 1–60 never refuses it.
    return PickedVideo(
      path: compressed.path,
      thumbnail: compressed.thumbnail,
      durationMs: video.durationMs,
      width: compressed.width,
      height: compressed.height,
      sizeBytes: compressed.sizeBytes,
    );
  }

  /// Deletes a compressed video's file once it leaves the tray.
  void _discard(PickedMedia media) {
    if (media is PickedVideo) _uploader?.discard(media);
  }

  /// [index] counts the tray: sample picks first, then device media.
  void _removePicked(int index) {
    if (index < 0) return;
    if (index < _picked.length) {
      setState(() => _picked.removeAt(index));
    } else if (index - _picked.length < _devicePicked.length) {
      setState(() => _discard(_devicePicked.removeAt(index - _picked.length)));
    }
  }

  // ------------------------------------------------------------ message sheets

  Future<void> _copy(ChatMessage m) async {
    await Clipboard.setData(ClipboardData(text: m.text));
    if (mounted) showTikumToast(context, 'Text copied');
  }

  Future<void> _unsend(ChatMessage m) async {
    // The bubble folds away at once; the DELETE waits for the toast.
    setState(() {
      _unsending.add(m.id);
      _hidden.add(m.id);
    });
    final reason = await showTikumToast(
      context,
      'Message unsent',
      actionLabel: 'Undo',
    );
    // Gone: the chat was left meanwhile and dispose sent it.
    if (!_unsending.remove(m.id)) return;
    if (reason == SnackBarClosedReason.action) {
      if (mounted) setState(() => _reveal(m.id));
      return;
    }
    // Timed out, swiped away or replaced by another toast. The bubble stays
    // folded until the reloaded list leaves it out.
    _actions.unsend(widget.chatId, m.id).catchError((Object e) {
      if (!mounted) return;
      setState(() => _reveal(m.id));
      if (e is TikumApiException) showTikumToast(context, e.message);
    });
  }

  /// Opens an unsent bubble back (Undo, or the DELETE failed).
  void _reveal(String id) {
    _hidden.remove(id);
    _folded.remove(id);
  }

  void _openMessageSheet(ChatRoom room, ChatMessage m) {
    final canUnsend = m.isMine && !room.isReadOnly;
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        children: [
          if (m.hasText)
            TikumSheetActionRow(
              icon: TikumIcons.copy,
              label: 'Copy text',
              onTap: () {
                Navigator.of(sheetContext).pop();
                _copy(m);
              },
            ),
          if (canUnsend)
            TikumSheetActionRow(
              icon: TikumIcons.trash,
              label: 'Unsend message',
              tone: TikumTone.alert,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _unsend(m);
              },
            ),
          if (!m.isMine)
            TikumSheetActionRow(
              icon: TikumIcons.flag,
              label: 'Report message',
              tone: TikumTone.alert,
              onTap: () {
                Navigator.of(sheetContext).pop();
                showReportSheet(
                  context,
                  ref,
                  target: ReportTarget.message(
                    messageId: m.id,
                    senderId: m.sender.id,
                    name: m.sender.firstName,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ options sheet

  Future<void> _toggleMute(ChatRoom room) async {
    final mute = !room.isMuted;
    try {
      await ref.read(chatActionsProvider).mute(room.id, mute);
      if (!mounted) return;
      showTikumToast(
        context,
        mute ? 'Conversation muted' : 'Conversation unmuted',
      );
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
  }

  void _confirmBlock(ChatRoom room, String userId, String name) {
    showTikumDialog<void>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: 'Block $name?',
        body: "They can't message you or see your sessions.",
        confirmLabel: 'Block',
        onConfirm: () async {
          Navigator.of(dialogContext).pop();
          try {
            await ref.read(socialActionsProvider).block(userId);
          } on TikumApiException catch (e) {
            if (mounted) showTikumToast(context, e.message);
            return;
          }
          // Their pending request goes with the block.
          if (room.isRequest) {
            try {
              await ref
                  .read(chatActionsProvider)
                  .respondToRequest(room.id, false);
            } on TikumApiException catch (_) {
              // Already answered.
            }
          }
          if (mounted) showTikumToast(context, '$name blocked');
        },
      ),
    );
  }

  void _openOptions(ChatRoom room) {
    final other = room.isDirect ? room.otherUser : null;
    final name = other?.firstName ?? room.title;
    final sessionId = room.sessionId;
    showTikumSheet<void>(
      context,
      builder: (sheetContext) {
        void close() => Navigator.of(sheetContext).pop();
        return TikumSheet(
          children: [
            if (room.isSession && sessionId != null)
              TikumSheetActionRow(
                icon: TikumIcons.ticket,
                label: 'View session',
                onTap: () {
                  close();
                  context.push('/session/$sessionId');
                },
              ),
            // chats.md: members of a group can add their friends.
            if (room.isGroup && !room.isReadOnly)
              TikumSheetActionRow(
                icon: TikumIcons.userPlus,
                label: 'Add members',
                onTap: () {
                  close();
                  context.push('/chat/${room.id}/members/add');
                },
              ),
            if (other != null)
              TikumSheetActionRow(
                icon: TikumIcons.user,
                label: 'View profile',
                onTap: () {
                  close();
                  context.push('/user/${other.id}');
                },
              ),
            TikumSheetActionRow(
              icon: room.isMuted ? TikumIcons.bell : TikumIcons.bellOff,
              label: room.isMuted ? 'Unmute conversation' : 'Mute conversation',
              onTap: () {
                close();
                _toggleMute(room);
              },
            ),
            if (other != null) ...[
              TikumSheetActionRow(
                icon: TikumIcons.flag,
                label: 'Report $name',
                tone: TikumTone.alert,
                onTap: () {
                  close();
                  showReportSheet(
                    context,
                    ref,
                    target: ReportTarget.user(userId: other.id, name: name),
                  );
                },
              ),
              TikumSheetActionRow(
                icon: TikumIcons.ban,
                label: 'Block $name',
                tone: TikumTone.alert,
                onTap: () {
                  close();
                  _confirmBlock(room, other.id, name);
                },
              ),
            ],
          ],
        );
      },
    );
  }

  // ------------------------------------------------------------ parts

  Widget _avatar(ChatRoom room, String meId) {
    final session = room.session;
    if (room.isSession) {
      return TikumAvatar(
        initialsOf(room.title),
        size: 36,
        color: session == null
            ? null
            : TikumColors.category(session.category.slug),
      );
    }
    if (room.isGroup) {
      final others = room.othersThan(meId);
      return TikumGroupAvatar(
        size: 36,
        ringColor: context.colors.canvas,
        colors: (
          others.isEmpty ? TikumColors.accent : avatarColorFor(others[0].id),
          others.length < 2
              ? context.colors.inkSubtle
              : avatarColorFor(others[1].id),
        ),
      );
    }
    final other = room.otherUser;
    return TikumAvatar(
      other?.initials ?? initialsOf(room.title),
      size: 36,
      color: other == null ? null : avatarColorFor(other.id),
    );
  }

  /// The room embeds a SessionSummary; the pinned card and the archived
  /// notice need the full Session.
  Session? _fullSession(ChatRoom room) {
    final id = room.sessionId;
    return id == null ? null : ref.watch(sessionProvider(id)).value;
  }

  Widget? _pinned(ChatRoom room) {
    final s = _fullSession(room);
    if (!room.isSession || room.isArchived || s == null) return null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: TikumPinnedSession(
        timeLabel: timeLabel(s.startTime),
        categoryColor: TikumColors.category(s.category.slug),
        title: s.name,
        detail: pinnedSessionDetail(s),
        onView: () => context.push('/session/${s.id}'),
      ),
    );
  }

  Widget? _archivedNotice(ChatRoom room) {
    if (!room.isArchived) return null;
    final s = _fullSession(room);
    final to = s?.rescheduledTo;
    String? body;
    if (s != null) {
      if (s.isReplaced) {
        body = '${s.name} was replaced by a new session.';
      } else if (to != null) {
        body = '${s.name} was rescheduled to ${dayLabel(to.startTime)}.';
      } else if (s.isCancelled) {
        body = '${s.name} was cancelled.';
      }
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: TikumNotice(
        tone: TikumTone.neutral,
        icon: TikumIcons.archive,
        title: 'This chat is archived',
        body: body,
        linkLabel: to == null ? null : 'View new session',
        onLink: to == null ? null : () => context.push('/session/${to.id}'),
      ),
    );
  }

  /// Forgets a failed pending message. After the frame: a fold that takes
  /// no time (reduced motion) ends during a build, where providers can't
  /// change.
  void _dropPending(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(pendingMessagesProvider(widget.chatId).notifier).remove(id);
      }
    });
  }

  Widget _message(ChatRoom room, ChatMessage m) {
    final key = ValueKey(m.id);
    final isNew = !(_initialIds?.contains(m.id) ?? true);
    final Widget row;
    if (m.isSystem) {
      row = TikumSystemMessage(m.text, key: isNew ? null : key);
    } else {
      final media = [for (final a in m.attachments) _attachmentItem(a)];
      row = TikumChatBubble(
        key: isNew ? null : key,
        isMe: m.isMine,
        senderName: m.isMine || room.isDirect ? null : m.sender.firstName,
        text: m.hasText ? m.text : null,
        time: timeLabel(m.sentAt),
        status: m.isMine ? m.statusLabel : null,
        initials: m.sender.initials,
        avatarColor: avatarColorFor(m.sender.id),
        media: media,
        pending: m.pending,
        mediaHeroId: m.pending ? null : m.id,
        onMediaTap: media.isEmpty || m.pending
            ? null
            : (i) => context.push('/chat/${widget.chatId}/media/${m.id}/$i'),
        // Nothing to copy or unsend before the server has it.
        onLongPress: m.pending ? null : () => _openMessageSheet(room, m),
      );
    }
    if (!isNew) {
      return _fold(m.id, ValueKey('fold-${m.id}'), row);
    }
    // Sent here or just arrived: rises in. The same wrapper stays from
    // pending to confirmed, so the bubble isn't rebuilt; a failed send
    // folds it away.
    return _fold(
      m.id,
      key,
      TikumStaggeredFadeIn(index: 0, child: row),
      failed: _failed.contains(m.id),
    );
  }

  /// [child] in a fold that closes when its send [failed] (then the pending
  /// message is dropped) or while it is unsent ([_hidden]). A finished
  /// unsend fold keeps only an empty box, so the bubble leaves the tree.
  Widget _fold(String id, Key key, Widget child, {bool failed = false}) {
    final hidden = _hidden.contains(id);
    return TikumCollapsible(
      key: key,
      collapsed: failed || hidden,
      onEnd: failed
          ? () => _dropPending(id)
          : hidden
          ? () => _markFolded(id)
          : null,
      child: hidden && _folded.contains(id) ? const SizedBox.shrink() : child,
    );
  }

  /// After the frame: a fold that takes no time (reduced motion) ends
  /// during a build.
  void _markFolded(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _hidden.contains(id) && _folded.add(id)) setState(() {});
    });
  }

  Widget _messages(ChatRoom room, List<ChatMessage> messages) {
    if (messages.isEmpty) {
      return const SingleChildScrollView(
        reverse: true,
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: TikumEmptyState(
          icon: TikumIcons.chat,
          title: 'No messages yet',
          body: 'Say hi to start the conversation.',
        ),
      );
    }
    // Newest first, each day's label after its first message: the list is
    // reversed, so the newest message sits above the composer, new messages
    // stay in view and the labels land above their day. Rows are built only
    // as they scroll in.
    final rows = <Object>[];
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      rows.add(m);
      if (i == 0 || !isSameJakartaDay(messages[i - 1].sentAt, m.sentAt)) {
        rows.add(chatDayLabel(m.sentAt));
      }
    }
    return ListView.separated(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      itemCount: rows.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) => switch (rows[index]) {
        final ChatMessage m => _message(room, m),
        final String day => TikumChatDay(day),
        _ => const SizedBox.shrink(),
      },
    );
  }

  /// "New messages ↓" (motion #24): slides up 16 px and fades in (medium,
  /// enter), leaves short with exit. Hidden, it takes no taps and isn't
  /// announced.
  Widget _newMessagesPill() {
    return ValueListenableBuilder<bool>(
      valueListenable: _newMessages,
      builder: (context, visible, _) {
        final colors = context.colors;
        final duration = visible ? TikumMotion.medium : TikumMotion.short;
        final curve = visible ? TikumMotion.enter : TikumMotion.exit;
        return IgnorePointer(
          ignoring: !visible,
          child: ExcludeSemantics(
            excluding: !visible,
            child: AnimatedOpacity(
              key: _pillKey,
              opacity: visible ? 1 : 0,
              duration: TikumMotion.fadeOf(context, duration),
              curve: curve,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: visible ? 0 : 16),
                duration: TikumMotion.of(context, duration),
                curve: curve,
                builder: (context, dy, child) =>
                    Transform.translate(offset: Offset(0, dy), child: child),
                child: Semantics(
                  button: true,
                  label: 'New messages, scroll to latest',
                  onTap: _toLatest,
                  excludeSemantics: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toLatest,
                    child: SizedBox(
                      height: 48,
                      child: Center(
                        widthFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.ink,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            child: Text(
                              'New messages ↓',
                              style: TikumText.body13Medium.copyWith(
                                color: colors.onInk,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final roomAsync = ref.watch(chatProvider(widget.chatId));
    final messagesAsync = ref.watch(chatMessagesProvider(widget.chatId));
    final meId = ref.watch(meProvider).value?.id ?? '';
    final room = roomAsync.value;
    final loaded = messagesAsync.value;
    final pending = ref.watch(pendingMessagesProvider(widget.chatId));
    ref.listen(chatMessagesProvider(widget.chatId), _onMessages);
    List<ChatMessage>? messages;
    if (loaded != null) {
      final ids = {for (final m in loaded) m.id};
      _initialIds ??= ids;
      final failed = <String>{};
      // Unsent ones stay in the list, folded ([_hidden]).
      messages = List.of(loaded);
      for (final p in pending) {
        final id = p.message.id;
        if (ids.contains(id)) continue;
        if (p.failed) {
          // Failed before this screen showed it: nothing to fold.
          if (!_shownPending.contains(id)) {
            _dropPending(id);
            continue;
          }
          failed.add(id);
        } else {
          _shownPending.add(id);
        }
        messages.add(p.message);
      }
      _failed = failed;
    }

    final Widget body;
    if (room != null && messages != null) {
      body = _messages(room, messages);
    } else if (roomAsync.hasError || messagesAsync.hasError) {
      body = const SingleChildScrollView(
        child: TikumEmptyState(
          icon: TikumIcons.alert,
          title: "Couldn't load this chat",
        ),
      );
    } else {
      body = const Center(
        child: CircularProgressIndicator(color: TikumColors.accent),
      );
    }

    final pinned = room == null ? null : _pinned(room);
    final notice = room == null ? null : _archivedNotice(room);
    final subtitle = room?.subtitle ?? '';

    return Scaffold(
      appBar: TikumChatHeader(
        title: room?.title ?? '',
        subtitle: subtitle.isEmpty ? null : subtitle,
        avatar: room == null ? null : _avatar(room, meId),
        onMore: room == null ? null : () => _openOptions(room),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?pinned,
          ?notice,
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: body),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 4,
                  child: Center(child: _newMessagesPill()),
                ),
              ],
            ),
          ),
          if (room != null)
            TikumComposer(
              controller: _text,
              readOnly: room.isReadOnly,
              onSend: _sending || _compressing ? null : _send,
              // While a send runs, the tray stays as it was sent: a video
              // removed now would be deleted under its upload, and one added
              // would be cleared with the sent ones.
              onAttach: _sending || _compressing ? null : _openAttachSheet,
              attachments: [
                for (final a in _picked) _pickedItem(a),
                for (final d in _devicePicked)
                  switch (d) {
                    PickedImage() => TikumMediaItem(
                      imagePath: '',
                      bytes: d.bytes,
                    ),
                    PickedVideo() => TikumMediaItem(
                      imagePath: '',
                      bytes: d.thumbnail.bytes,
                      isVideo: true,
                      durationLabel: durationLabel(d.durationSeconds),
                    ),
                  },
              ],
              onRemove: _sending ? null : _removePicked,
              preparing: _compressing,
              onAddMore:
                  _sending ||
                      _compressing ||
                      (_picked.isEmpty && _devicePicked.isEmpty)
                  ? null
                  : _openPicker,
              maxAttachments: maxAttachmentsPerMessage,
              uploadProgress: _uploadProgress,
              uploadLabel: _uploadLabel,
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sample media picker
// ---------------------------------------------------------------------------

/// Sample stand-in for the gallery (12p / 12q): a grid of bundled images
/// with multi-select. Pops with the chosen items in selection order.
class SampleMediaPickerSheet extends StatefulWidget {
  const SampleMediaPickerSheet({super.key});

  @override
  State<SampleMediaPickerSheet> createState() => _SampleMediaPickerSheetState();
}

class _SampleMediaPickerSheetState extends State<SampleMediaPickerSheet> {
  final List<int> _selected = [];

  void _toggle(int index) {
    setState(() {
      if (_selected.contains(index)) {
        _selected.remove(index);
      } else {
        _selected.add(index);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final tile = ((media.size.width - 32 - 16) / 3).floorToDouble();
    final count = _selected.length;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.85),
      child: Material(
        color: context.colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 16 + media.padding.bottom),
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
              const SizedBox(height: 8),
              Text('Choose photos or videos', style: TikumText.title18Bold),
              const SizedBox(height: 4),
              Text(
                'Up to $maxAttachmentsPerMessage items · videos up to 1 minute',
                style: TikumText.body13.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < sampleMediaLibrary.length; i++)
                        _PickerTile(
                          item: sampleMediaLibrary[i],
                          index: i,
                          size: tile,
                          order: _selected.contains(i)
                              ? _selected.indexOf(i) + 1
                              : null,
                          onTap: () => _toggle(i),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TikumButton(
                label: count == 0 ? 'Add' : 'Add $count',
                onPressed: count == 0
                    ? null
                    : () => Navigator.of(
                        context,
                      ).pop([for (final i in _selected) sampleMediaLibrary[i]]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PickerTile extends StatelessWidget {
  const _PickerTile({
    required this.item,
    required this.index,
    required this.size,
    required this.order,
    required this.onTap,
  });

  final NewAttachment item;
  final int index;
  final double size;

  /// 1-based selection order, null when not selected.
  final int? order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final selected = order != null;
    final seconds = item.durationSeconds;
    final label = item.isVideo
        ? 'Video ${index + 1}${seconds == null ? '' : ', ${durationLabel(seconds)}'}'
        : 'Photo ${index + 1}';
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            children: [
              TikumMediaThumb(
                imagePath: item.filePath,
                isVideo: item.isVideo,
                durationLabel: seconds == null ? null : durationLabel(seconds),
                width: size,
                height: size,
                radius: 10,
                showPlayIcon: false,
              ),
              if (selected)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: TikumColors.accent, width: 2),
                    ),
                  ),
                ),
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? TikumColors.accent : _black40,
                    border: Border.all(color: _white, width: 1.5),
                  ),
                  child: selected
                      ? Text(
                          '$order',
                          style: TikumText.body11Bold.copyWith(color: _white),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
