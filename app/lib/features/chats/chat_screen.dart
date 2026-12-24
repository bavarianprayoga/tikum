import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart'
    show CustomSemanticsAction, RenderAbstractViewport;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/clock.dart' show tikumNow;
import '../../core/format.dart';
import '../../core/haptics.dart';
import '../../core/links.dart';
import '../../core/models/models.dart'
    show
        ChatLocation,
        ChatMessage,
        ChatRoom,
        MessageAttachment,
        MessageQuote,
        NewAttachment,
        ProfileSummary,
        Session,
        mediaSummary,
        reactionEmojis;
import '../../core/api/chat_live.dart';
import '../../core/api/media_uploader.dart';
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/undo_toasts.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/menu.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/rows.dart' show TikumUserRow;
import '../participants/participant_avatars.dart';
import '../users/report_sheet.dart';
import '../users/user_widgets.dart' show avatarHeroTag, openUserProfile;
import 'chat_navigation.dart';
import 'forward_screen.dart';
import 'share_location_screen.dart';
import 'message_info_screen.dart';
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
  // Empty: its file is gone ([OutgoingMessage.fromStore]).
  PickedImage() => TikumMediaItem(
    imagePath: '',
    bytes: d.bytes.isEmpty ? null : d.bytes,
  ),
  PickedVideo() => TikumMediaItem(
    imagePath: '',
    bytes: d.thumbnail.bytes.isEmpty ? null : d.thumbnail.bytes,
    isVideo: true,
    durationLabel: durationLabel(d.durationSeconds),
  ),
};

