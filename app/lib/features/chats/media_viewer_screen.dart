import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ChatMessage;
import '../../core/providers.dart';
import '../../core/theme.dart';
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

  void _save() => showTikumToast(context, 'Saved to your gallery');

  void _openMore() {
    showTikumSheet<void>(
      context,
      builder: (sheetContext) => TikumSheet(
        children: [
          TikumSheetActionRow(
            icon: TikumIcons.download,
            label: 'Save to gallery',
            onTap: () {
              Navigator.of(sheetContext).pop();
              _save();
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
                      child: Image.asset(
                        a.filePath,
                        fit: BoxFit.contain,
                        excludeFromSemantics: true,
                        errorBuilder: (context, error, stackTrace) =>
                            const ColoredBox(
                              color: TikumColors.surfaceMuted,
                              child: SizedBox(width: 240, height: 180),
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

    return Scaffold(
      backgroundColor: _black,
      appBar: TikumChatHeader(
        media: true,
        title: message == null
            ? ''
            : (message.isMine ? 'You' : message.sender.name),
        subtitle: message == null ? null : chatMediaTimeLabel(message.sentAt),
        onDownload: message == null ? null : _save,
        onMore: message == null ? null : _openMore,
      ),
      body: body,
    );
  }
}
