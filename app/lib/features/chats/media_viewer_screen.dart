import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart'
    show SystemUiOverlayStyle, Uint8List, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart' show CustomTransitionPage;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/api/media_uploader.dart';
import '../../core/format.dart';
import '../../core/models/models.dart' show ChatMessage, MessageAttachment;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/icon_switcher.dart';
import '../../core/widgets/image.dart';
import '../../core/widgets/menu.dart';
import '../users/report_sheet.dart';
import 'chat_navigation.dart' show retryFailed;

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
  // The chat shows behind a photo that is being pulled away.
  opaque: false,
  transitionDuration: TikumMotion.fadeOf(context, TikumMotion.long),
  reverseTransitionDuration: TikumMotion.fadeOf(context, TikumMotion.medium),
  transitionsBuilder: (context, animation, secondaryAnimation, child) =>
      _ViewerFade(animation: animation, child: child),
  child: child,
);

/// The viewer's black fading in evenly, and gone halfway through the way
/// out, so the photo is seen flying home.
class _ViewerFade extends StatefulWidget {
  const _ViewerFade({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_ViewerFade> createState() => _ViewerFadeState();
}

class _ViewerFadeState extends State<_ViewerFade> {
  late CurvedAnimation _opacity = _curve(widget.animation);

  static CurvedAnimation _curve(Animation<double> parent) => CurvedAnimation(
    parent: parent,
    curve: TikumMotion.fade,
    reverseCurve: TikumMotion.fadeAway,
  );

  @override
  void didUpdateWidget(_ViewerFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _opacity.dispose();
      _opacity = _curve(widget.animation);
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}

/// Full-screen photo / video of a message (Figma 12s other's, 12t own):
/// black background, media header with download and more, the image fit
/// to the screen with pinch zoom or the video player, and the caption at
/// the bottom. Albums swipe between their items. Pulled up or down, the
/// photo follows the finger and the black fades; let go far enough, the
/// viewer closes and the photo lands in its bubble.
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

class _MediaViewerScreenState extends ConsumerState<MediaViewerScreen>
    with SingleTickerProviderStateMixin {
  late final PageController _pages = PageController(initialPage: widget.index);

  /// How far the photo is pulled from its place.
  Offset _pull = Offset.zero;

  /// Brings it back from [_letGoAt] when it wasn't pulled far enough.
  late final AnimationController _back = AnimationController(vsync: this)
    ..addListener(() {
      setState(() {
        _pull = Offset.lerp(
          _letGoAt,
          Offset.zero,
          TikumMotion.enter.transform(_back.value),
        )!;
      });
    });
  Offset _letGoAt = Offset.zero;

  /// The zoom of the photo on screen: zoomed in, a drag moves around in it.
  final _zoom = TransformationController();
  bool _zoomed = false;

  /// Further than this, or flung, the viewer closes.
  static const double _closeAt = 90;
  static const double _flingSpeed = 700;

  void _onZoom() {
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
  }

  void _pulled(DragUpdateDetails details) {
    _back.stop();
    // Sideways it follows half as far.
    setState(() => _pull += Offset(details.delta.dx * 0.5, details.delta.dy));
  }

  void _letGo([double speed = 0]) {
    if (_pull == Offset.zero) return;
    final far = _pull.dy.abs();
    if (far > _closeAt || (far > 20 && speed.abs() > _flingSpeed)) {
      Navigator.of(context).maybePop();
      return;
    }
    _letGoAt = _pull;
    _back
      ..duration = TikumMotion.of(context, TikumMotion.medium)
      ..forward(from: 0);
  }

  /// [child] with the pull gesture, where the photo is.
  Widget _pullable(Widget child) => RawGestureDetector(
    gestures: {
      if (!_zoomed)
        _PullRecognizer: GestureRecognizerFactoryWithHandlers<_PullRecognizer>(
          _PullRecognizer.new,
          (recognizer) => recognizer
            // The phone's own touch slop, as the zoom's recognizer has:
            // with the larger default the zoom wins every drag.
            ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
            ..onUpdate = _pulled
            ..onEnd = ((details) => _letGo(details.velocity.pixelsPerSecond.dy))
            ..onCancel = _letGo,
        ),
    },
    child: Transform.translate(
      offset: _pull,
      child: Transform.scale(
        scale: 1 - math.min(_pull.dy.abs(), 260) / 900,
        child: child,
      ),
    ),
  );

  /// The photo as the chat has it, smaller: until the full one is in, and
  /// when that can't be loaded.
  Widget _chatCopy(MessageAttachment a) => tikumImage(
    a.imagePath,
    fit: BoxFit.contain,
    // As large as the full one will be.
    width: a.width?.toDouble(),
    height: a.height?.toDouble(),
    decodeSize: TikumMediaThumb.decodeSize,
    errorBuilder: (context, error, stackTrace) => ColoredBox(
      color: context.colors.surfaceMuted,
      child: const SizedBox(width: 240, height: 180),
    ),
  );

  /// How black the page is: 1 in place, down to 0.23 as the photo is pulled
  /// away.
  double get _cover => 1 - math.min(_pull.dy.abs(), 200) / 260;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_onZoom);
  }

  @override
  void dispose() {
    _pages.dispose();
    _back.dispose();
    _zoom.dispose();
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
      if (mounted) showTikumToast(context, "Couldn't open this file");
    }
  }