/// One chat (Figma 12a session, 12c archived, 12d direct, 12e group, 12i /
/// 12j other session chats, message requests): messages grouped by day,
/// the pinned message, long-press sheets, the options sheet and the
/// composer with photo / video attachments (12p-12r), replies, edits and
/// @mentions.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, UndoToasts {
  final TextEditingController _text = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<NewAttachment> _picked = [];

  /// Live: device photos and compressed videos in the tray, uploaded when
  /// the message is sent.
  final List<PickedMedia> _devicePicked = [];

  /// Message ids (stored or in the outbox) that have been in the list.
  final Set<String> _listed = {};

  /// Those that came in while the chat was open, sent here or arriving:
  /// their rows rise in, once ([_entered]).
  final Set<String> _arriving = {};
  final Set<String> _entered = {};

  /// The list has been drawn, and drawn with what came since the last visit.
  bool _drawn = false, _upToDate = false;

  /// A picked video is being compressed; Send waits for it.
  bool _compressing = false;

  /// Kept for [dispose], where `ref` can't be used.
  late final MediaUploader? _uploader;
  late final ChatActions _actions;
  late final ChatDrafts _drafts;

  /// Messages unsent on screen whose DELETE waits for the Undo toast to
  /// close, or is on its way (chats.md: unsending is final, so Undo delays
  /// the request).
  final Set<String> _unsending = {};

  /// Messages deleted for me stay folded through Undo and the hide
  /// request, even if the sender unsends them in the meantime.
  final Set<String> _deleting = {};

  /// Messages unsent or deleted for me on screen, folded away until the
  /// reloaded list drops them; Undo or a failed request opens them back
  /// (motion #26).
  final Set<String> _hidden = {};

  /// [_hidden] messages whose fold has finished; only an empty box is left.
  final Set<String> _folded = {};

  /// The list is more than half a screen up from the newest message: the
  /// jump-to-latest button shows.
  final ValueNotifier<bool> _scrolledUp = ValueNotifier(false);

  /// Messages from others that arrived while the list was scrolled up: the
  /// jump button's badge (motion #24).
  final ValueNotifier<int> _arrivals = ValueNotifier(0);

  /// Within this distance of the newest message the list counts as at the
  /// bottom: arrivals don't count, and scrolling here clears the badge.
  static const _nearBottom = 200.0;

  /// Farther than this, the jump button jumps to the newest message.
  static const _jumpDistance = 2000.0;

  /// The list's own key, to find where its top is.
  final GlobalKey _listKey = GlobalKey();

  /// The day of each message on screen, for the floating day chip.
  final Map<String, String> _dayOf = {};

  /// The day of the topmost message in view, floated at the top of the
  /// list while it is scrolled by hand.
  final ValueNotifier<String?> _floatingDay = ValueNotifier(null);
  final ValueNotifier<bool> _scrolling = ValueNotifier(false);
  Timer? _scrollIdle;

  /// My `last_read_at` as the chat opened, read before marking it read;
  /// [_lastReadKnown] once it has been read (it may be null) and the
  /// messages back to it are loaded.
  DateTime? _openedLastRead;
  bool _lastReadKnown = false;

  /// The chat couldn't load: Try again stays until it has.
  bool _failed = false;

  /// Hides the list while it moves to a row that isn't built yet.
  late final AnimationController _listFade = AnimationController(
    vsync: this,
    duration: TikumMotion.short,
    value: 1,
  );

  /// The list is on its way to a message ([_jumpTo]), whose pages are still
  /// loading while [_finding].
  bool _jumping = false, _finding = false;

  /// Counts what moves the list ([_jumpTo], [_revealUnread]): the last one
  /// to start wins.
  int _moves = 0;

  /// Each row's place in the list, from the newest, by its key.
  Map<String, int> _places = const {};

  /// The unread divider, worked out once when the chat opened: before
  /// [_unreadId], counting [_unreadCount] messages. It stays until the
  /// chat is opened again.
  bool _unreadDone = false;
  String? _unreadId;
  int _unreadCount = 0;

  /// The divider's key in [_anchors] and [_places].
  static const _unreadAnchor = '\u0000unread';

  /// This chat's Realtime channel (null on sample data).
  ChatChannel? _channel;

  /// A `typing: true` went out and no `false` since.
  bool _typingSent = false;

  /// Runs for 3 s after a `typing: true`; the next goes out once it's done.
  Timer? _typingThrottle;

  /// Other members typing, each with the timer that removes them 5 s after
  /// their last `typing: true`. Only the header listens to [_typingIds].
  final Map<String, Timer> _typing = {};
  final ValueNotifier<Set<String>> _typingIds = ValueNotifier(const {});

  /// A direct chat's refresh of the header's last seen, a minute after the
  /// room last loaded ([_restartLastSeen]).
  Timer? _lastSeenTimer;

  /// The refresh has run since the room last loaded: the header reads
  /// [chatLastSeenProvider], the newer value. Until then the room's own
  /// `other_last_seen_at` serves, so opening the chat costs no second
  /// GET /chats/{id}.
  bool _lastSeenPolled = false;

  /// The app is in the background (hidden or paused), where it makes no
  /// request (me.md § Last seen).
  bool _inBackground = false;

  /// This chat's route, watched for a page pushed over it (a profile, the
  /// session): its secondary animation runs while one is.
  ModalRoute<Object?>? _route;

  /// Messages came while the chat couldn't be seen: they're marked read
  /// once it can, not before, so read receipts and the push stay honest.
  bool _readPending = false;

  /// [_open] has marked the chat read: what comes from here on is new.
  bool _opened = false;

  /// The chat couldn't load as it opened: [_open] runs again once it has,
  /// or only [_loadUnread].
  bool _openAgain = false, _unreadAgain = false;

  /// A page back to the unread divider failed at first: it comes later, and
  /// the list doesn't move to it any more.
  bool _unreadLate = false;

  /// Messages that came over Realtime while the chat was open.
  final Set<String> _live = {};

  /// A reload is on its way; [_reloadAgain] once more after it, for what
  /// changed since it started. However many events a busy group sends, the
  /// chat has one reload running and at most one waiting.
  bool _reloading = false, _reloadAgain = false;

  /// An older page is on its way, or failed: then only Try again loads it.
  bool _loadingOlder = false, _olderFailed = false;

  /// On screen: the app in the foreground and no page over the chat (a
  /// sheet or dialog leaves it in view).
  bool get _inView =>
      !_inBackground && (_route?.secondaryAnimation?.isDismissed ?? true);

  ChatMessagesNotifier get _history =>
      ref.read(chatMessagesProvider(widget.chatId).notifier);

  /// A new text message (realtime.md § Handling events).
  void _onLiveMessage(String id) {
    if (!mounted) return;
    _live.add(id);
    unawaited(_history.loadNewer(id));
  }

  /// Anything else changed, or may have while the channel was down.
  Future<void> _reload() async {
    if (!mounted) return;
    if (_reloading) {
      _reloadAgain = true;
      return;
    }
    _reloading = true;
    // Offline until now: the room and the messages wait for my id from Me.
    retryFailed(ref, [meProvider]);
    do {
      _reloadAgain = false;
      await _actions.reload(widget.chatId);
    } while (_reloadAgain && mounted);
    _reloading = false;
  }

  /// [arrived], from others, are in the chat: read if it's in view.
  void _readArrived(List<ChatMessage> arrived) =>
      _readIfInView(counted: !arrived.every((m) => _live.contains(m.id)));

  void _readIfInView({required bool counted}) {
    if (_inView) {
      _markRead(counted: counted);
    } else {
      _readPending = true;
    }
  }

  /// The chat is in view again: what came meanwhile is read now.
  void _catchUpRead() {
    if (!mounted || !_readPending || !_inView) return;
    _readPending = false;
    _markRead(counted: true);
  }

  void _onCovered(AnimationStatus status) {
    if (status != AnimationStatus.dismissed) return;
    _catchUpRead();
    // Once the page that was over it is gone and has left its draft.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _takeDraftBack()) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _short = _isShort();
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.secondaryAnimation?.removeStatusListener(_onCovered);
      _route = route;
      route?.secondaryAnimation?.addStatusListener(_onCovered);
    }
  }

  /// The Unblock prompt after a refused send is open: further refusals
  /// don't open another.
  bool _unblockOffered = false;

  final FocusNode _focus = FocusNode();

  /// The message the composer replies to (swipe or "Reply").
  MessageQuote? _replyTo;

  /// My message the composer edits ("Edit"); exclusive with [_replyTo].
  ChatMessage? _editing;

  /// What the field held before "Edit", put back when edit mode ends.
  TextEditingValue _draft = TextEditingValue.empty;

  /// The edit's PATCH is on its way: Save waits.
  bool _saving = false;

  /// Mentions picked in the composer: user id to the name written after
  /// "@". The ids are sent in `mentions` (chats.md § Mentions).
  final Map<String, String> _mentioned = {};

  /// Members offered for the "@…" word at the cursor; empty when none.
  List<ProfileSummary> _suggestions = const [];

  /// Where that "@…" word is in the composer's text.
  TextRange? _mentionWord;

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

  /// The message a quote jumped to, pulsing for a moment.
  String? _highlighted;
  Timer? _highlightTimer;

  /// The message held in the focus view: its row is hidden meanwhile (the
  /// view draws it again).
  String? _focusedId;

  /// Messages an emoji is flying to: their reaction chip waits unseen.
  final Set<String> _flying = {};

  /// Messages whose reaction chip pops in this frame.
  final Set<String> _popping = {};

  @override
  void initState() {
    super.initState();
    _uploader = ref.read(mediaUploaderProvider);
    _actions = ref.read(chatActionsProvider);
    _drafts = ref.read(chatDraftsProvider);
    if (_drafts.take(widget.chatId) case final draft?) {
      _useDraft(draft);
    } else {
      unawaited(_restoreDraft());
    }
    _scroll.addListener(_onScroll);
    _text.addListener(_onComposerChange);
    _text.addListener(_onMentionChange);
    _focus.addListener(_onComposerChange);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open();
    });
  }

  /// Reads my last read position for the unread divider, then marks the
  /// chat read if it has unread messages. Runs again when the chat loads
  /// after all, if it couldn't at first ([_openAgain]).
  Future<void> _open() async {
    String? meId;
    final chat = chatMessagesProvider(widget.chatId);
    // Kept from an earlier visit: shown at once, while the room and the
    // latest messages load again.
    if (ref.read(chat) case AsyncValue(hasValue: true, isLoading: false)) {
      _history.dropOlder();
      unawaited(_reload());
    }
    var unread = false;
    try {
      // Opened straight from a push or link, Me may still be loading.
      meId = (await ref.read(meProvider.future)).id;
      final room = await ref.read(chatProvider(widget.chatId).future);
      _openedLastRead = room.memberRows
          .where((m) => m.user.id == meId)
          .firstOrNull
          ?.lastReadAt;
      unread = room.hasUnread;
    } on Object catch (_) {
      // No divider; the screen shows the error, or the device copy.
    }
    if (!mounted) return;
    _restartLastSeen();
    // Offline, my id is Me's device copy's, and the channel's first
    // subscription loads the chat. Without one the room can't load either.
    meId ??= ref.read(meProvider).value?.id;
    if (meId != null) {
      _channel ??= ref
          .read(chatLiveProvider)
          ?.watch(
            widget.chatId,
            meId: meId,
            onMessage: _onLiveMessage,
            onRoomChange: _reload,
            onTyping: _onTyping,
          );
    }
    try {
      final messages = await ref.read(chat.future);
      if (!mounted) return;
      _opened = true;
      // The room may have loaded before the last of them came.
      if (unread || _unreadIn(messages).isNotEmpty) {
        _readIfInView(counted: true);
        await _loadUnread();
      } else {
        // The list may still count what was read on another device.
        ref.invalidate(chatsProvider);
        setState(() => _lastReadKnown = true);
      }
    } on Object catch (_) {
      // No divider; the screen shows the error.
      _openAgain = true;
    }
  }

  /// Loads the messages up to where the divider goes. When a page fails,
  /// again the next time the chat loads ([_unreadAgain]), still from
  /// [_openedLastRead]: the room's own is past them by then.
  Future<void> _loadUnread() async {
    try {
      await _history.loadBackTo(_openedLastRead);
    } on Object catch (_) {
      _unreadAgain = _unreadLate = true;
      return;
    }
    if (mounted) setState(() => _lastReadKnown = true);
  }

  /// The messages from others after my last read as the chat opened; all of
  /// them when I had never read it.
  List<ChatMessage> _unreadIn(List<ChatMessage> messages) {
    final since = _openedLastRead;
    return [
      for (final m in messages)
        if (!m.isMine &&
            !m.isSystem &&
            (since == null || m.sentAt.isAfter(since)))
          m,
    ];
  }

  /// "Try again" after the chat couldn't load.
  void _retryLoad() => retryFailed(ref, [
    meProvider,
    chatProvider(widget.chatId),
    chatMessagesProvider(widget.chatId),
  ]);

  // ------------------------------------------------------------ draft

  /// What the composer holds, for the next visit. An edit isn't part of it:
  /// Back asks first ([_leaveEdit]).
  ChatDraft get _asDraft => ChatDraft(
    text: _editing == null ? _text.text : _draft.text,
    replyTo: _replyTo,
    mentions: Map.of(_mentioned),
    attachments: List.of(_picked),
    device: List.of(_devicePicked),
  );

  /// The chat's draft is this page's: it was put in the composer or kept from
  /// it. Until then an empty composer doesn't mean there is none: it's still
  /// being read, or another page of the same chat has it.
  bool _hasDraft = false;

  /// The text the last draft came with.
  String _draftText = '';

  /// Keeps what the composer holds, with [leaving] as the page closes.
  void _keepDraft({bool leaving = false}) {
    final draft = _asDraft;
    if (draft.isEmpty && !_hasDraft) return;
    _hasDraft = true;
    if (leaving) {
      _drafts.leave(widget.chatId, draft);
    } else {
      _drafts.save(widget.chatId, draft);
    }
  }

  void _useDraft(ChatDraft draft) {
    _hasDraft = true;
    _draftText = draft.text;
    _text.value = TextEditingValue(
      text: draft.text,
      selection: TextSelection.collapsed(offset: draft.text.length),
    );
    _replyTo = draft.replyTo;
    _mentioned
      ..clear()
      ..addAll(draft.mentions);
    _picked.addAll(draft.attachments);
    _devicePicked.addAll(draft.device);
  }

  /// The draft an earlier run of the app left, unless something is written
  /// already.
  Future<void> _restoreDraft() async {
    final draft = await _drafts.read(widget.chatId);
    if (draft == null || !mounted || !_asDraft.isEmpty || _editing != null) {
      return;
    }
    setState(() => _useDraft(draft));
  }

  /// The same chat was open over this page (Message on the profile behind the
  /// header): what its composer was left with goes on here, also when that is
  /// nothing, as it was sent. Not when something else is written here already.
  /// Returns whether the composer changed.
  bool _takeDraftBack() {
    final untouched = _text.text.isEmpty || _text.text == _draftText;
    if (_editing != null || !untouched) return false;
    final draft = _drafts.take(widget.chatId);
    if (draft == null) return false;
    _useDraft(draft);
    return true;
  }

  /// A direct chat's "online" / "last seen" follows the clock and the
  /// other person (me.md § Last seen): a minute after the room last loaded
  /// (each load brings a fresh `other_last_seen_at`), and every minute
  /// after that, the small last seen provider refetches and the label is
  /// worked out again. Not in the background, and not while my own last
  /// seen is Nobody, which hides everyone else's from me.
  void _restartLastSeen() {
    _lastSeenTimer?.cancel();
    _lastSeenTimer = null;
    final room = ref.read(chatProvider(widget.chatId)).value;
    if (_inBackground || room == null || !room.isDirect) return;
    _lastSeenTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      if (ref.read(meProvider).value?.lastSeenVisibility == 'nobody') return;
      ref.invalidate(chatLastSeenProvider(widget.chatId));
      setState(() => _lastSeenPolled = true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _inBackground = false;
        _restartLastSeen();
        _catchUpRead();
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _inBackground = true;
        _lastSeenTimer?.cancel();
        _lastSeenTimer = null;
        // Android may close the app from here on.
        if (_takeDraftBack()) setState(() {});
        _keepDraft();
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  // ------------------------------------------------------------ typing

  /// Sends my typing state as the composer changes (realtime.md § Typing):
  /// `true` while the field has text and focus, at most every 3 s; `false`
  /// once when that ends. Editing a sent message isn't typing a new one, so
  /// it sends nothing (and ends a `true` already sent).
  void _onComposerChange() {
    if (_editing != null) {
      _stopTyping();
      return;
    }
    final channel = _channel;
    final room = ref.read(chatProvider(widget.chatId)).value;
    // The insert policy refuses typing from the recipient of a pending
    // request and in a declined one (realtime.md § Authorization).
    if (channel == null ||
        room == null ||
        room.isIncomingRequest ||
        room.requestStatus == 'declined') {
      return;
    }
    if (!_focus.hasFocus || _text.text.trim().isEmpty) {
      _stopTyping();
      return;
    }
    if (_typingThrottle != null) return;
    channel.sendTyping(true);
    _typingSent = true;
    _typingThrottle = Timer(const Duration(seconds: 3), () {
      _typingThrottle = null;
    });
  }

  /// Sends `typing: false` if a `true` went out since the last one. The
  /// 3 s between `true`s keeps running, so typing, clearing and typing
  /// again doesn't send one per keystroke.
  void _stopTyping() {
    if (!_typingSent) return;
    _typingSent = false;
    _channel?.sendTyping(false);
  }

  /// Another member's typing event. Shown for 5 s after their last `true`;
  /// my own id and anyone who isn't a member are ignored, since Broadcast
  /// passes on whatever a member sends.
  void _onTyping(String userId, bool typing) {
    if (!mounted) return;
    final room = ref.read(chatProvider(widget.chatId)).value;
    final meId = room?.meId ?? ref.read(meProvider).value?.id;
    if (room == null ||
        userId == meId ||
        !room.memberRows.any((m) => m.user.id == userId)) {
      return;
    }
    _typing.remove(userId)?.cancel();
    if (typing) {
      _typing[userId] = Timer(const Duration(seconds: 5), () {
        _typing.remove(userId);
        _typingIds.value = {..._typing.keys};
      });
    }
    _typingIds.value = {..._typing.keys};
  }

  /// The header line while others type: "typing…" in a direct chat, else
  /// "Bima is typing…", "Bima and Tika are typing…", "3 people are
  /// typing…" (names in member order). Null while nobody types.
  String? _typingLabel(ChatRoom room) {
    if (_typing.isEmpty) return null;
    if (room.isDirect) return 'typing…';
    final names = [
      for (final m in room.memberRows)
        if (_typing.containsKey(m.user.id)) m.user.firstName,
    ];
    return switch (names) {
      [] => null,
      [final one] => '$one is typing…',
      [final a, final b] => '$a and $b are typing…',
      _ => '${names.length} people are typing…',
    };
  }

  /// The keyboard's height at the last metrics change.
  double _keyboard = 0;

  /// The keyboard leaves less than [_shortHeight] under the status bar (a
  /// phone in landscape): the header and the pinned message make way for the
  /// message box and the newest message until it closes.
  bool _short = false;
  static const _shortHeight = 240.0;

  bool _isShort() {
    final view = View.of(context);
    final left =
        view.physicalSize.height -
        view.viewInsets.bottom -
        view.viewPadding.top;
    return view.viewInsets.bottom > 0 &&
        left < _shortHeight * view.devicePixelRatio;
  }

  /// Closing the keyboard (Back) ends typing: the field lets go of the
  /// focus, so a sheet closing later doesn't bring the keyboard back.
  @override
  void didChangeMetrics() {
    final keyboard = View.of(context).viewInsets.bottom;
    if (_keyboard > 0 && keyboard == 0 && _focus.hasFocus) _focus.unfocus();
    _keyboard = keyboard;
    final short = _isShort();
    if (short != _short) setState(() => _short = short);
  }

  void _markRead({required bool counted}) => unawaited(
    _actions
        .markRead(widget.chatId, counted: counted)
        .catchError((Object _) {}),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _route?.secondaryAnimation?.removeStatusListener(_onCovered);
    _text.removeListener(_onComposerChange);
    _text.removeListener(_onMentionChange);
    _focus.removeListener(_onComposerChange);
    _stopTyping();
    _typingThrottle?.cancel();
    _channel?.close();
    for (final timer in _typing.values) {
      timer.cancel();
    }
    _typing.clear();
    _typingIds.dispose();
    _lastSeenTimer?.cancel();
    _highlightTimer?.cancel();
    _scrollIdle?.cancel();
    _focus.dispose();
    _takeDraftBack();
    _keepDraft(leaving: true);
    _listFade.dispose();
    _text.dispose();
    _scroll.dispose();
    _scrolledUp.dispose();
    _arrivals.dispose();
    _floatingDay.dispose();
    _scrolling.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ sending

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _toLatest();
    });
  }

  /// Scrolls to the newest message (long, enter); jumps when it is more
  /// than [_jumpDistance] away or under reduced motion. Clears the badge.
  void _toLatest() {
    _arrivals.value = 0;
    if (!_scroll.hasClients) return;
    // The list is reversed: offset 0 is the newest message.
    final duration = TikumMotion.of(context, TikumMotion.long);
    if (duration == Duration.zero || _scroll.offset > _jumpDistance) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: duration, curve: TikumMotion.enter);
    }
  }

  /// Half a screen up shows the jump button; reaching the bottom by hand
  /// clears its badge.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    _scrolledUp.value = position.pixels > position.viewportDimension / 2;
    if (position.pixels <= _nearBottom) _arrivals.value = 0;
    // Ahead of the finger; the row at the top loads the page otherwise.
    if (position.extentAfter < position.viewportDimension && !_olderFailed) {
      unawaited(_loadOlder());
    }
  }

  Future<void> _loadOlder() async {
    if (!mounted || _loadingOlder) return;
    _loadingOlder = true;
    try {
      await _history.loadOlder();
      if (_olderFailed && mounted) setState(() => _olderFailed = false);
    } on TikumApiException catch (_) {
      if (mounted) setState(() => _olderFailed = true);
    } finally {
      _loadingOlder = false;
    }
  }

  static String _messageOf(Object error) =>
      error is TikumApiException ? error.message : genericErrorMessage;

  /// Marks the messages from others that [next] brings read, and counts
  /// them while the list is scrolled up.
  void _onMessages(
    AsyncValue<List<ChatMessage>>? previous,
    AsyncValue<List<ChatMessage>> next,
  ) {
    final before = previous?.value;
    final after = next.value;
    // The message being edited was unsent or deleted elsewhere.
    final editing = _editing;
    if (editing != null && after != null) {
      final now = after.where((m) => m.id == editing.id).firstOrNull;
      if (now == null || now.isUnsent) _cancelEdit();
    }
    if (before == null || after == null || after.isEmpty) return;
    final known = {for (final m in before) m.id};
    final newest = before.lastOrNull?.sentAt;
    final arrived = [
      for (final m in after)
        if (!m.isMine &&
            !m.isSystem &&
            !known.contains(m.id) &&
            // Not an older page.
            (newest == null || !m.sentAt.isBefore(newest)))
          m,
    ];
    if (arrived.isEmpty) return;
    if (_opened) _readArrived(arrived);
    if (_scroll.hasClients && _scroll.offset > _nearBottom) {
      _arrivals.value += arrived.length;
    }
  }

  /// A drag shows the day of the topmost message over the list; it fades
  /// out 1.2 s after the scrolling stops.
  bool _onScrollNotification(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _scrollIdle?.cancel();
      _updateFloatingDay();
      _scrolling.value = true;
    } else if (n is ScrollUpdateNotification && _scrolling.value) {
      _scrollIdle?.cancel();
      _updateFloatingDay();
    } else if (n is ScrollEndNotification && _scrolling.value) {
      _scrollIdle?.cancel();
      _scrollIdle = Timer(const Duration(milliseconds: 1200), () {
        if (mounted) _scrolling.value = false;
      });
    }
    return false;
  }

  /// The day of the topmost message row in view.
  void _updateFloatingDay() {
    final list = _listKey.currentContext?.findRenderObject();
    if (list is! RenderBox || !list.hasSize) return;
    final top = list.localToGlobal(Offset.zero).dy;
    String? day;
    var highest = double.infinity;
    for (final MapEntry(:key, :value) in _anchors.entries) {
      final label = _dayOf[key];
      if (label == null || !value.mounted) continue;
      final box = value.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final y = box.localToGlobal(Offset.zero).dy;
      if (y + box.size.height <= top || y >= highest) continue;
      highest = y;
      day = label;
    }
    if (day != null) _floatingDay.value = day;
  }

  /// The message shows at once as "Sending…" and the composer is free for
  /// the next one; the outbox uploads and posts it after any still on
  /// their way. While editing, Send saves the edit instead ([_saveEdit]).
  void _send() {
    if (_editing != null) {
      unawaited(_saveEdit());
      return;
    }
    final text = _text.text.trim();
    if (text.isEmpty && _picked.isEmpty && _devicePicked.isEmpty) return;
    if (_picked.length + _devicePicked.length > maxAttachmentsPerMessage) {
      showTikumToast(context, tooManyAttachmentsMessage);
      return;
    }
    final room = ref.read(chatProvider(widget.chatId)).value;
    final mentions = room == null || room.isDirect
        ? const <String>[]
        : _mentionIds(text);
    // Like WhatsApp, sending jumps straight to the newest message, so the
    // new bubble is built in this frame even when the chat was scrolled up
    // (it opens at the unread divider).
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    _stopTyping();
    ref
        .read(chatOutboxProvider(widget.chatId).notifier)
        .send(
          text,
          attachments: List.of(_picked),
          device: List.of(_devicePicked),
          replyTo: _replyTo,
          mentions: mentions,
        );
    _mentioned.clear();
    _text.clear();
    setState(() {
      _picked.clear();
      _devicePicked.clear();
      _replyTo = null;
    });
    _keepDraft();
    _scrollToBottom();
  }

  // ------------------------------------------------------------ editing

  /// "Edit": the composer holds [m]'s text, focused, with the edit bar in
  /// place of a reply. The field's draft waits in [_draft], and the reply
  /// with it.
  void _startEdit(ChatMessage m) {
    final text = m.content ?? '';
    if (_editing == null) _draft = _text.value;
    setState(() {
      _editing = m;
      _suggestions = const [];
      _mentionWord = null;
    });
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  /// Leaves edit mode and puts the draft back in the field.
  void _cancelEdit() {
    if (_editing == null) return;
    setState(() => _editing = null);
    _text.value = _draft;
    _draft = TextEditingValue.empty;
  }

  /// Back while editing: a changed text asks first, since it can't be kept
  /// as a draft of the chat.
  Future<void> _leaveEdit() async {
    final m = _editing;
    if (m == null) return;
    final nav = Navigator.of(context);
    if (_text.text.trim() != (m.content ?? '').trim()) {
      final discard = await showTikumDialog<bool>(
        context,
        builder: (dialogContext) => TikumDialog(
          title: 'Discard changes?',
          cancelLabel: 'Keep editing',
          confirmLabel: 'Discard',
          confirmVariant: TikumButtonVariant.secondaryDestructive,
          onConfirm: () => Navigator.of(dialogContext).pop(true),
        ),
      );
      if (discard != true || !mounted) return;
    }
    _cancelEdit();
    if (nav.canPop()) nav.pop();
  }

  /// PATCH /chats/{id}/messages/{message_id} with the field's text. The
  /// same text as sent only leaves edit mode; on an error the text stays
  /// in the field.
  Future<void> _saveEdit() async {
    final m = _editing;
    if (m == null || _saving) return;
    final text = _text.text.trim();
    if (text == (m.content ?? '').trim()) {
      _cancelEdit();
      return;
    }
    if (text.isEmpty && !m.hasMedia && m.location == null) return;
    _stopTyping();
    setState(() => _saving = true);
    try {
      await _actions.edit(widget.chatId, m.id, text);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      if (_offerUnblock(e.code)) return;
      showTikumToast(context, switch (e.code) {
        'EDIT_WINDOW_CLOSED' => 'You can only edit a message for 15 minutes',
        'NOT_FOUND' => "You can't edit this message anymore",
        _ => e.message,
      });
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (_editing?.id == m.id) _cancelEdit();
  }

  // ------------------------------------------------------------ mentions

  /// A name goes on after "@Bima" in "@Bimasakti".
  static final _nameChar = RegExp(r'[A-Za-z0-9_]');

  /// The ids of [_mentioned] whose "@Name" is still in [text], at most 20
  /// (chats.md § Mentions).
  List<String> _mentionIds(String text) {
    bool written(String name) {
      final needle = '@$name';
      var from = 0;
      while (true) {
        final at = text.indexOf(needle, from);
        if (at < 0) return false;
        final end = at + needle.length;
        if (end >= text.length || !_nameChar.hasMatch(text[end])) return true;
        from = end;
      }
    }

    return {
      for (final MapEntry(:key, :value) in _mentioned.entries)
        if (written(value)) key,
    }.take(20).toList();
  }

  /// The "@…" word the cursor is in, in a group or session chat: its range
  /// and what follows the "@". Null elsewhere, while editing, and when the
  /// text after "@" has a space.
  (TextRange, String)? _mentionQuery() {
    final value = _text.value;
    final selection = value.selection;
    if (!selection.isValid || !selection.isCollapsed) return null;
    final text = value.text;
    final cursor = selection.baseOffset;
    if (cursor < 0 || cursor > text.length) return null;
    var start = cursor;
    while (start > 0 && !_isSpace(text[start - 1])) {
      start--;
    }
    if (start >= text.length || text[start] != '@') return null;
    var end = cursor;
    while (end < text.length && !_isSpace(text[end])) {
      end++;
    }
    final query = text.substring(start + 1, cursor);
    if (query.contains('@')) return null;
    return (TextRange(start: start, end: end), query);
  }

  static bool _isSpace(String c) => c.trim().isEmpty;

  /// Offers the room's other members for the "@…" word at the cursor,
  /// matched by the start of their first name, full name or username.
  void _onMentionChange() {
    if (!mounted) return;
    final room = ref.read(chatProvider(widget.chatId)).value;
    final meId = room?.meId ?? ref.read(meProvider).value?.id;
    final found = room == null || room.isDirect || _editing != null
        ? null
        : _mentionQuery();
    var matches = const <ProfileSummary>[];
    if (room != null && found != null) {
      final q = found.$2.toLowerCase();
      matches = [
        for (final p in room.members)
          if (p.id != meId &&
              (p.firstName.toLowerCase().startsWith(q) ||
                  p.name.toLowerCase().startsWith(q) ||
                  p.username.toLowerCase().startsWith(q)))
            p,
      ];
    }
    final word = matches.isEmpty ? null : found?.$1;
    final same =
        word == _mentionWord &&
        matches.length == _suggestions.length &&
        [
          for (var i = 0; i < matches.length; i++)
            matches[i].id == _suggestions[i].id,
        ].every((s) => s);
    if (same) return;
    setState(() {
      _suggestions = matches;
      _mentionWord = word;
    });
  }

  /// Puts "@FirstName " in place of the "@…" word and remembers whom it
  /// stands for. When another member has the same first name, it's
  /// "@Full Name ", so each name stands for one member.
  void _pickMention(ProfileSummary p) {
    final word = _mentionWord;
    if (word == null) return;
    final text = _text.text;
    if (word.end > text.length) return;
    final shared = ref
        .read(chatProvider(widget.chatId))
        .requireValue
        .members
        .any((o) => o.id != p.id && o.firstName == p.firstName);
    final name = shared ? p.name : p.firstName;
    final insert = '@$name ';
    final end = word.end < text.length && text[word.end] == ' '
        ? word.end + 1
        : word.end;
    _mentioned[p.id] = name;
    _text.value = TextEditingValue(
      text: text.replaceRange(word.start, end, insert),
      selection: TextSelection.collapsed(offset: word.start + insert.length),
    );
  }

  /// The members for the "@…" word above the composer: about four rows,
  /// then it scrolls.
  Widget _mentionList(String meId) {
    final colors = context.colors;
    return Material(
      color: colors.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.border)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 4 * 60),
          child: ListView(
            key: const ValueKey('mention-suggestions'),
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(
              horizontal: TikumSpace.page,
              vertical: TikumSpace.xs,
            ),
            children: [
              for (final p in _suggestions)
                _personRow(
                  p,
                  meId,
                  subtitle: '@${p.username}',
                  onTap: () => _pickMention(p),
                ),
            ],
          ),
        ),
      ),
    );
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
          TikumSheetActionRow(
            icon: TikumIcons.pin,
            label: 'Location',
            onTap: () {
              Navigator.of(sheetContext).pop();
              unawaited(_shareLocation());
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Text(
              'Up to $maxAttachmentsPerMessage items. Videos can be up to 1 minute.',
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

  /// "Location" in the attach sheet: the picked point goes out as a
  /// message, with its caption (chats.md § Share a location).
  Future<void> _shareLocation() async {
    final picked = await Navigator.of(context).push(shareLocationRoute());
    if (picked == null || !mounted) return;
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    ref
        .read(chatOutboxProvider(widget.chatId).notifier)
        .send(picked.caption, replyTo: _replyTo, location: picked.location);
    setState(() => _replyTo = null);
    _scrollToBottom();
  }

  /// A shared location in Google Maps, outside Tikum (Maps URLs).
  void _openMap(ChatLocation l) => unawaited(
    _launch(
      Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=${l.lat},${l.lng}',
      ),
    ),
  );

  /// [l] in its bubble; [live] bubbles open it in Google Maps.
  Widget _locationCard(
    ChatLocation l, {
    required bool mine,
    bool live = true,
  }) => TikumLocationCard(
    lat: l.lat,
    lng: l.lng,
    name: l.name,
    address: l.address,
    onAccent: mine,
    onTap: live ? () => _openMap(l) : null,
  );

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
      showTikumToast(context, 'Choose a video up to 1 minute long');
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
      if (mounted) {
        showTikumToast(
          context,
          "Couldn't prepare this video. "
          'Try another one.',
        );
      }
      return null;
    }
    if (!mounted) {
      uploader.discard(compressed); // the chat closed meanwhile
      return null;
    }
    if (compressed.sizeBytes > maxChatMediaBytes) {
      uploader.discard(compressed);
      showTikumToast(context, 'Choose a video under 50 MB');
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

  /// Unsend for everyone: folds away at once; the DELETE waits for the Undo
  /// toast. The bubble stays folded until the chat has it unsent, then
  /// shows that line.
  Future<void> _unsend(ChatMessage m) async {
    final id = m.id;
    final chatId = widget.chatId;
    if (!_unsending.add(id)) return;
    setState(() => _hidden.add(id));
    var sent = false;
    try {
      sent = await deferWithUndo(
        'Message unsent',
        () => _actions.unsend(chatId, id),
      );
    } finally {
      _unsending.remove(id);
      if (mounted) {
        setState(() {
          if (!sent) _reveal(id);
        });
      }
    }
  }

  /// Opens an unsent bubble back (Undo, or the DELETE failed).
  void _reveal(String id) {
    _hidden.remove(id);
    _folded.remove(id);
  }

  /// Delete for me: folds away at once; the request waits for the Undo
  /// toast like [_unsend].
  Future<void> _deleteForMe(ChatMessage m) async {
    final id = m.id;
    final chatId = widget.chatId;
    if (!_deleting.add(id)) return;
    setState(() => _hidden.add(id));
    try {
      final sent = await deferWithUndo(
        'Message deleted for you',
        () => _actions.hide(chatId, id),
      );
      if (!mounted) return;
      if (!sent) {
        setState(() => _reveal(id));
        return;
      }
      // The reloaded list leaves it out.
      await ref
          .read(chatMessagesProvider(chatId).future)
          .catchError((Object _) => const <ChatMessage>[]);
    } finally {
      _deleting.remove(id);
    }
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
      // Left the chat meanwhile: a disposed screen can't read providers.
      if (!mounted) return;
      await ref.read(chatMessagesProvider(widget.chatId).future);
    } on TikumApiException catch (e) {
      if (mounted && !_offerUnblock(e.code)) showTikumToast(context, e.message);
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

  /// Swipe or "Reply": the composer quotes [m] and takes the focus. A reply
  /// leaves edit mode, with the draft back in the field.
  void _startReply(ChatMessage m) {
    _cancelEdit();
    setState(() => _replyTo = MessageQuote.of(m));
    _focus.requestFocus();
  }

  /// "You" for me, else the first name.
  String _nameOf(ProfileSummary p, String meId) =>
      p.id == meId ? 'You' : p.firstName;

  /// [p]'s name colour in a quote: accent text for me, else their avatar
  /// colour.
  Color _colorOf(ProfileSummary p, String meId) =>
      p.id == meId ? context.colors.accent : avatarColorFor(p.id);

  /// [q] for a bubble ([jump]: tapping it shows the quoted message) or the
  /// composer.
  TikumQuote _quote(MessageQuote q, String meId, {bool jump = true}) =>
      TikumQuote(
        name: _nameOf(q.sender, meId),
        text: q.text,
        color: _colorOf(q.sender, meId),
        onTap: jump && q.unsentAt == null ? () => _jumpTo(q.id) : null,
      );

  /// Scrolls to the message [id] and pulses its bubble. The pages back to it
  /// load first when it isn't in the list yet. A row that isn't built is out
  /// of view: the list fades out for the way there.
  Future<void> _jumpTo(String id) async {
    if (_jumping) return;
    final row = _anchors[id];
    if (!_hidden.contains(id) && row != null && row.mounted) {
      await Scrollable.ensureVisible(
        row,
        alignment: 0.5,
        duration: TikumMotion.of(context, TikumMotion.long),
        curve: TikumMotion.standard,
      );
      if (mounted) _flash(id);
      return;
    }
    var problem = "This message isn't in the chat anymore";
    var found = false;
    setState(() => _jumping = _finding = true);
    try {
      found = !_hidden.contains(id) && await _has(id);
      if (!mounted) return;
      setState(() => _finding = false);
      if (found) {
        final move = ++_moves;
        await _fadeList(0);
        final row = await _seek(id, move);
        if (!mounted) return;
        if (row != null && row.mounted) {
          await Scrollable.ensureVisible(row, alignment: 0.5);
        }
        found = row != null;
      }
    } on Object catch (e) {
      problem = _messageOf(e);
      found = false;
    } finally {
      _jumping = false;
      if (mounted) {
        setState(() => _finding = false);
        unawaited(_fadeList(1));
      }
    }
    if (!mounted) return;
    if (found) {
      _flash(id);
    } else {
      showTikumToast(context, problem);
    }
  }

  /// Message [id] is in the list, once the pages back to it are loaded.
  Future<bool> _has(String id) async {
    final shown = ref.read(chatMessagesProvider(widget.chatId)).value;
    return (shown?.any((m) => m.id == id) ?? false) ||
        await _history.loadTo(id);
  }

  /// Fades the list to [opacity]; at once under reduced motion. Done too
  /// when another fade takes over.
  Future<void> _fadeList(double opacity) async {
    if (!mounted) return;
    if (TikumMotion.reduced(context)) {
      _listFade.value = opacity;
    } else {
      try {
        await _listFade.animateTo(opacity, curve: TikumMotion.fade).orCancel;
      } on TickerCanceled {
        // A plain TickerFuture would never complete.
      }
    }
  }

  /// Moves the list until the row [key] is built, and returns its context;
  /// null when it isn't in the list, or another move than [move] started.
  /// Rows are built only as they scroll in, so the list goes to about where
  /// the row's place puts it, then a screen at a time towards it.
  Future<BuildContext?> _seek(String key, int move) async {
    await WidgetsBinding.instance.endOfFrame; // draws what has just loaded
    for (var i = 0; i <= _places.length; i++) {
      if (!mounted || !_scroll.hasClients || move != _moves) return null;
      final row = _anchors[key];
      if (row != null && row.mounted) return row;
      final place = _places[key];
      if (place == null) return null;
      final built = [for (final k in _anchors.keys) ?_places[k]];
      final position = _scroll.position;
      final double to;
      if (i == 0) {
        to = position.maxScrollExtent * place / _places.length;
      } else {
        // Reversed: older rows are at larger offsets.
        final older = built.every((p) => p < place);
        to =
            position.pixels + (older ? 0.8 : -0.8) * position.viewportDimension;
      }
      position.jumpTo(
        to.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      await WidgetsBinding.instance.endOfFrame;
    }
    return null;
  }

  void _flash(String id) {
    _highlightTimer?.cancel();
    setState(() => _highlighted = id);
    _highlightTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _highlighted = null);
    });
  }

  /// Keeps the divider 8 px under the top for the first second: rows below
  /// it can still grow as they load (an invite link's ticket stub), which
  /// would push it out of view. Stops as soon as the user scrolls.
  Future<void> _holdUnread() async {
    // Growth below the divider doesn't change the offset of a reversed
    // list; any other change means something else scrolled it.
    var expected = _scroll.position.pixels;
    for (var i = 0; i < 60 && mounted; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (position.isScrollingNotifier.value ||
          (position.pixels - expected).abs() > 1) {
        return;
      }
      final anchor = _anchors[_unreadAnchor];
      final box = anchor != null && anchor.mounted
          ? anchor.findRenderObject()
          : null;
      final viewport = box == null ? null : RenderAbstractViewport.maybeOf(box);
      if (box == null || viewport == null) return;
      final atTop = math.min(
        viewport.getOffsetToReveal(box, 1).offset + 8,
        position.maxScrollExtent,
      );
      if ((position.pixels - atTop).abs() > 1) position.jumpTo(atTop);
      expected = position.pixels;
    }
  }

  /// Opens the list with the unread divider in view, 8 px under the top of
  /// the list (the bottom stays put when it is in view already).
  Future<void> _revealUnread() async {
    // Someone on the way to a message, or reading further up, stays there.
    if (_jumping) return;
    if (!_scroll.hasClients || _scroll.offset > 1) {
      return _fadeList(1);
    }
    final move = ++_moves;
    var row = _anchors[_unreadAnchor];
    if (row == null || !row.mounted) {
      await _fadeList(0);
      row = await _seek(_unreadAnchor, move);
    }
    if (!mounted || move != _moves) return;
    unawaited(_fadeList(1));
    final box = row != null && row.mounted ? row.findRenderObject() : null;
    final viewport = box == null ? null : RenderAbstractViewport.maybeOf(box);
    if (box == null || viewport == null) return;
    final position = _scroll.position;
    // Reversed: a larger offset moves the divider down the screen.
    final atTop = viewport.getOffsetToReveal(box, 1).offset + 8;
    if (position.pixels < atTop) {
      position.jumpTo(math.min(atTop, position.maxScrollExtent));
      await _holdUnread();
    }
  }

  /// Works out the unread divider once, when my last read and the messages
  /// are both known: before the first message from someone else after it,
  /// or the first one at all when I have never read the chat.
  void _placeUnread(List<ChatMessage> messages) {
    if (_unreadDone || !_lastReadKnown) return;
    _unreadDone = true;
    final unread = _unreadIn(messages);
    if (unread.isEmpty) return;
    _unreadId = unread.first.id;
    _unreadCount = unread.length;
    if (_unreadLate) return;
    // Not drawn yet: it's first seen where it belongs.
    if (!_drawn) _listFade.value = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_revealUnread());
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
      photoUrl: p.photoUrl,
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

  /// Message info (my messages): a page with the message, who has read it
  /// and when it was sent.
  void _openInfo(ChatMessage m) {
    Navigator.of(context).push(
      messageInfoRoute(
        context,
        MessageInfoScreen(
          chatId: widget.chatId,
          messageId: m.id,
          bubble: (room, message, meId) => _bubbleFor(
            room,
            message,
            meId,
            first: true,
            last: true,
            live: false,
          ),
        ),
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

  // ------------------------------------------------------------ focus view

  /// The focus view is waiting for the keyboard to close.
  bool _opening = false;

  /// Lets go of the composer and waits until the keyboard is down (its
  /// inset is 0) and the list has laid out once more; at most ~300 ms.
  Future<void> _closeKeyboard() async {
    _focus.unfocus();
    bool down() => View.of(context).viewInsets.bottom == 0;
    if (down()) return;
    final clock = Stopwatch()..start();
    for (var i = 0; i < 30 && clock.elapsedMilliseconds < 300; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      if (down()) {
        await WidgetsBinding.instance.endOfFrame;
        return;
      }
    }
  }

  /// The row of [id] on screen, in global coordinates.
  Rect? _rowRect(String id) {
    final anchor = _anchors[id];
    final box = anchor != null && anchor.mounted
        ? anchor.findRenderObject()
        : null;
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// How wide the bubble in the row of [id] is.
  double _bubbleWidth(String id) {
    var width = 0.0;
    void find(Element e) {
      if (e.widget is TikumSwipeToReply) {
        width = e.size?.width ?? 0;
      } else {
        e.visitChildElements(find);
      }
    }

    _anchors[id]?.visitChildElements(find);
    return width;
  }

  /// Holds [id]'s row in the focus view ([showTikumMessageFocus]): the row
  /// is hidden while the view draws it again; the chosen row's action runs
  /// once the view has closed.
  Future<void> _openFocus({
    required String id,
    required bool isMe,
    double leadingInset = 0,
    required Widget Function(double lift) bubble,
    List<String> emojis = const [],
    String? selected,
    void Function(String emoji, Rect from)? onReact,
    required List<TikumFocusAction> actions,
    List<TikumFocusAction> destructive = const [],
  }) async {
    if (_focusedId != null || _opening) return;
    if (_focus.hasFocus) {
      // The keyboard closes first: the list moves as it goes, so the row
      // is measured once it has settled.
      _opening = true;
      try {
        await _closeKeyboard();
      } finally {
        _opening = false;
      }
      if (!mounted || _focusedId != null) return;
    }
    final rect = _rowRect(id);
    if (rect == null) return;
    final bubbleWidth = _bubbleWidth(id);
    setState(() => _focusedId = id);
    final chosen = await showTikumMessageFocus(
      context,
      rect: rect,
      isMe: isMe,
      leadingInset: leadingInset,
      bubbleWidth: bubbleWidth,
      bubble: bubble,
      emojis: emojis,
      selected: selected,
      onReact: onReact,
      actions: actions,
      destructive: destructive,
    );
    if (!mounted) return;
    setState(() => _focusedId = null);
    chosen?.onSelected();
  }

  /// Long press on a message: the reactions above it, then Reply, Copy
  /// text, Edit (mine, for 15 minutes), Forward (text), Pin or Unpin,
  /// Message info (mine) and, set apart, Unsend (mine), Delete for me and
  /// Report (others'). An unsent message offers only Delete for me.
  void _openMessageFocus(
    ChatRoom room,
    ChatMessage m,
    String meId, {
    required bool first,
    required bool last,
  }) {
    final unsent = m.isUnsent;
    final canWrite = !room.isReadOnly && m.canQuote;
    final canUnsend = m.isMine && !unsent && !room.isReadOnly;
    final offers = _offers(room, m);
    // The copy keeps the reactions it was held with while the view closes.
    final reactions = _reactionCounts(m, meId);
    // The view shows the message as it was held; an action runs on it as
    // it is now, and does nothing once it's gone (or unsent, or the room
    // can't be written to any more, for the actions that write).
    VoidCallback now(
      void Function(ChatMessage m) run, {
      bool unsentOk = false,
      bool write = false,
    }) => () {
      final current = _current(m.id, unsentOk: unsentOk, write: write);
      if (current != null) run(current);
    };
    _openFocus(
      id: m.id,
      isMe: m.isMine,
      leadingInset: _insetOf(room, m),
      bubble: (lift) => _bubbleFor(
        room,
        m,
        meId,
        first: first,
        last: last,
        live: false,
        lift: lift,
        reactions: reactions,
      ),
      emojis: canWrite ? reactionEmojis : const [],
      selected: _reactionOf(m, meId),
      onReact: (emoji, from) {
        final current = _current(m.id, write: true);
        if (current != null) _pickReaction(room, current, meId, emoji, from);
      },
      // An unsent message only offers Delete for me.
      actions: [
        if (canWrite)
          TikumFocusAction(
            icon: TikumIcons.reply,
            label: 'Reply',
            onSelected: now(_startReply, write: true),
          ),
        if (!unsent && m.hasText)
          TikumFocusAction(
            icon: TikumIcons.copy,
            label: 'Copy text',
            onSelected: now((current) => _copy(current.text)),
          ),
        if (offers.edit)
          TikumFocusAction(
            icon: TikumIcons.pencil,
            label: 'Edit',
            onSelected: now(_startEdit, write: true),
          ),
        if (offers.forward)
          TikumFocusAction(
            icon: TikumIcons.forward,
            label: 'Forward',
            onSelected: now(_forward),
          ),
        if (offers.pin)
          TikumFocusAction(
            icon: TikumIcons.pushpin,
            label: offers.pinned ? 'Unpin' : 'Pin',
            onSelected: offers.pinned
                ? now((_) => _unpin(), write: true)
                : now(_pin, write: true),
          ),
        if (m.isMine && !unsent)
          TikumFocusAction(
            icon: TikumIcons.info,
            label: 'Message info',
            onSelected: now(_openInfo),
          ),
      ],
      destructive: [
        if (canUnsend)
          TikumFocusAction(
            icon: TikumIcons.trash,
            label: 'Unsend for everyone',
            alert: true,
            onSelected: now(_unsend, write: true),
          ),
        TikumFocusAction(
          icon: TikumIcons.trash,
          label: 'Delete for me',
          alert: true,
          onSelected: now(_deleteForMe, unsentOk: true),
        ),
        if (!m.isMine && !unsent)
          TikumFocusAction(
            icon: TikumIcons.flag,
            label: 'Report message',
            alert: true,
            onSelected: now(
              (current) => showReportSheet(
                context,
                ref,
                target: ReportTarget.message(
                  messageId: current.id,
                  senderId: current.sender.id,
                  name: current.sender.firstName,
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Message [id] as the chat has it now; null once it's gone or folded
  /// away here, once it's unsent (unless [unsentOk]), or, for an action
  /// that [write]s, once the room is read-only.
  ChatMessage? _current(
    String id, {
    bool unsentOk = false,
    bool write = false,
  }) {
    if (_hidden.contains(id)) return null;
    final messages = ref.read(chatMessagesProvider(widget.chatId)).value;
    final m = messages?.where((x) => x.id == id).firstOrNull;
    if (m == null || (m.isUnsent && !unsentOk)) return null;
    final room = ref.read(chatProvider(widget.chatId)).value;
    if (write && (room == null || room.isReadOnly)) return null;
    return m;
  }

  /// Where others' bubbles start in their row: after the avatar column in
  /// group and session chats.
  static double _insetOf(ChatRoom room, ChatMessage m) =>
      !m.isMine && !room.isDirect ? TikumChatBubble.avatarIndent : 0;

  // ------------------------------------------------------------ edit, forward, pin

  /// I blocked the other member of this direct chat (chats.md § Blocks).
  bool _blockedIn(ChatRoom room) {
    final other = room.isDirect ? room.otherUser : null;
    if (other == null) return false;
    return ref
            .read(blockedUsersProvider)
            .value
            ?.any((b) => b.userId == other.id) ??
        false;
  }

  /// I may pin and unpin in [room]: it isn't archived, and in a session
  /// chat I host the session (ChatRoom `is_host`, chats.md § Pinned
  /// message).
  bool _mayPin(ChatRoom room) =>
      !room.isReadOnly && (!room.isSession || room.isHost);

  /// Which of Edit, Forward and Pin / Unpin [m] offers, in the focus view
  /// and as screen reader actions alike. Edit: my text message for 15
  /// minutes. Forward: text without attachments. Pin: a text message;
  /// [pinned] when it is the room's pinned message (then Unpin). Having
  /// blocked the other member stops a pin but not an unpin (chats.md §
  /// Pinned message).
  ({bool edit, bool forward, bool pin, bool pinned}) _offers(
    ChatRoom room,
    ChatMessage m,
  ) {
    final text = m.kind == 'text' && !m.isUnsent;
    final blocked = _blockedIn(room);
    final pinned = room.pinnedMessage?.id == m.id;
    return (
      edit:
          text &&
          !room.isReadOnly &&
          !blocked &&
          !_hidden.contains(m.id) &&
          m.canEditAt(tikumNow()),
      forward:
          text &&
          !m.hasMedia &&
          ((m.content?.trim().isNotEmpty ?? false) || m.location != null),
      pin: text && (pinned || !blocked) && _mayPin(room),
      pinned: pinned,
    );
  }

  /// "Forward": picks up to 5 chats ([ForwardScreen]), which get the text
  /// as a new message each. One chat opens; several are counted in a
  /// toast.
  Future<void> _forward(ChatMessage m) async {
    final sent = await Navigator.of(context)
        .push(forwardRoute(m.text, location: m.location));
    if (!mounted || sent == null || sent.isEmpty) return;
    if (sent.length == 1) {
      if (sent.single != widget.chatId) context.push('/chat/${sent.single}');
      return;
    }
    showTikumToast(context, 'Forwarded to ${sent.length} chats');
  }

  /// The toast for a refused pin or unpin.
  String _pinError(TikumApiException e) => e.code == 'NOT_HOST'
      ? 'Only the host can pin messages in a session chat'
      : e.message;

  /// "Pin": asks first when another message is pinned, since a room has
  /// one (chats.md § Pinned message).
  Future<void> _pin(ChatMessage m) async {
    final pinned = ref.read(chatProvider(widget.chatId)).value?.pinnedMessage;
    if (pinned != null && pinned.id != m.id) {
      final replace = await showTikumDialog<bool>(
        context,
        builder: (dialogContext) => TikumDialog(
          title: 'Replace the pinned message?',
          body: 'You can pin one message at a time',
          confirmLabel: 'Replace',
          confirmVariant: TikumButtonVariant.primary,
          onConfirm: () => Navigator.of(dialogContext).pop(true),
        ),
      );
      if (replace != true || !mounted) return;
    }
    try {
      await _actions.pin(widget.chatId, m.id);
    } on TikumApiException catch (e) {
      if (mounted && !_offerUnblock(e.code)) {
        showTikumToast(context, _pinError(e));
      }
      return;
    }
    if (mounted) showTikumToast(context, 'Message pinned');
  }

  /// "Unpin", in the focus view or on the pinned bar.
  Future<void> _unpin() async {
    try {
      await _actions.unpin(widget.chatId);
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, _pinError(e));
      return;
    }
    if (mounted) showTikumToast(context, 'Message unpinned');
  }

  /// The pinned message under the header, growing open and fading in
  /// (closing and fading out when it's unpinned). A tap shows the message;
  /// members who may unpin get an Unpin button.
  Widget _pinnedBar(ChatRoom? room) {
    final pin = room?.pinnedMessage;
    return TikumAnimatedSize(
      duration: TikumMotion.of(context, TikumMotion.medium),
      curve: TikumMotion.standard,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: TikumMotion.fadeOf(context, TikumMotion.short),
        reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
        switchInCurve: TikumMotion.fade,
        switchOutCurve: TikumMotion.fadeAway,
        child: room == null || pin == null
            ? const SizedBox(key: ValueKey('no-pin'), width: double.infinity)
            : TikumPinnedMessage(
                key: ValueKey('pin-${pin.id}'),
                name: pin.sender.firstName,
                text: pin.text,
                onTap: () => _jumpTo(pin.id),
                onUnpin: _mayPin(room) ? _unpin : null,
              ),
      ),
    );
  }

  /// An emoji picked in the focus view. My current one removes it;
  /// another sets it at once and flies from its button to the chip's spot
  /// on the bubble, where the chip pops in (it fades in under reduced
  /// motion).
  void _pickReaction(
    ChatRoom room,
    ChatMessage m,
    String meId,
    String emoji,
    Rect from,
  ) {
    if (emoji == _reactionOf(m, meId)) {
      _react(m, null);
      return;
    }
    _react(m, emoji);
    if (TikumMotion.reduced(context)) {
      _popChip(m.id);
      return;
    }
    setState(() => _flying.add(m.id));
    final inset = _insetOf(room, m);
    flyTikumReaction(
      context,
      emoji: emoji,
      from: from.center,
      to: () => _chipSpot(m.id, mine: m.isMine, inset: inset),
      onLanded: () {
        if (!mounted) return;
        setState(() => _flying.remove(m.id));
        _popChip(m.id);
      },
    );
  }

  /// Pops [id]'s reaction chip in, with a tick.
  void _popChip(String id) {
    TikumHaptics.tick();
    setState(() => _popping.add(id));
    // Only the change pops it; later builds leave it be.
    WidgetsBinding.instance.addPostFrameCallback((_) => _popping.remove(id));
  }

  /// The middle of the first emoji of [id]'s reaction chip, in global
  /// coordinates: 8 px (plus the chip's padding) in from the bubble's
  /// sender side, 5 px under the bubble.
  Offset? _chipSpot(String id, {required bool mine, required double inset}) {
    final r = _rowRect(id);
    if (r == null) return null;
    final y = r.bottom - TikumChatBubble.reactionOverhang + 5;
    return Offset(mine ? r.right - 8 - 16 : r.left + inset + 8 + 16, y);
  }

  /// A message of this device's outbox in the focus view: Copy text, plus
  /// Send again and Delete message once it wasn't sent. No reactions.
  void _openOutgoingFocus(
    OutgoingMessage o,
    String meId, {
    required bool first,
    required bool last,
  }) {
    final outbox = ref.read(chatOutboxProvider(widget.chatId).notifier);
    _openFocus(
      id: o.id,
      isMe: true,
      bubble: (lift) => _outgoingBubble(
        o,
        meId,
        first: first,
        last: last,
        live: false,
        lift: lift,
      ),
      actions: [
        if (o.isFailed)
          TikumFocusAction(
            icon: TikumIcons.send,
            label: 'Send again',
            onSelected: () => outbox.retry(o.id),
          ),
        if (o.text.isNotEmpty)
          TikumFocusAction(
            icon: TikumIcons.copy,
            label: 'Copy text',
            onSelected: () => _copy(o.text),
          ),
      ],
      destructive: [
        if (o.isFailed)
          TikumFocusAction(
            icon: TikumIcons.trash,
            label: 'Delete message',
            alert: true,
            onSelected: () => outbox.remove(o.id),
          ),
      ],
    );
  }

  // ------------------------------------------------------------ options sheet

  /// What Mute or Unmute was set to here, until the room has loaded again.
  bool? _muted;

  bool _isMuted(ChatRoom room) => _muted ?? room.isMuted;

  /// Says so at once; a refusal takes it back and says why.
  Future<void> _toggleMute(ChatRoom room) async {
    final mute = !_isMuted(room);
    setState(() => _muted = mute);
    showTikumToast(context, mute ? 'Chat muted' : 'Chat unmuted');
    try {
      await ref.read(chatActionsProvider).mute(room.id, mute);
      if (!mounted) return;
      await ref
          .read(chatProvider(room.id).future)
          .then((_) {}, onError: (Object _) {});
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    }
    if (mounted && _muted == mute) setState(() => _muted = null);
  }

  void _confirmBlock(ChatRoom room, String userId, String name) {
    showTikumDialog<void>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: 'Block $name?',
        body: blockDialogMessage,
        confirmLabel: 'Block',
        onConfirm: () async {
          Navigator.of(dialogContext).pop();
          // Read before the await: the screen may be gone after it.
          final chats = ref.read(chatActionsProvider);
          try {
            await ref.read(socialActionsProvider).block(userId);
          } on TikumApiException catch (e) {
            if (mounted) showTikumToast(context, e.message);
            return;
          }
          // Their pending request goes with the block.
          if (room.isRequest) {
            try {
              await chats.respondToRequest(room.id, false);
            } on TikumApiException catch (_) {
              // Already answered.
            }
          }
          if (mounted) showTikumToast(context, '$name blocked');
        },
      ),
    );
  }

  /// "Unblock Bima?", or with [toSend] "Unblock Bima to send a message?"
  /// after the API refused a send or a reaction. Unblocking brings the
  /// composer back (blockedUsersProvider reloads); a message that wasn't
  /// sent stays, ready for Send again.
  Future<void> _confirmUnblock(ProfileSummary other, {bool toSend = false}) {
    final name = other.firstName;
    return showTikumDialog<void>(
      context,
      builder: (dialogContext) => TikumDialog(
        title: toSend ? 'Unblock $name to send a message?' : 'Unblock $name?',
        confirmLabel: 'Unblock',
        confirmVariant: TikumButtonVariant.primary,
        onConfirm: () async {
          Navigator.of(dialogContext).pop();
          try {
            await ref.read(socialActionsProvider).unblock(other.id);
          } on TikumApiException catch (e) {
            if (mounted) showTikumToast(context, e.message);
            return;
          }
          if (mounted) showTikumToast(context, '$name unblocked');
        },
      ),
    );
  }

  /// A direct chat answered `403 MESSAGE_NOT_ALLOWED`: I blocked the other
  /// person, maybe on another device (chats.md § Blocks). Offers Unblock
  /// in place of the error and reloads my blocks, so the blocked bar
  /// replaces the composer. False for any other error and in group and
  /// session chats, which show the error as before.
  bool _offerUnblock(String? code) {
    if (code != 'MESSAGE_NOT_ALLOWED') return false;
    final room = ref.read(chatProvider(widget.chatId)).value;
    final other = room != null && room.isDirect ? room.otherUser : null;
    if (other == null) return false;
    // One prompt, however many queued messages were refused.
    if (_unblockOffered) return true;
    ref.invalidate(blockedUsersProvider);
    // A queued send can fail after the user has left this conversation.
    if (ModalRoute.isCurrentOf(context) == false) return true;
    _unblockOffered = true;
    _confirmUnblock(
      other,
      toSend: true,
    ).whenComplete(() => _unblockOffered = false);
    return true;
  }

  /// Search in the chat; a picked result scrolls here and pulses.
  Future<void> _openSearch() async {
    final id = await context.push<String>('/chat/${widget.chatId}/search');
    if (id != null && mounted) await _jumpTo(id);
  }

  /// The rows of the header's ⋯ menu.
  List<TikumMenuAction> _options(ChatRoom room, String meId) {
    final other = room.isDirect ? room.otherUser : null;
    final name = other?.firstName ?? room.title;
    final sessionId = room.sessionId;
    return [
      TikumMenuItem(
        icon: TikumIcons.search,
        label: 'Search',
        value: () => unawaited(_openSearch()),
      ),
      TikumMenuItem(
        icon: TikumIcons.image,
        label: 'Media',
        value: () => context.push('/chat/${room.id}/media'),
      ),
      if (room.isSession && sessionId != null)
        TikumMenuItem(
          icon: TikumIcons.ticket,
          label: 'View session',
          value: () => context.push('/session/$sessionId'),
        ),
      if (!room.isDirect)
        TikumMenuItem(
          icon: TikumIcons.users,
          label: 'View members',
          value: () => _openMembers(room, meId),
        ),
      // chats.md: members of a group can add their friends.
      if (room.isGroup && !room.isReadOnly)
        TikumMenuItem(
          icon: TikumIcons.userPlus,
          label: 'Add members',
          value: () => context.push('/chat/${room.id}/members/add'),
        ),
      if (other != null)
        TikumMenuItem(
          icon: TikumIcons.user,
          label: 'View profile',
          value: () => _openOther(other),
        ),
      TikumMenuItem(
        icon: _isMuted(room) ? TikumIcons.bell : TikumIcons.bellOff,
        label: _isMuted(room) ? 'Unmute chat' : 'Mute chat',
        value: () => _toggleMute(room),
      ),
      if (other != null) ...[
        TikumMenuItem(
          icon: TikumIcons.flag,
          label: 'Report $name',
          alert: true,
          value: () => showReportSheet(
            context,
            ref,
            target: ReportTarget.user(userId: other.id, name: name),
          ),
        ),
        TikumMenuItem(
          icon: TikumIcons.ban,
          label: 'Block $name',
          alert: true,
          value: () => _confirmBlock(room, other.id, name),
        ),
      ],
    ];
  }

  /// The other person's profile; the header's avatar grows into it.
  void _openOther(ProfileSummary other) => openUserProfile(
    context,
    other.id,
    user: other,
    heroTag: avatarHeroTag('chat', other.id),
  );

  /// The header's avatar and title: the other person's profile in a
  /// direct chat, the session's page in a session chat, the members in a
  /// group (also under ⋯ → View members).
  void _openTitle(ChatRoom room, String meId) {
    final other = room.otherUser;
    final sessionId = room.sessionId;
    if (room.isDirect) {
      if (other != null) _openOther(other);
    } else if (room.isSession && sessionId != null) {
      context.push('/session/$sessionId');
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
        ringColor: context.colors.surface,
        colors: (
          others.isEmpty ? TikumColors.violet : avatarColorFor(others[0].id),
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
      photoUrl: other?.photoUrl,
      heroTag: other == null ? null : avatarHeroTag('chat', other.id),
    );
  }

  /// The room embeds a SessionSummary; the archived notice needs the full
  /// Session. Only an archived chat asks for it, so an active session chat
  /// opens without GET /sessions/{id}.
  Session? _fullSession(ChatRoom room) {
    final id = room.sessionId;
    if (id == null || !room.isArchived) return null;
    return ref.watch(sessionProvider(id)).value;
  }

  Widget? _archivedNotice(ChatRoom room) {
    if (!room.isArchived) return null;
    final s = _fullSession(room);
    final to = s?.rescheduledTo;
    String? body;
    if (s != null) {
      if (s.isReplaced) {
        body = '${s.name} was replaced by a new session';
      } else if (to != null) {
        body = '${s.name} was rescheduled to ${dayLabel(to.startTime)}';
      } else if (s.isCancelled) {
        body = '${s.name} was cancelled';
      }
    }
    return Padding(
      padding: TikumInsets.horizontal.copyWith(top: TikumSpace.sm),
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

  /// Came in while the chat was open: sent here or just arrived.
  bool _isNew(String id) => _arriving.contains(id);

  /// Notes the rows about to be drawn, and which of them come in: what is
  /// sent here, and what arrives while the newest message is in view. Not
  /// what the answer adds to the device copy or to an earlier visit's
  /// messages, nor older pages, nor a catch-up of several at once.
  void _noteRows(List<ChatMessage> messages, List<OutgoingMessage> outgoing) {
    final fresh = messages.reversed
        .takeWhile((m) => !_listed.contains(m.id))
        .map((m) => m.id)
        .toList();
    final atBottom = !_scroll.hasClients || _scroll.offset <= _nearBottom;
    if (_upToDate && atBottom && fresh.length <= 3) _arriving.addAll(fresh);
    for (final o in outgoing) {
      if (_drawn && !o.restored && !_listed.contains(o.id)) {
        _arriving.add(o.id);
      }
    }
    _listed
      ..addAll([for (final m in messages) m.id])
      ..addAll([for (final o in outgoing) o.id]);
    _drawn = true;
    _upToDate = _opened;
  }

  /// An invite or profile link opens the session or profile here; any other
  /// address opens in the browser (or the app Android picks for it).
  void _openLink(Uri uri) {
    if (inviteLinkSessionId(uri) case final id?) {
      context.push('/session/$id');
    } else if (profileLinkUserId(uri) case final id?) {
      context.push('/user/$id');
    } else {
      unawaited(_launch(uri));
    }
  }

  Future<void> _launch(Uri uri) async {
    final opened = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    ).catchError((Object _) => false);
    if (!opened && mounted) showTikumToast(context, "Couldn't open the link");
  }

  /// The ticket stub in a message with an invite link (the first one in
  /// [text]); [mine] in my bubble.
  Widget? _linkPreview(String text, {required bool mine}) {
    for (final link in findLinks(text)) {
      final id = inviteLinkSessionId(link.uri);
      if (id != null) return SessionLinkPreview(id, mine: mine);
    }
    return null;
  }

  /// Read once every other member has read it, else sent.
  static TikumMessageStatus _statusOf(ChatMessage m) =>
      m.isRead ? TikumMessageStatus.read : TikumMessageStatus.sent;

  static const _replyAction = CustomSemanticsAction(label: 'Reply');
  static const _reactAction = CustomSemanticsAction(label: 'React');
  static const _infoAction = CustomSemanticsAction(label: 'Message info');
  static const _deleteAction = CustomSemanticsAction(label: 'Delete for me');
  static const _editAction = CustomSemanticsAction(label: 'Edit');
  static const _forwardAction = CustomSemanticsAction(label: 'Forward');
  static const _pinAction = CustomSemanticsAction(label: 'Pin');
  static const _unpinAction = CustomSemanticsAction(label: 'Unpin');
  static const _retryAction = CustomSemanticsAction(label: 'Send again');
  static const _discardAction = CustomSemanticsAction(label: 'Delete message');

  /// What a screen reader says for a message: "Tika, 19:02, Forwarded,
  /// Coming to the run?, edited, Reactions 👍 1, Read".
  static String _messageLabel({
    required String sender,
    required String time,
    required String body,
    bool forwarded = false,
    bool edited = false,
    List<TikumReactionCount> reactions = const [],
    String? status,
  }) => [
    sender,
    time,
    if (forwarded) 'Forwarded',
    if (body.isNotEmpty) body,
    if (edited) 'edited',
    if (reactions.isNotEmpty)
      'Reactions ${[for (final r in reactions) '${r.emoji} ${r.count}'].join(', ')}',
    ?status,
  ].join(', ');

  /// "Photo, caption", "Location, GOR Bintaro, caption", "Hi", or the
  /// unsent line.
  static String _bodyOf(
    List<String> mediaTypes,
    String text, {
    bool unsent = false,
    ChatLocation? location,
  }) {
    if (unsent) return 'This message was unsent';
    return [
      mediaSummary(mediaTypes),
      if (location != null) ...['Location', ?location.name, ?location.address],
      text.trim(),
    ].where((s) => s.isNotEmpty).join(', ');
  }

  Widget _message(ChatRoom room, ChatMessage m, String meId, _Placed p) {
    if (m.isSystem) {
      return _row(
        m.id,
        TikumSystemMessage(m.text, key: _isNew(m.id) ? null : ValueKey(m.id)),
        TikumEntrance.other,
      );
    }
    return _row(
      m.id,
      _bubbleFor(room, m, meId, first: p.first, last: p.last),
      m.isMine ? TikumEntrance.mine : TikumEntrance.theirs,
    );
  }

  /// [m]'s bubble. [live] in the list: it opens the focus view, replies,
  /// reacts and is one node for screen readers. Otherwise it is a
  /// read-only copy (the focus view, Message info) with [lift] and the
  /// [reactions] it was held with.
  TikumChatBubble _bubbleFor(
    ChatRoom room,
    ChatMessage m,
    String meId, {
    required bool first,
    required bool last,
    bool live = true,
    double lift = 0,
    List<TikumReactionCount>? reactions,
  }) {
    final media = [for (final a in m.attachments) _attachmentItem(a)];
    final quote = m.replyTo;
    final counts = reactions ?? _reactionCounts(m, meId);
    final group = !room.isDirect;
    final canWrite = !room.isReadOnly && m.canQuote;
    final status = m.isMine && !m.isUnsent ? _statusOf(m) : null;
    final offers = live ? _offers(room, m) : null;
    void open() => _openMessageFocus(room, m, meId, first: first, last: last);
    return TikumChatBubble(
      key: live && !_isNew(m.id) ? ValueKey(m.id) : null,
      isMe: m.isMine,
      senderName: m.isMine || !group || !first ? null : m.sender.firstName,
      senderColor: avatarColorFor(m.sender.id),
      text: m.hasText ? m.text : null,
      unsent: m.isUnsent,
      edited: m.isEdited && !m.isUnsent,
      forwarded: m.isForwarded && !m.isUnsent,
      mentions: [
        if (!m.isUnsent)
          for (final p in m.mentions)
            TikumMention(
              names: [p.firstName, p.name],
              onTap: live ? () => context.push('/user/${p.id}') : null,
            ),
      ],
      time: timeLabel(m.sentAt),
      status: status,
      statusLabel: m.isMine ? m.statusLabel : null,
      first: first,
      last: last,
      showAvatar: group,
      initials: m.sender.initials,
      avatarColor: avatarColorFor(m.sender.id),
      photoUrl: m.sender.photoUrl,
      media: media,
      mediaHeroId: live ? m.id : null,
      onMediaTap: !live || media.isEmpty
          ? null
          : (i) => context.push('/chat/${widget.chatId}/media/${m.id}/$i'),
      onLongPress: live ? open : null,
      onReply: live && canWrite ? () => _startReply(m) : null,
      onLinkTap: _openLink,
      linkPreview: switch (m.location) {
        final l? when !m.isUnsent => _locationCard(
          l,
          mine: m.isMine,
          live: live,
        ),
        _ => m.hasText ? _linkPreview(m.text, mine: m.isMine) : null,
      },
      quote: quote == null || m.isUnsent
          ? null
          : _quote(quote, meId, jump: live),
      reactions: counts,
      onReactionsTap: !live || counts.isEmpty
          ? null
          : () => _openReactions(room, m, meId),
      onAvatarTap: !live || m.isMine ? null : () => _openPerson(room, m.sender),
      avatarLabel: "${m.sender.firstName}'s profile",
      highlighted: live && m.id == _highlighted,
      lift: lift,
      reactionHidden: live && _flying.contains(m.id),
      reactionPop: live && _popping.contains(m.id),
      semanticsLabel: !live
          ? null
          : _messageLabel(
              sender: m.isMine ? 'You' : m.sender.firstName,
              time: timeLabel(m.sentAt),
              body: _bodyOf(
                [for (final a in m.attachments) a.mediaType],
                m.text,
                unsent: m.isUnsent,
                location: m.location,
              ),
              forwarded: m.isForwarded && !m.isUnsent,
              edited: m.isEdited && !m.isUnsent,
              reactions: counts,
              status: status == null ? null : m.statusLabel ?? status.label,
            ),
      semanticsActions: !live
          ? null
          : {
              if (canWrite) _replyAction: () => _startReply(m),
              if (canWrite) _reactAction: open,
              if (offers?.edit ?? false) _editAction: () => _startEdit(m),
              if (offers?.forward ?? false) _forwardAction: () => _forward(m),
              if (offers?.pin ?? false)
                if (offers?.pinned ?? false)
                  _unpinAction: _unpin
                else
                  _pinAction: () => _pin(m),
              if (m.isMine && !m.isUnsent) _infoAction: () => _openInfo(m),
              _deleteAction: () => _deleteForMe(m),
            },
    );
  }

  /// At 60% with a clock (motion #13) until it's stored. One that wasn't
  /// sent has an alert beside it that sends it again; tapping it opens the
  /// focus view with Send again and Delete message.
  Widget _outgoingMessage(OutgoingMessage o, String meId, _Placed p) {
    return _row(
      o.id,
      _outgoingBubble(o, meId, first: p.first, last: p.last),
      TikumEntrance.mine,
    );
  }

  /// [o]'s bubble; [live] and [lift] as in [_bubbleFor].
  TikumChatBubble _outgoingBubble(
    OutgoingMessage o,
    String meId, {
    required bool first,
    required bool last,
    bool live = true,
    double lift = 0,
  }) {
    final canOpen = live && (o.isFailed || o.text.isNotEmpty);
    void open() => _openOutgoingFocus(o, meId, first: first, last: last);
    void retry() =>
        ref.read(chatOutboxProvider(widget.chatId).notifier).retry(o.id);
    void discard() =>
        ref.read(chatOutboxProvider(widget.chatId).notifier).remove(o.id);
    final quote = o.replyTo;
    // Not stored yet: no replies. The stored copy takes over this tree.
    return TikumChatBubble(
      key: live && !_isNew(o.id) ? ValueKey(o.id) : null,
      isMe: true,
      text: o.text.isEmpty ? null : o.text,
      forwarded: o.isForwarded,
      time: timeLabel(o.writtenAt),
      status: switch (o.status) {
        OutgoingStatus.sending => TikumMessageStatus.pending,
        OutgoingStatus.sent => TikumMessageStatus.sent,
        OutgoingStatus.failed => TikumMessageStatus.failed,
      },
      statusLabel: o.statusLabel,
      pending: o.status == OutgoingStatus.sending,
      first: first,
      last: last,
      media: [
        for (final a in o.attachments) _pickedItem(a),
        for (final d in o.device) _deviceItem(d),
      ],
      onMediaTap: live && o.isFailed ? (_) => open() : null,
      onTap: canOpen && o.isFailed ? open : null,
      onLongPress: canOpen ? open : null,
      onRetry: o.isFailed ? retry : null,
      onLinkTap: _openLink,
      linkPreview: switch (o.location) {
        final l? => _locationCard(l, mine: true, live: false),
        _ => _linkPreview(o.text, mine: true),
      },
      quote: quote == null ? null : _quote(quote, meId, jump: live),
      lift: lift,
      semanticsLabel: !live
          ? null
          : _messageLabel(
              sender: 'You',
              time: timeLabel(o.writtenAt),
              body: _bodyOf(
                [
                  for (final a in o.attachments) a.isVideo ? 'video' : 'photo',
                  for (final d in o.device)
                    d is PickedVideo ? 'video' : 'photo',
                ],
                o.text,
                location: o.location,
              ),
              status: o.statusLabel,
            ),
      semanticsActions: !live || !o.isFailed
          ? null
          : {_retryAction: retry, _discardAction: discard},
    );
  }

  /// [row] in its fold. A new one comes in ([from]); its wrapper is keyed
  /// by the message id, so the outbox's bubble keeps its row when the
  /// stored copy takes over and doesn't come in again. While the focus view
  /// holds it, it is hidden (the view draws it again).
  Widget _row(String id, Widget row, TikumEntrance from) {
    row = _ChatAnchor(
      id: id,
      anchors: _anchors,
      child: Opacity(opacity: id == _focusedId ? 0 : 1, child: row),
    );
    if (!_isNew(id)) return _fold(id, ValueKey('fold-$id'), row);
    return _fold(
      id,
      ValueKey(id),
      _ArrivingRow(id: id, entered: _entered, from: from, child: row),
    );
  }

  /// [child] in a fold that closes while it is unsent ([_hidden]). A
  /// finished fold keeps only an empty box, so the bubble leaves the tree.
  Widget _fold(String id, Key key, Widget child) {
    final hidden = _hidden.contains(id);
    return TikumCollapsible(
      key: key,
      collapsed: hidden,
      onEnd: hidden ? () => _markFolded(id) : null,
      overhang: TikumBubbleShape.tailWidth,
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

  /// Who wrote [item], for runs; null for a system message.
  static String? _authorOf(Object item) => switch (item) {
    final ChatMessage m when m.isSystem => null,
    final ChatMessage m when m.isMine => _me,
    final ChatMessage m => m.sender.id,
    OutgoingMessage() => _me,
    _ => null,
  };

  static const _me = '\u0000me';

  static String? _idOf(Object item) => switch (item) {
    final ChatMessage m => m.id,
    final OutgoingMessage o => o.id,
    _ => null,
  };

  /// [b] follows [a] in one run: the same sender, the same day, under 3
  /// minutes later, and no unread divider between them.
  bool _joins((DateTime, Object) a, (DateTime, Object) b) {
    final author = _authorOf(a.$2);
    if (author == null || author != _authorOf(b.$2)) return false;
    if (_unreadId != null && _idOf(b.$2) == _unreadId) return false;
    if (!isSameJakartaDay(a.$1, b.$1)) return false;
    return b.$1.difference(a.$1).inSeconds.abs() < 180;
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
        child: TikumEmptyState(
          icon: TikumIcons.chat,
          title: 'No messages yet',
          body: 'Say hi to start the chat',
        ),
      );
    }
    // Newest first, each day's label after its first message: the list is
    // reversed, so the newest message sits above the composer, new messages
    // stay in view and the labels land above their day. Rows are built only
    // as they scroll in. The outbox's messages come after the stored ones.
    final newest = messages.lastOrNull?.sentAt;
    final items = <(DateTime, Object)>[
      for (final m in messages) (m.sentAt, m),
      // One that wasn't sent earlier stays under the day it's shown in.
      for (final o in outgoing)
        (
          newest != null && newest.isAfter(o.writtenAt) ? newest : o.writtenAt,
          o,
        ),
    ];
    final rows = <Object>[];
    // Each row's key, so a row keeps its state (entrance, link preview,
    // swipe, thumbnails) when a new message comes in at index 0.
    final keys = <String>[];
    for (var i = items.length - 1; i >= 0; i--) {
      final (at, item) = items[i];
      final id = _idOf(item)!;
      final newDay = i == 0 || !isSameJakartaDay(items[i - 1].$1, at);
      final unread = id == _unreadId;
      final day = chatDayLabel(at);
      _dayOf[id] = day;
      rows.add(
        _Placed(
          item,
          first: i == 0 || !_joins(items[i - 1], items[i]),
          last: i == items.length - 1 || !_joins(items[i], items[i + 1]),
          gap: newDay || unread
              ? 0
              : _joins(items[i - 1], items[i])
              ? 2
              : 10,
        ),
      );
      keys.add(id);
      if (unread) {
        rows.add(_Unread(_unreadCount));
        keys.add(_unreadAnchor);
      }
      if (newDay) {
        rows.add(day);
        // The day's first message names it: two days can share a label
        // ("Mon 3 Nov" a year apart).
        keys.add('day-$id');
      }
    }
    if (_history.hasOlder) {
      rows.add(const _Older());
      keys.add('older');
    }
    final indexOf = {for (var i = 0; i < keys.length; i++) keys[i]: i};
    _places = indexOf;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: ListView.builder(
        key: _listKey,
        controller: _scroll,
        reverse: true,
        // Keep the unread divider full width. Only messages have side margins.
        padding: TikumInsets.pageAboveBar.copyWith(
          left: 0,
          right: 0,
          bottom: _short ? TikumSpace.xs : null,
        ),
        itemCount: rows.length,
        findChildIndexCallback: (key) =>
            key is ValueKey<String> ? indexOf[key.value] : null,
        itemBuilder: (context, index) => KeyedSubtree(
          key: ValueKey(keys[index]),
          child: switch (rows[index]) {
            final _Placed p => Padding(
              padding: TikumInsets.horizontal.copyWith(top: p.gap),
              child: switch (p.item) {
                final ChatMessage m => _message(room, m, meId, p),
                final OutgoingMessage o => _outgoingMessage(o, meId, p),
                _ => const SizedBox.shrink(),
              },
            ),
            final _Unread u => _ChatAnchor(
              id: _unreadAnchor,
              anchors: _anchors,
              child: TikumUnreadDivider(u.count),
            ),
            final String day => TikumChatDay(day),
            _Older() => _olderRow(),
            _ => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }

  /// The top of the list while the chat has older messages: it loads them
  /// as it comes near the screen, or offers it again after a failure.
  Widget _olderRow() {
    if (_olderFailed) {
      final ink = context.colors.ink;
      return Semantics(
        button: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => unawaited(_loadOlder()),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: TikumSpace.page),
              alignment: Alignment.center,
              child: Text.rich(
                TextSpan(
                  text: "Couldn't load older messages. ",
                  children: [
                    TextSpan(
                      text: 'Try again',
                      style: TextStyle(
                        color: ink,
                        decoration: TextDecoration.underline,
                        decorationColor: ink,
                      ),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
                style: TikumText.body14Medium.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
            ),
          ),
        ),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadOlder());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: TikumSpace.lg),
      child: Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: context.colors.accent,
          ),
        ),
      ),
    );
  }

  /// The day of the topmost message, floating over the list while it is
  /// dragged; it fades out (short) 1.2 s after the scrolling stops.
  Widget _floatingDayChip() {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ListenableBuilder(
          listenable: Listenable.merge([_scrolling, _floatingDay]),
          builder: (context, _) {
            final day = _floatingDay.value;
            final shown = _scrolling.value && day != null;
            return AnimatedOpacity(
              opacity: shown ? 1 : 0,
              duration: TikumMotion.fadeOf(context, TikumMotion.short),
              curve: shown ? TikumMotion.fade : TikumMotion.exit,
              child: day == null
                  ? const SizedBox.shrink()
                  : TikumChatDay(day, floating: true),
            );
          },
        ),
      ),
    );
  }

  /// The round jump-to-latest button: half a screen up, or once someone
  /// wrote while the list was scrolled up (motion #24). Hidden while the
  /// list is too short to hold it and its count ([fits]).
  Widget _jumpButton({required bool fits}) {
    return ListenableBuilder(
      listenable: Listenable.merge([_scrolledUp, _arrivals]),
      builder: (context, _) => TikumJumpToLatest(
        visible: fits && (_scrolledUp.value || _arrivals.value > 0),
        count: _arrivals.value,
        onTap: _toLatest,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final roomAsync = ref.watch(chatProvider(widget.chatId));
    final messagesAsync = ref.watch(chatMessagesProvider(widget.chatId));
    final meId = ref.watch(meProvider).value?.id ?? '';
    final room = roomAsync.value;
    final messages = messagesAsync.value;
    // Once the DELETE is through, the reloaded message is unsent: its fold
    // opens again on the "This message was unsent" line, as on WhatsApp.
    if (messages != null) {
      for (final m in messages) {
        if (m.isUnsent &&
            !_unsending.contains(m.id) &&
            !_deleting.contains(m.id)) {
          _reveal(m.id);
        }
      }
    }
    // A message is the outbox's to show until the stored ones have it.
    final stored = {...?messages?.map((m) => m.id)};
    final outgoing = [
      for (final o in ref.watch(chatOutboxProvider(widget.chatId)))
        if (!stored.contains(o.id)) o,
    ];
    ref.listen(chatMessagesProvider(widget.chatId), _onMessages);
    ref.listen(chatMessagesProvider(widget.chatId), (_, next) {
      if (next case AsyncData(:final value, isLoading: false)) {
        ref.read(chatOutboxProvider(widget.chatId).notifier).forget(value);
        if (_openAgain) {
          _openAgain = false;
          unawaited(_open());
        } else if (_unreadAgain) {
          _unreadAgain = false;
          unawaited(_loadUnread());
        }
      }
    });
    ref.listen(chatOutboxProvider(widget.chatId), (before, after) {
      for (final o in after) {
        final error = o.error;
        if (error != null &&
            !(before?.contains(o) ?? false) &&
            !_offerUnblock(o.errorCode)) {
          showTikumToast(context, error);
        }
      }
    });
    // Each load of the room brings a fresh other_last_seen_at: the header
    // reads it again, and the refresh waits for another quiet minute. The
    // build that follows shows it.
    ref.listen(chatProvider(widget.chatId), (_, next) {
      if (next case AsyncData(isLoading: false)) {
        _lastSeenPolled = false;
        _restartLastSeen();
      }
    });

    // Not while it tries again by itself (tikumRetry). Once it has failed,
    // Try again stays until the chat is there.
    bool gaveUp(AsyncValue<Object?> v) => v.hasError && !v.retrying;
    _failed =
        (room == null || messages == null) &&
        (_failed || gaveUp(roomAsync) || gaveUp(messagesAsync));
    final Widget body;
    if (room != null && messages != null) {
      // Not on the device copy: it lacks what came since.
      if (!_history.showsCopy) _placeUnread(messages);
      _noteRows(messages, outgoing);
      body = FadeTransition(
        opacity: _listFade,
        child: _messages(room, messages, outgoing, meId),
      );
    } else if (_failed) {
      body = TikumLoadError(
        title: "Couldn't load this chat",
        onRetry: _retryLoad,
        retrying: roomAsync.isLoading || messagesAsync.isLoading,
      );
    } else {
      body = Center(
        child: CircularProgressIndicator(color: context.colors.accent),
      );
    }

    final notice = room == null ? null : _archivedNotice(room);
    final other = room != null && room.isDirect ? room.otherUser : null;
    // The other person of a direct chat, when I blocked them: the composer
    // gives way to the Unblock bar (chats.md § Blocks).
    final blocked =
        other != null &&
        (ref
                .watch(blockedUsersProvider)
                .value
                ?.any((b) => b.userId == other.id) ??
            false);
    // Typing replaces the status only, leaving session time visible.
    // Header: typing wins; a direct chat then shows online / last seen
    // when the other person shares it, else the room's own subtitle.
    String? lastSeen;
    if (room != null && room.isDirect) {
      final fetched = _lastSeenPolled
          ? ref.watch(chatLastSeenProvider(widget.chatId))
          : null;
      lastSeen = lastSeenLabel(
        fetched != null && fetched.hasValue
            ? fetched.value
            : room.otherLastSeenAt,
      );
    }
    final session = room?.session;
    final editing = _editing;

    // Someone typing rebuilds the header only.
    final header = ValueListenableBuilder<Set<String>>(
      valueListenable: _typingIds,
      builder: (context, _, _) {
        final typing = room == null ? null : _typingLabel(room);
        final subtitle = typing ?? lastSeen ?? room?.subtitle ?? '';
        return TikumChatHeader(
          title: room?.title ?? '',
          sessionWhen: session == null ? null : dayTimeLabel(session.startTime),
          subtitle: subtitle.isEmpty ? null : subtitle,
          subtitleActive: typing != null || lastSeen == 'online',
          avatar: room == null ? null : _avatar(room, meId),
          onMore: room == null ? null : () => _options(room, meId),
          onTitleTap: room == null ? null : () => _openTitle(room, meId),
          titleTapLabel: room == null || room.isDirect
              ? 'View profile'
              : room.isSession
              ? 'View session'
              : 'View members',
        );
      },
    );

    final top = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_pinnedBar(_short ? null : room), ?notice],
    );
    final list = TikumChatWallpaper(
      child: LayoutBuilder(
        builder: (context, space) => Stack(
          children: [
            Positioned.fill(child: body),
            if (_finding)
              Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: CircularProgressIndicator(
                      color: context.colors.accent,
                    ),
                  ),
                ),
              ),
            Positioned(top: 8, left: 0, right: 0, child: _floatingDayChip()),
            Positioned(
              right: 10,
              bottom: 10,
              child: _jumpButton(fits: space.maxHeight >= 62),
            ),
          ],
        ),
      ),
    );
    // An upload's progress rebuilds the composer only.
    final composer = other != null && blocked
        ? (bool _) => TikumComposer(
            readOnly: true,
            readOnlyLabel: 'You blocked ${other.firstName}. Tap to unblock.',
            onReadOnlyTap: () => _confirmUnblock(other),
          )
        : room == null
        ? null
        : (bool compact) => Consumer(
            builder: (context, ref, _) {
              final upload = ref.watch(chatUploadProvider(widget.chatId));
              return TikumComposer(
                compact: compact,
                controller: _text,
                focusNode: _focus,
                replyTo: _replyTo == null || editing != null
                    ? null
                    : _quote(_replyTo!, meId, jump: false),
                onCancelReply: () => setState(() => _replyTo = null),
                editing: editing == null ? null : editing.content ?? '',
                onCancelEdit: _cancelEdit,
                editCanBeEmpty:
                    (editing?.hasMedia ?? false) || editing?.location != null,
                readOnly: room.isReadOnly,
                onSend: _compressing || _saving ? null : _send,
                onAttach: _compressing || editing != null
                    ? null
                    : _openAttachSheet,
                onCamera: _compressing || editing != null
                    ? null
                    : () => _openPicker(camera: true),
                attachments: editing != null
                    ? const []
                    : [
                        for (final a in _picked) _pickedItem(a),
                        for (final d in _devicePicked) _deviceItem(d),
                      ],
                onRemove: _removePicked,
                preparing: _compressing,
                onAddMore:
                    _compressing ||
                        editing != null ||
                        (_picked.isEmpty && _devicePicked.isEmpty)
                    ? null
                    : _openPicker,
                maxAttachments: maxAttachmentsPerMessage,
                uploadProgress: upload?.progress,
                uploadLabel: upload?.label,
              );
            },
          );
    final mentions =
        !blocked && _suggestions.isNotEmpty && !(room?.isReadOnly ?? true)
        ? _mentionList(meId)
        : null;

    final screen = Scaffold(
      appBar: _short
          ? null
          : PreferredSize(
              preferredSize: const TikumChatHeader(title: '').preferredSize,
              child: header,
            ),
      // Without the header the page starts under the status bar.
      body: SafeArea(
        left: false,
        right: false,
        bottom: false,
        child: _ChatLayout(
          top: top,
          list: list,
          mentions: mentions,
          composer: composer,
          quoting: _short && (_replyTo != null || editing != null),
        ),
      ),
    );
    return PopScope(
      canPop: editing == null || _saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leaveEdit());
      },
      child: screen,
    );
  }
}

/// The chat from under its header to the keyboard. The messages take the
/// height the rest leaves, as in a Column. With little of it (landscape,
/// large text) the rest scrolls instead of running over: the message box
/// keeps its last line, and a message stays in view above it. While
/// [quoting], the message replied to or edited is that message: its bar
/// takes the height, on one line, if it then fits above the message box.
class _ChatLayout extends StatelessWidget {
  const _ChatLayout({
    required this.top,
    required this.list,
    required this.mentions,
    required this.composer,
    required this.quoting,
  });

  final Widget top, list;
  final Widget? mentions;

  /// The message box, given whether its reply or edit bar is compact
  /// ([TikumComposer.compact]).
  final Widget Function(bool compact)? composer;
  final bool quoting;

  /// A message of one line; the message box around its text, and one line
  /// of that; what the reply or edit bar adds to it, and when compact.
  static const _message = 40.0, _box = 52.0, _line = 21.0;
  static const _bar = 60.0, _compactBar = 36.0;

  /// [child] at its own height, or scrolling in [max].
  static Widget _upTo(double max, Widget child, {bool fromEnd = false}) =>
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: math.max(max, 0)),
        child: SingleChildScrollView(
          reverse: fromEnd,
          primary: false,
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, page) {
      final height = page.maxHeight;
      final field = _box + MediaQuery.textScalerOf(context).scale(_line);
      final compact =
          quoting &&
          mentions == null &&
          height < _message + _bar + field &&
          height >= _compactBar + field;
      final box = compact
          ? height
          : math.min(math.max(height - _message, field), height);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, rest) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _upTo(rest.maxHeight - _message, top),
                  Expanded(child: list),
                ],
              ),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (mentions case final mentions?) Flexible(child: mentions),
                if (composer case final composer?)
                  _upTo(box, composer(compact), fromEnd: true),
              ],
            ),
          ),
        ],
      );
    },
  );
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

