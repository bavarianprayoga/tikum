import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/format.dart';
import '../../core/links.dart';
import '../../core/models/models.dart'
    show
        ChatMessage,
        ChatRoom,
        MessageAttachment,
        MessageQuote,
        NewAttachment,
        ProfileSummary,
        Session,
        reactionEmojis;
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
import '../../core/widgets/rows.dart' show TikumUserRow;
import '../participants/participant_avatars.dart';
import '../users/report_sheet.dart';
import 'chat_navigation.dart';
import 'session_link_preview.dart';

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

/// A device photo or compressed video, shown from its bytes until it's
/// uploaded: in the tray, then in its message while that goes out.
TikumMediaItem _deviceItem(PickedMedia d) => switch (d) {
  PickedImage() => TikumMediaItem(imagePath: '', bytes: d.bytes),
  PickedVideo() => TikumMediaItem(
    imagePath: '',
    bytes: d.thumbnail.bytes,
    isVideo: true,
    durationLabel: durationLabel(d.durationSeconds),
  ),
};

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

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver {
  final TextEditingController _text = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<NewAttachment> _picked = [];

  /// Live: device photos and compressed videos in the tray, uploaded when
  /// the message is sent.
  final List<PickedMedia> _devicePicked = [];

  /// Message ids (stored or in the outbox) shown when the chat opened.
  /// Rows for any other id (sent here or arriving) rise in.
  Set<String>? _initialIds;

  /// A picked video is being compressed; Send waits for it.
  bool _compressing = false;

  /// Kept for [dispose], where `ref` can't be used.
  late final MediaUploader? _uploader;
  late final ChatActions _actions;

  /// Messages unsent on screen whose DELETE waits for the Undo toast to
  /// close (chats.md: unsending is final, so Undo delays the request).
  final Set<String> _unsending = {};

  /// Messages deleted for me on screen whose hide request waits for the
  /// Undo toast, as for [_unsending].
  final Set<String> _deleting = {};

  /// Messages unsent or deleted for me on screen, folded away until the
  /// reloaded list drops them; Undo or a failed request opens them back
  /// (motion #26).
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

  final FocusNode _focus = FocusNode();

  /// The message the composer replies to (swipe or "Reply").
  MessageQuote? _replyTo;

  /// My reaction as just picked, shown until the reloaded messages have
  /// it (null = removed).
  final Map<String, String?> _myReaction = {};

  /// Ties a [_myReaction] entry to its request, so an earlier request
  /// finishing doesn't drop a later pick.
  final Map<String, int> _reactionRequests = {};
  int _requests = 0;

  /// The contexts of the rows built now, by message id: the quote of a
  /// reply scrolls to its message ([_jumpTo]).
  final Map<String, BuildContext> _anchors = {};

  /// The message a quote jumped to, tinted for a moment.
  String? _highlighted;
  Timer? _highlightTimer;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    _uploader = ref.read(mediaUploaderProvider);
    _actions = ref.read(chatActionsProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _markRead();
      // realtime.md § Handling events: a message (or a resubscribe, which
      // replays nothing) marks the room read and reloads it; a reaction, pin
      // or someone's read only reloads it.
      _unwatch = ref
          .read(chatLiveProvider)
          ?.watch(
            widget.chatId,
            onMessage: () {
              if (mounted) _markRead();
            },
            onRoomChange: () {
              if (mounted) ref.read(chatActionsProvider).reload(widget.chatId);
            },
          );
    });
  }

  /// The keyboard's height at the last metrics change.
  double _keyboard = 0;

  /// Closing the keyboard (Back) ends typing: the field lets go of the
  /// focus, so a sheet closing later doesn't bring the keyboard back.
  @override
  void didChangeMetrics() {
    final keyboard = View.of(context).viewInsets.bottom;
    if (_keyboard > 0 && keyboard == 0 && _focus.hasFocus) _focus.unfocus();
    _keyboard = keyboard;
  }

  /// POST /chats/{id}/read, which also reloads the room and its messages.
  void _markRead() => ref
      .read(chatActionsProvider)
      .markRead(widget.chatId)
      .catchError((Object _) {});

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unwatch?.call();
    // Leaving the chat sends the unsends still waiting.
    for (final id in _unsending) {
      _actions.unsend(widget.chatId, id).catchError((Object _) {});
    }
    _unsending.clear();
    for (final id in _deleting) {
      _actions.hide(widget.chatId, id).catchError((Object _) {});
    }
    _deleting.clear();
    _highlightTimer?.cancel();
    _focus.dispose();
    // Compressed videos still in the tray aren't needed any more. Sent ones
    // belong to the outbox, which deletes them once they're sent.
    _devicePicked.forEach(_discard);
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

  /// The message shows at once as "Sending…" and the composer is free for
  /// the next one; the outbox uploads and posts it after any still on
  /// their way.
  void _send() {
    final text = _text.text.trim();
    if (text.isEmpty && _picked.isEmpty && _devicePicked.isEmpty) return;
    if (_picked.length + _devicePicked.length > maxAttachmentsPerMessage) {
      showTikumToast(context, tooManyAttachmentsMessage);
      return;
    }
    ref
        .read(chatOutboxProvider(widget.chatId).notifier)
        .send(text, List.of(_picked), List.of(_devicePicked), _replyTo);
    _text.clear();
    setState(() {
      _picked.clear();
      _devicePicked.clear();
      _replyTo = null;
    });
    _scrollToBottom();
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

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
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

  /// Delete for me: folds away at once; the request waits for the Undo
  /// toast like [_unsend].
  Future<void> _deleteForMe(ChatMessage m) async {
    setState(() {
      _deleting.add(m.id);
      _hidden.add(m.id);
    });
    final reason = await showTikumToast(
      context,
      'Message deleted for you',
      actionLabel: 'Undo',
    );
    if (!_deleting.remove(m.id)) return;
    if (reason == SnackBarClosedReason.action) {
      if (mounted) setState(() => _reveal(m.id));
      return;
    }
    _actions.hide(widget.chatId, m.id).catchError((Object e) {
      if (!mounted) return;
      setState(() => _reveal(m.id));
      if (e is TikumApiException) showTikumToast(context, e.message);
    });
  }

  /// Sets ([emoji]) or removes (null) my reaction. It shows at once and
  /// stays until the reloaded messages have it.
  Future<void> _react(ChatMessage m, String? emoji) async {
    final request = ++_requests;
    setState(() {
      _myReaction[m.id] = emoji;
      _reactionRequests[m.id] = request;
    });
    try {
      if (emoji == null) {
        await _actions.unreact(widget.chatId, m.id);
      } else {
        await _actions.react(widget.chatId, m.id, emoji);
      }
      await ref.read(chatMessagesProvider(widget.chatId).future);
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    } finally {
      if (mounted && _reactionRequests[m.id] == request) {
        setState(() {
          _myReaction.remove(m.id);
          _reactionRequests.remove(m.id);
        });
      }
    }
  }

  /// My reaction to [m], with one just picked first.
  String? _reactionOf(ChatMessage m, String meId) =>
      _myReaction.containsKey(m.id) ? _myReaction[m.id] : m.reactionOf(meId);

  /// [m]'s reactions as the pills show them: the API's order, with my
  /// pick in place of my stored reaction.
  List<TikumReactionCount> _reactionCounts(ChatMessage m, String meId) {
    final mine = _reactionOf(m, meId);
    final counts = <TikumReactionCount>[
      for (final r in m.reactions)
        if (r.users.where((u) => u.id != meId).length +
                (r.emoji == mine ? 1 : 0)
            case final n when n > 0)
          TikumReactionCount(r.emoji, n, mine: r.emoji == mine),
    ];
    if (mine != null && !m.reactions.any((r) => r.emoji == mine)) {
      counts.add(TikumReactionCount(mine, 1, mine: true));
    }
    return counts;
  }

  /// Swipe or "Reply": the composer quotes [m] and takes the focus.
  void _startReply(ChatMessage m) {
    setState(() => _replyTo = MessageQuote.of(m));
    _focus.requestFocus();
  }

  /// "You" for me, else the first name.
  String _nameOf(ProfileSummary p, String meId) =>
      p.id == meId ? 'You' : p.firstName;

  /// [q] for a bubble ([jump]: tapping it shows the quoted message) or the
  /// composer.
  TikumQuote _quote(MessageQuote q, String meId, {bool jump = true}) =>
      TikumQuote(
        name: _nameOf(q.sender, meId),
        text: q.text,
        onTap: jump && q.unsentAt == null ? () => _jumpTo(q.id) : null,
      );

  /// Scrolls to the message [id] and tints it for a moment. Rows are built
  /// only as they scroll in, so the list moves up a screen at a time until
  /// the row is built.
  Future<void> _jumpTo(String id) async {
    final messages = ref.read(chatMessagesProvider(widget.chatId)).value;
    if (messages == null ||
        _hidden.contains(id) ||
        !messages.any((m) => m.id == id)) {
      showTikumToast(context, "This message isn't in the chat any more");
      return;
    }
    final duration = TikumMotion.of(context, TikumMotion.long);
    for (var i = 0; i < 100 && mounted; i++) {
      final anchor = _anchors[id];
      if (anchor != null && anchor.mounted) {
        await Scrollable.ensureVisible(
          anchor,
          alignment: 0.5,
          duration: duration,
          curve: TikumMotion.standard,
        );
        if (mounted) _flash(id);
        return;
      }
      if (!_scroll.hasClients) return;
      final position = _scroll.position;
      if (position.pixels >= position.maxScrollExtent) return;
      _scroll.jumpTo(
        math.min(
          position.maxScrollExtent,
          position.pixels + position.viewportDimension * 0.8,
        ),
      );
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  void _flash(String id) {
    _highlightTimer?.cancel();
    setState(() => _highlighted = id);
    _highlightTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _highlighted = null);
    });
  }

  /// A person in the chat: in a direct chat, their profile; in a group or
  /// session chat, a sheet to see their profile or message them.
  void _openPerson(ChatRoom room, ProfileSummary p) {
    if (room.isDirect) {
      context.push('/user/${p.id}');
      return;
    }
    showTikumSheet<void>(
      context,
      builder: (sheetContext) {
        void close() => Navigator.of(sheetContext).pop();
        return TikumSheet(
          title: p.name,
          subtitle: '@${p.username}',
          children: [
            TikumSheetActionRow(
              icon: TikumIcons.user,
              label: 'View profile',
              onTap: () {
                close();
                context.push('/user/${p.id}');
              },
            ),
            TikumSheetActionRow(
              icon: TikumIcons.chat,
              label: 'Send message',
              onTap: () {
                close();
                openDirectChat(context, ref, p.id);
              },
            ),
          ],
        );
      },
    );
  }

  /// A row for [p] in a sheet: avatar, name ("You"), [subtitle], and
  /// [trailing]; tappable with [onTap].
  Widget _personRow(
    ProfileSummary p,
    String meId, {
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    final row = TikumUserRow(
      initials: p.initials,
      avatarColor: avatarColorFor(p.id),
      name: p.id == meId ? 'You' : p.name,
      subtitle: subtitle,
      trailing: trailing,
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(onTap: onTap, child: row),
    );
  }

  /// The sheet's people, scrolling past half the screen.
  Widget _people(List<Widget> rows) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.of(context).size.height * 0.5,
    ),
    child: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    ),
  );

  Widget _sheetLabel(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
    child: Text(
      text,
      style: TikumText.body13Medium.copyWith(color: context.colors.inkMuted),
    ),
  );

  /// Members of a group or session chat; a tap opens the person's profile.
  void _openMembers(ChatRoom room, String meId) {
    final members = [
      ...room.othersThan(meId),
      ...room.members.where((p) => p.id == meId),
    ];
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Members',
        subtitle: members.length == 1 ? '1 person' : '${members.length} people',
        children: [
          _people([
            for (final p in members)
              _personRow(
                p,
                meId,
                subtitle: '@${p.username}',
                onTap: p.id == meId
                    ? null
                    : () {
                        Navigator.of(sheetContext).pop();
                        context.push('/user/${p.id}');
                      },
              ),
          ]),
        ],
      ),
    );
  }

  /// Message info (my messages): who has read it, and who hasn't yet.
  void _openInfo(ChatRoom room, ChatMessage m, String meId) {
    final readers = room.readersOf(m.sentAt, meId);
    final unread = [
      for (final p in room.othersThan(meId))
        if (!readers.any((r) => r.id == p.id)) p,
    ];
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Message info',
        subtitle: 'Sent ${dayTimeLabel(m.sentAt)}',
        children: [
          _sheetLabel(sheetContext, 'Read by'),
          if (readers.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Text('No one yet', style: TikumText.body14),
            )
          else
            _people([for (final p in readers) _personRow(p, meId)]),
          if (unread.isNotEmpty) ...[
            _sheetLabel(sheetContext, 'Not read yet'),
            _people([for (final p in unread) _personRow(p, meId)]),
          ],
        ],
      ),
    );
  }

  /// Who reacted to [m]; my own row removes my reaction.
  void _openReactions(ChatRoom room, ChatMessage m, String meId) {
    final canChange = !room.isReadOnly;
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        title: 'Reactions',
        children: [
          _people([
            for (final r in m.reactions)
              for (final p in r.users)
                _personRow(
                  p,
                  meId,
                  subtitle: p.id == meId && canChange ? 'Tap to remove' : null,
                  trailing: Text(r.emoji, style: const TextStyle(fontSize: 22)),
                  onTap: p.id == meId && canChange
                      ? () {
                          Navigator.of(sheetContext).pop();
                          _react(m, null);
                        }
                      : null,
                ),
          ]),
        ],
      ),
    );
  }

  /// Long press on a message: the reactions, then Reply, Copy text,
  /// Message info (mine), Unsend (mine), Delete for me and Report (others').
  void _openMessageSheet(ChatRoom room, ChatMessage m, String meId) {
    final canWrite = !room.isReadOnly && m.canQuote;
    final canUnsend = m.isMine && !room.isReadOnly;
    final mine = _reactionOf(m, meId);
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        children: [
          if (canWrite)
            TikumReactionPicker(
              emojis: reactionEmojis,
              selected: mine,
              onPick: (emoji) {
                Navigator.of(sheetContext).pop();
                _react(m, emoji == mine ? null : emoji);
              },
            ),
          if (canWrite)
            TikumSheetActionRow(
              icon: TikumIcons.reply,
              label: 'Reply',
              onTap: () {
                Navigator.of(sheetContext).pop();
                _startReply(m);
              },
            ),
          if (m.hasText)
            TikumSheetActionRow(
              icon: TikumIcons.copy,
              label: 'Copy text',
              onTap: () {
                Navigator.of(sheetContext).pop();
                _copy(m.text);
              },
            ),
          if (m.isMine)
            TikumSheetActionRow(
              icon: TikumIcons.info,
              label: 'Message info',
              onTap: () {
                Navigator.of(sheetContext).pop();
                _openInfo(room, m, meId);
              },
            ),
          if (canUnsend)
            TikumSheetActionRow(
              icon: TikumIcons.trash,
              label: 'Unsend for everyone',
              tone: TikumTone.alert,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _unsend(m);
              },
            ),
          TikumSheetActionRow(
            icon: TikumIcons.trash,
            label: 'Delete for me',
            tone: TikumTone.alert,
            onTap: () {
              Navigator.of(sheetContext).pop();
              _deleteForMe(m);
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

  /// A message of this device's outbox: Copy text, plus Send again and
  /// Delete message once it wasn't sent.
  void _openOutgoingSheet(OutgoingMessage o) {
    final outbox = ref.read(chatOutboxProvider(widget.chatId).notifier);
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        children: [
          if (o.isFailed)
            TikumSheetActionRow(
              icon: TikumIcons.send,
              label: 'Send again',
              onTap: () {
                Navigator.of(sheetContext).pop();
                outbox.retry(o.id);
              },
            ),
          if (o.text.isNotEmpty)
            TikumSheetActionRow(
              icon: TikumIcons.copy,
              label: 'Copy text',
              onTap: () {
                Navigator.of(sheetContext).pop();
                _copy(o.text);
              },
            ),
          if (o.isFailed)
            TikumSheetActionRow(
              icon: TikumIcons.trash,
              label: 'Delete message',
              tone: TikumTone.alert,
              onTap: () {
                Navigator.of(sheetContext).pop();
                outbox.remove(o.id);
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

  void _openOptions(ChatRoom room, String meId) {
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
            if (!room.isDirect)
              TikumSheetActionRow(
                icon: TikumIcons.users,
                label: 'View members',
                onTap: () {
                  close();
                  _openMembers(room, meId);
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

  /// The header's avatar and title: the other person's profile in a
  /// direct chat, the members otherwise.
  void _openTitle(ChatRoom room, String meId) {
    final other = room.otherUser;
    if (room.isDirect) {
      if (other != null) context.push('/user/${other.id}');
    } else {
      _openMembers(room, meId);
    }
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

  /// Not on screen when the chat opened: sent here or just arrived.
  bool _isNew(String id) => !(_initialIds?.contains(id) ?? true);

  /// An invite link opens the session here; any other address opens in
  /// the browser (or the app Android picks for it).
  void _openLink(Uri uri) {
    final id = inviteLinkSessionId(uri);
    if (id != null) {
      context.push('/session/$id');
      return;
    }
    unawaited(_launch(uri));
  }

  Future<void> _launch(Uri uri) async {
    final opened = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    ).catchError((Object _) => false);
    if (!opened && mounted) showTikumToast(context, "Couldn't open the link");
  }

  /// The session card under a message with an invite link (the first one
  /// in [text]).
  Widget? _linkPreview(String messageId, String text) {
    for (final link in findLinks(text)) {
      final id = inviteLinkSessionId(link.uri);
      if (id != null) {
        return SessionLinkPreview(id, heroSurface: 'chat-$messageId');
      }
    }
    return null;
  }

  Widget _message(ChatRoom room, ChatMessage m, String meId) {
    final key = _isNew(m.id) ? null : ValueKey(m.id);
    final Widget row;
    if (m.isSystem) {
      row = TikumSystemMessage(m.text, key: key);
    } else {
      final media = [for (final a in m.attachments) _attachmentItem(a)];
      final quote = m.replyTo;
      final reactions = _reactionCounts(m, meId);
      row = TikumSwipeToReply(
        key: key,
        onReply: !room.isReadOnly && m.canQuote ? () => _startReply(m) : null,
        child: TikumChatBubble(
          isMe: m.isMine,
          senderName: m.isMine || room.isDirect ? null : m.sender.firstName,
          text: m.hasText ? m.text : null,
          time: timeLabel(m.sentAt),
          status: m.isMine ? m.statusLabel : null,
          initials: m.sender.initials,
          avatarColor: avatarColorFor(m.sender.id),
          media: media,
          mediaHeroId: m.id,
          onMediaTap: media.isEmpty
              ? null
              : (i) => context.push('/chat/${widget.chatId}/media/${m.id}/$i'),
          onLongPress: () => _openMessageSheet(room, m, meId),
          onLinkTap: _openLink,
          linkPreview: m.hasText ? _linkPreview(m.id, m.text) : null,
          quote: quote == null ? null : _quote(quote, meId),
          reactions: reactions,
          onReactionsTap: reactions.isEmpty
              ? null
              : () => _openReactions(room, m, meId),
          onAvatarTap: m.isMine ? null : () => _openPerson(room, m.sender),
          avatarLabel: "${m.sender.firstName}'s profile",
        ),
      );
    }
    return _row(m.id, row);
  }

  /// "Sending…" at 60% (motion #13) until it's stored. Tapping one that
  /// wasn't sent opens Send again and Delete message.
  Widget _outgoingMessage(OutgoingMessage o, String meId) {
    final open = o.isFailed || o.text.isNotEmpty
        ? () => _openOutgoingSheet(o)
        : null;
    final quote = o.replyTo;
    return _row(
      o.id,
      // Not stored yet: no replies. The stored copy takes over this tree.
      TikumSwipeToReply(
        key: _isNew(o.id) ? null : ValueKey(o.id),
        child: TikumChatBubble(
          isMe: true,
          text: o.text.isEmpty ? null : o.text,
          time: timeLabel(o.writtenAt),
          status: o.statusLabel,
          alertStatus: o.isFailed,
          pending: o.status == OutgoingStatus.sending,
          media: [
            for (final a in o.attachments) _pickedItem(a),
            for (final d in o.device) _deviceItem(d),
          ],
          onMediaTap: o.isFailed ? (_) => _openOutgoingSheet(o) : null,
          onTap: o.isFailed ? open : null,
          onLongPress: open,
          onLinkTap: _openLink,
          linkPreview: _linkPreview(o.id, o.text),
          quote: quote == null ? null : _quote(quote, meId),
        ),
      ),
    );
  }

  /// [row] in its fold. A new one rises in; its wrapper is keyed by the
  /// message id, so the outbox's bubble keeps its row when the stored copy
  /// takes over and doesn't rise again.
  Widget _row(String id, Widget row) {
    row = _ChatAnchor(
      id: id,
      anchors: _anchors,
      child: AnimatedContainer(
        duration: TikumMotion.of(context, TikumMotion.medium),
        curve: TikumMotion.standard,
        decoration: BoxDecoration(
          color: TikumColors.accent.withValues(
            alpha: id == _highlighted ? 0.12 : 0,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: row,
      ),
    );
    if (!_isNew(id)) return _fold(id, ValueKey('fold-$id'), row);
    return _fold(id, ValueKey(id), TikumStaggeredFadeIn(index: 0, child: row));
  }

  /// [child] in a fold that closes while it is unsent ([_hidden]). A
  /// finished fold keeps only an empty box, so the bubble leaves the tree.
  Widget _fold(String id, Key key, Widget child) {
    final hidden = _hidden.contains(id);
    return TikumCollapsible(
      key: key,
      collapsed: hidden,
      onEnd: hidden ? () => _markFolded(id) : null,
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

  Widget _messages(
    ChatRoom room,
    List<ChatMessage> messages,
    List<OutgoingMessage> outgoing,
    String meId,
  ) {
    if (messages.isEmpty && outgoing.isEmpty) {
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
    // as they scroll in. The outbox's messages come after the stored ones.
    final items = <(DateTime, Object)>[
      for (final m in messages) (m.sentAt, m),
      for (final o in outgoing) (o.writtenAt, o),
    ];
    final rows = <Object>[];
    for (var i = items.length - 1; i >= 0; i--) {
      final (at, item) = items[i];
      rows.add(item);
      if (i == 0 || !isSameJakartaDay(items[i - 1].$1, at)) {
        rows.add(chatDayLabel(at));
      }
    }
    return ListView.separated(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      itemCount: rows.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) => switch (rows[index]) {
        final ChatMessage m => _message(room, m, meId),
        final OutgoingMessage o => _outgoingMessage(o, meId),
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
    // Unsent ones stay in the list, folded ([_hidden]).
    final messages = messagesAsync.value;
    // A message is the outbox's to show until the stored ones have it.
    final stored = {...?messages?.map((m) => m.id)};
    final outgoing = [
      for (final o in ref.watch(chatOutboxProvider(widget.chatId)))
        if (!stored.contains(o.id)) o,
    ];
    if (messages != null) {
      _initialIds ??= {...stored, for (final o in outgoing) o.id};
    }
    final upload = ref.watch(chatUploadProvider(widget.chatId));
    ref.listen(chatMessagesProvider(widget.chatId), _onMessages);
    ref.listen(chatMessagesProvider(widget.chatId), (_, next) {
      if (next case AsyncData(:final value, isLoading: false)) {
        ref.read(chatOutboxProvider(widget.chatId).notifier).forget({
          for (final m in value) m.id,
        });
      }
    });
    ref.listen(chatOutboxProvider(widget.chatId), (before, after) {
      for (final o in after) {
        final error = o.error;
        if (error != null && !(before?.contains(o) ?? false)) {
          showTikumToast(context, error);
        }
      }
    });

    final Widget body;
    if (room != null && messages != null) {
      body = _messages(room, messages, outgoing, meId);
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
        onMore: room == null ? null : () => _openOptions(room, meId),
        onTitleTap: room == null ? null : () => _openTitle(room, meId),
        titleTapLabel: room == null || room.isDirect
            ? 'View profile'
            : 'View members',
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
              focusNode: _focus,
              replyTo: _replyTo == null
                  ? null
                  : _quote(_replyTo!, meId, jump: false),
              onCancelReply: () => setState(() => _replyTo = null),
              readOnly: room.isReadOnly,
              onSend: _compressing ? null : _send,
              onAttach: _compressing ? null : _openAttachSheet,
              attachments: [
                for (final a in _picked) _pickedItem(a),
                for (final d in _devicePicked) _deviceItem(d),
              ],
              onRemove: _removePicked,
              preparing: _compressing,
              onAddMore:
                  _compressing || (_picked.isEmpty && _devicePicked.isEmpty)
                  ? null
                  : _openPicker,
              maxAttachments: maxAttachmentsPerMessage,
              uploadProgress: upload?.progress,
              uploadLabel: upload?.label,
            ),
        ],
      ),
    );
  }
}

/// Keeps its context in [anchors] under [id] while it's built, so the
/// screen can scroll to a message's row.
class _ChatAnchor extends StatefulWidget {
  const _ChatAnchor({
    required this.id,
    required this.anchors,
    required this.child,
  });

  final String id;
  final Map<String, BuildContext> anchors;
  final Widget child;

  @override
  State<_ChatAnchor> createState() => _ChatAnchorState();
}

class _ChatAnchorState extends State<_ChatAnchor> {
  @override
  void initState() {
    super.initState();
    widget.anchors[widget.id] = context;
  }

  @override
  void didUpdateWidget(_ChatAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id &&
        identical(widget.anchors[oldWidget.id], context)) {
      widget.anchors.remove(oldWidget.id);
    }
    widget.anchors[widget.id] = context;
  }

  @override
  void dispose() {
    if (identical(widget.anchors[widget.id], context)) {
      widget.anchors.remove(widget.id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