  /// The rows of the header's ⋯ menu.
  List<TikumMenuAction> _options(ChatMessage message) => [
    TikumMenuItem(
      icon: TikumIcons.download,
      label: 'Save or share',
      value: () => _save(message),
    ),
    // A photo or video is an attachment of a text message, so this reports
    // that message, as Report message does in the chat.
    if (!message.isMine)
      TikumMenuItem(
        icon: TikumIcons.flag,
        label: 'Report',
        alert: true,
        value: () => showReportSheet(
          context,
          ref,
          target: ReportTarget.message(
            messageId: message.id,
            senderId: message.sender.id,
            name: message.sender.firstName,
          ),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    // The chat's own copy shows at once and follows an unsend. Loaded on its
    // own too: for fresh signed URLs, which the chat's copy gets, and for a
    // message the chat hasn't loaded.
    final loaded = ref.watch(
      chatMessageProvider((chatId: widget.chatId, id: widget.messageId)),
    );
    final accent = ref.watch(accentProvider);
    final message =
        ref
            .watch(chatMessagesProvider(widget.chatId))
            .value
            ?.where((m) => m.id == widget.messageId)
            .firstOrNull ??
        loaded.value;

    final Widget body;
    if (message != null && message.hasMedia) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _pullable(
              PageView.builder(
                controller: _pages,
                // Zoomed in, sideways moves around in the photo.
                physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
                // The next photo starts unzoomed.
                onPageChanged: (_) => _zoom.value = Matrix4.identity(),
                itemCount: message.attachments.length,
                itemBuilder: (context, i) {
                  final a = message.attachments[i];
                  if (a.isVideo) {
                    return _VideoPage(
                      url: a.url,
                      poster: a.imagePath,
                      label: 'Video ${i + 1} of ${message.attachments.length}',
                    );
                  }
                  return InteractiveViewer(
                    transformationController: _zoom,
                    minScale: 1,
                    maxScale: 4,
                    child: chatMediaHero(
                      context: context,
                      tag: chatMediaHeroTag(message.id, i),
                      child: Center(
                        child: Semantics(
                          image: true,
                          label:
                              'Photo ${i + 1} of ${message.attachments.length}',
                          child: tikumImage(
                            a.imagePath,
                            fit: BoxFit.contain,
                            placeholder: (_) => _chatCopy(a),
                            errorBuilder: (_, _, _) => _chatCopy(a),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (message.hasText)
            Opacity(
              opacity: _cover,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: TikumInsets.page.copyWith(
                    top: TikumSpace.lg,
                    bottom: TikumSpace.xxxl,
                  ),
                  child: Text(message.text, style: TikumText.body14),
                ),
              ),
            ),
        ],
      );
    } else if (message == null && loaded.hasError && !loaded.retrying) {
      body = TikumLoadError(
        title: "This photo or video isn't available",
        onRetry: () => retryFailed(ref, [
          meProvider,
          chatMessageProvider((chatId: widget.chatId, id: widget.messageId)),
        ]),
        retrying: loaded.isLoading,
      );
    } else if (message != null || loaded.hasValue) {
      body = const Center(
        child: TikumEmptyState(
          icon: TikumIcons.image,
          title: "This photo or video isn't available",
        ),
      );
    } else {
      body = Center(child: CircularProgressIndicator(color: accent.light));
    }

    // Black viewer in both modes: its caption, header and empty state use
    // the dark theme, and the status bar keeps light icons. Sheets and
    // toasts open from the outer context, so they follow the app theme.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: tikumTheme(Brightness.dark, accent),
        child: Scaffold(
          backgroundColor: _black.withValues(alpha: _cover),
          appBar: PreferredSize(
            preferredSize: const TikumChatHeader(title: '').preferredSize,
            child: Opacity(
              opacity: _cover,
              child: TikumChatHeader(
                media: true,
                title: message == null
                    ? ''
                    : (message.isMine ? 'You' : message.sender.name),
                subtitle: message == null
                    ? null
                    : chatMediaTimeLabel(message.sentAt),
                onDownload: message == null ? null : () => _save(message),
                onMore: message == null ? null : () => _options(message),
              ),
            ),
          ),
          body: body,
        ),
      ),
    );
  }
}

/// A vertical drag with one finger: a second one is a pinch, which the
/// photo's zoom takes.
class _PullRecognizer extends VerticalDragGestureRecognizer {
  int _fingers = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (++_fingers > 1) {
      resolve(GestureDisposition.rejected);
      return;
    }
    super.addAllowedPointer(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _fingers = 0;
    super.didStopTrackingLastPointer(pointer);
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
            // The chat's copy, which is there already.
            decodeSize: TikumMediaThumb.decodeSize,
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
              padding: TikumInsets.horizontal.copyWith(top: TikumSpace.md),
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
