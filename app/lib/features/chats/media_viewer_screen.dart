import 'package:flutter/services.dart'
    show SystemUiOverlayStyle, Uint8List, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/api/media_uploader.dart';
import '../../core/format.dart';
import '../../core/models/models.dart' show ChatMessage;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/image.dart';
import '../../core/widgets/chat_widgets.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';

const _black = Color(0xFF000000);

/// Full-screen photo / video of a message (Figma 12s other's, 12t own):
/// black background, media header with download and more, the image fit
/// to the screen with pinch zoom, and the caption at the bottom. Albums
/// swipe between their items.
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
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(chatMessagesProvider(widget.chatId));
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
                return InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: Semantics(
                      image: true,
                      label: a.isVideo
                          ? 'Video ${i + 1} of ${m.attachments.length}'
                          : 'Photo ${i + 1} of ${m.attachments.length}',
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
      body = const Center(
        child: CircularProgressIndicator(color: TikumColors.accent),
      );
    }

    final shown = message;
    // Black viewer in both modes: its caption, header and empty state use
    // the dark theme, and the status bar keeps light icons. Sheets and
    // toasts open from the outer context, so they follow the app theme.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: tikumTheme(Brightness.dark),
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