/// A new message's row: it grows, so the others move up with it instead of
/// jumping, and its bubble comes in ([TikumMessageEntrance]). Only the first
/// time it's built: scrolled away and back it's built again, and [entered]
/// says it has come in.
class _ArrivingRow extends StatefulWidget {
  const _ArrivingRow({
    required this.id,
    required this.entered,
    required this.from,
    required this.child,
  });

  final String id;
  final Set<String> entered;
  final TikumEntrance from;
  final Widget child;

  @override
  State<_ArrivingRow> createState() => _ArrivingRowState();
}

class _ArrivingRowState extends State<_ArrivingRow> {
  late final bool _comesIn = widget.entered.add(widget.id);

  @override
  Widget build(BuildContext context) {
    if (!_comesIn) return widget.child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: TikumMotion.of(context, TikumMotion.medium),
      curve: TikumMotion.enter,
      // Clipped by the row's fold.
      builder: (context, t, child) =>
          Align(alignment: Alignment.topCenter, heightFactor: t, child: child),
      child: TikumMessageEntrance(from: widget.from, child: widget.child),
    );
  }
}

/// A message in the list with its place in its run.
class _Placed {
  const _Placed(
    this.item, {
    required this.first,
    required this.last,
    required this.gap,
  });

  /// A [ChatMessage] or an [OutgoingMessage].
  final Object item;

