import 'package:flutter/services.dart'
    show SystemUiOverlayStyle, Uint8List, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart' show CustomTransitionPage;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/api/media_uploader.dart';
import '../../core/format.dart';
import '../../core/models/models.dart' show ChatMessage;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart' show TikumTone;
import '../../core/widgets/icon_switcher.dart';
import '../../core/widgets/image.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../users/report_sheet.dart';

const _black = Color(0xFF000000);

/// The route page of [MediaViewerScreen]: the viewer fades in (long) and
/// out (medium) while the photo flies from its bubble ([chatMediaHero]).
/// Under reduced motion there is no flight and the fade takes 100 ms.
CustomTransitionPage<void> mediaViewerPage(
  BuildContext context, {
  LocalKey? key,
  required Widget child,
}) => CustomTransitionPage<void>(
  key: key,
  transitionDuration: TikumMotion.fadeOf(context, TikumMotion.long),
  reverseTransitionDuration: TikumMotion.fadeOf(context, TikumMotion.medium),
  transitionsBuilder: (context, animation, secondaryAnimation, child) =>
      FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: TikumMotion.standard,
        ),
        child: child,
      ),
  child: child,
);

/// Full-screen photo / video of a message (Figma 12s other's, 12t own):
/// black background, media header with download and more, the image fit
/// to the screen with pinch zoom or the video player, and the caption at
/// the bottom. Albums swipe between their items.
class MediaViewerScreen extends ConsumerStatefulWidget {
  const MediaViewerScreen({
    super.key,
    required this.chatId,
    required this.messageId,
    this.index = 0,
  });

  final String chatId;
  final String messageId;

  /// Attachment to show first.
  final int index;

  @override
  ConsumerState<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends ConsumerState<MediaViewerScreen> {
  late final PageController _pages = PageController(initialPage: widget.index);

  @override
  void initState() {
    super.initState();
    // Signed URLs last an hour (storage.md § Reading files), and a quiet
    // chat may have loaded them longer ago: the messages load again for
    // fresh ones before a video plays or a file is saved.
    Future.microtask(() {
      if (mounted) ref.read(chatActionsProvider).reload(widget.chatId);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// Opens the share sheet with the shown photo or video, where saving it
  /// to the device is one tap away.
  // ponytail: no gallery plugin; add one when a direct save is wanted.
  Future<void> _save(ChatMessage message) async {
    final items = message.attachments;
    if (items.isEmpty) return;
    final page = _pages.hasClients ? _pages.page?.round() : null;
    final item = items[(page ?? widget.index).clamp(0, items.length - 1)];
    final uploader = ref.read(mediaUploaderProvider);
    final url = item.url;
    try {
      // Against the API the file is in Storage behind its signed url;
      // sample data bundles it as an asset.
      final Uint8List bytes;
      String? type;
      if (uploader != null && url != null) {
        final file = await uploader.fetchImage(url);
        if (file == null) throw const FormatException('no file');
        bytes = file.bytes;
        type = file.contentType;
      } else {
        bytes = (await rootBundle.load(item.filePath)).buffer.asUint8List();
      }
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              bytes,
              name: item.filePath.split('/').last,
              mimeType: type,
            ),
          ],
        ),
      );
    } on Exception {
      if (mounted) showTikumToast(context, "Couldn't open this file.");
    }
  }

  void _openMore(ChatMessage message) {
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        children: [
          TikumSheetActionRow(
            icon: TikumIcons.download,
            label: 'Save or share',
            onTap: () {
              Navigator.of(sheetContext).pop();
              _save(message);
            },
          ),
          // A photo or video is an attachment of a text message, so this
          // reports that message, as Report message does in the chat.
          if (!message.isMine)
            TikumSheetActionRow(
              icon: TikumIcons.flag,
              label: 'Report',
              tone: TikumTone.alert,
              onTap: () {
                Navigator.of(sheetContext).pop();
                showReportSheet(
                  context,
                  ref,
                  target: ReportTarget.message(
                    messageId: message.id,
                    senderId: message.sender.id,
                    name: message.sender.firstName,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(chatMessagesProvider(widget.chatId));
    final accent = ref.watch(accentProvider);
    ChatMessage? message;
    for (final m in async.value ?? const <ChatMessage>[]) {
      if (m.id == widget.messageId) message = m;
    }

    final Widget body;
    if (message != null && message.hasMedia) {
      final m = message;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: PageView.builder(
              controller: _pages,
              itemCount: m.attachments.length,
              itemBuilder: (context, i) {
                final a = m.attachments[i];
                if (a.isVideo) {
                  return _VideoPage(
                    url: a.url,
                    poster: a.imagePath,
                    label: 'Video ${i + 1} of ${m.attachments.length}',
                  );
                }
                return InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: chatMediaHero(
                    context: context,
                    tag: chatMediaHeroTag(m.id, i),
                    child: Center(
                      child: Semantics(
                        image: true,
                        label: 'Photo ${i + 1} of ${m.attachments.length}',
                        child: tikumImage(
                          a.imagePath,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stackTrace) =>
                              ColoredBox(
                                color: context.colors.surfaceMuted,
                                child: const SizedBox(width: 240, height: 180),
                              ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (m.hasText)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 44),
                child: Text(m.text, style: TikumText.body14),
              ),
            ),
        ],
      );
    } else if (async.hasError || async.hasValue) {
      body = const Center(
        child: TikumEmptyState(
          icon: TikumIcons.image,
          title: "This photo isn't available",
        ),
      );
    } else {
      body = Center(child: CircularProgressIndicator(color: accent.light));
    }

    final shown = message;
    // Black viewer in both modes: its caption, header and empty state use
    // the dark theme, and the status bar keeps light icons. Sheets and
    // toasts open from the outer context, so they follow the app theme.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: tikumTheme(Brightness.dark, accent),
        child: Scaffold(
          backgroundColor: _black,
          appBar: TikumChatHeader(
            media: true,
            title: message == null
                ? ''
                : (message.isMine ? 'You' : message.sender.name),
            subtitle: message == null
                ? null
                : chatMediaTimeLabel(message.sentAt),
            onDownload: shown == null ? null : () => _save(shown),
            onMore: shown == null ? null : () => _openMore(shown),
          ),
          body: body,
        ),
      ),
    );
  }
}

/// A video of the viewer: its poster frame with a play button, then the
/// video from its signed URL (`video_player`), paused and resumed by a
/// tap, with a progress bar to scrub. The player is created on the first
/// tap, so swiping through an album loads no video.
class _VideoPage extends StatefulWidget {
  const _VideoPage({
    required this.url,
    required this.poster,
    required this.label,
  });

  /// Signed URL of the MP4; an asset path on sample data, which has no
  /// video files.
  final String? url;
  final String poster;
  final String label;

  @override
  State<_VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<_VideoPage> {
  VideoPlayerController? _player;
  bool _failed = false;

  @override
  void didUpdateWidget(_VideoPage old) {
    super.didUpdateWidget(old);
    // A fresh signed URL after a failed (expired) one: Play works again.
    // build runs next, so no setState.
    if (_failed && widget.url != old.url) {
      _player?.dispose();
      _player = null;
      _failed = false;
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final url = widget.url;
    if (url == null || !isNetworkImagePath(url)) {
      showTikumToast(context, "Sample videos don't play");
      return;
    }
    final player = VideoPlayerController.networkUrl(Uri.parse(url));
    setState(() => _player = player);
    try {
      await player.initialize();
      if (mounted) await player.play();
    } on Exception {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _toggle(VideoPlayerController player) {
    player.value.isPlaying ? player.pause() : player.play();
  }

  Widget _poster({required Widget overlay}) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: tikumImage(
            widget.poster,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) =>
                const SizedBox.shrink(),
          ),
        ),
        overlay,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    if (_failed) {
      return _poster(
        overlay: Text("Couldn't play this video", style: TikumText.body14),
      );
    }
    if (player == null) {
      return _poster(
        overlay: Semantics(
          button: true,
          label: 'Play video. ${widget.label}',
          excludeSemantics: true,
          onTap: _start,
          child: GestureDetector(
            onTap: _start,
            child: const TikumPlayButton(size: 64),
          ),
        ),
      );
    }
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (context, value, _) {
        if (!value.isInitialized) {
          return _poster(
            overlay: CircularProgressIndicator(color: context.colors.accent),
          );
        }
        return Column(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                label: value.isPlaying
                    ? 'Pause video. ${widget.label}'
                    : 'Play video. ${widget.label}',
                excludeSemantics: true,
                onTap: () => _toggle(player),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _toggle(player),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AspectRatio(
                        aspectRatio: value.aspectRatio,
                        child: VideoPlayer(player),
                      ),
                      TikumIconSwitcher(
                        value: value.isPlaying,
                        child: value.isPlaying
                            ? const SizedBox.square(dimension: 64)
                            : const TikumPlayButton(size: 64),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: VideoProgressIndicator(
                player,
                allowScrubbing: true,
                colors: VideoProgressColors(playedColor: context.colors.accent),
              ),
            ),
          ],
        );
      },
    );
  }
}