  /// The first and the last message of its run.
  final bool first, last;

  /// The space above it: 2 inside a run, 10 between runs, 0 under a day
  /// label or the unread divider.
  final double gap;
}

/// The row at the top while the chat has older messages.
class _Older {
  const _Older();
}

/// The unread divider's row.
class _Unread {
  const _Unread(this.count);

  final int count;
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
    final width = media.size.width - 2 * TikumSpace.page;
    final tile = ((width - 2 * TikumSpace.sm) / 3).floorToDouble();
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
          padding: TikumInsets.page.copyWith(
            bottom: TikumInsets.bottomGutter(context),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const TikumSheetHandle(),
              const SizedBox(height: TikumSpace.sm),
              Text('Choose photos or videos', style: TikumText.title18Bold),
              const SizedBox(height: TikumSpace.xs),
              Text(
                'Up to $maxAttachmentsPerMessage items. Videos can be up to 1 minute.',
                style: TikumText.body13.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
              const SizedBox(height: TikumSpace.sm),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: TikumSpace.sm,
                    runSpacing: TikumSpace.sm,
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
              const SizedBox(height: TikumSpace.lg),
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
                      border: Border.all(
                        color: context.colors.accent,
                        width: 2,
                      ),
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
                    color: selected ? context.colors.accent : _black40,
                    border: Border.all(color: _white, width: 1.5),
                  ),
                  child: selected
                      ? Text(
                          '$order',
                          style: TikumText.body11Bold.copyWith(
                            color: context.colors.onAccent,
                          ),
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
