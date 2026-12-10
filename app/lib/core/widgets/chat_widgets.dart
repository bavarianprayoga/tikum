import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui show BoxHeightStyle;

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        RenderObjectWithChildMixin,
        RenderParagraph,
        RenderProxyBox;
import 'package:flutter/services.dart'
    show HapticFeedback, SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../links.dart';
import '../motion.dart';
import '../theme.dart';
import 'buttons.dart';
import 'icon.dart';
import 'image.dart';
import 'labels.dart';
import 'motion_widgets.dart';
import 'ticket.dart';

/// Media overlays (outside the token palette on purpose).
const _white = Color(0xFFFFFFFF);
const _black = Color(0xFF000000);
const _black50 = Color(0x80000000);
const _black55 = Color(0x8C000000);
const _black60 = Color(0x99000000);

TextStyle _mono11Muted(BuildContext context) =>
    TikumText.mono11.copyWith(color: context.colors.inkMuted);
TextStyle _meta10(BuildContext context) =>
    TikumText.body11.copyWith(fontSize: 10, color: context.colors.inkMuted);

/// One photo or video in a message or in the composer tray.
class TikumMediaItem {
  const TikumMediaItem({
    required this.imagePath,
    this.isVideo = false,
    this.durationLabel,
    this.bytes,
  });

  final String imagePath;

  /// A photo, or a video's poster frame, picked on the device and not
  /// uploaded yet (the composer tray, a message still on its way); shown
  /// instead of [imagePath].
  final Uint8List? bytes;
  final bool isVideo;

  /// e.g. "0:12"; shown on video thumbs only.
  final String? durationLabel;
}

// ---------------------------------------------------------------------------
// Shared private parts
// ---------------------------------------------------------------------------

/// 48x48 tap target around a smaller icon.
class _IconTap extends StatelessWidget {
  const _IconTap({
    required this.label,
    required this.onTap,
    required this.child,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(width: 48, height: 48, child: Center(child: child)),
        ),
      ),
    );
  }
}

/// 42px filled circle inside a 48x48 tap target. onTap null = 40% opacity.
class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.label,
    required this.icon,
    required this.iconSize,
    required this.fill,
    required this.iconColor,
    required this.onTap,
  });

  final String label;
  final TikumIcons icon;
  final double iconSize;
  final Color fill;
  final Color iconColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Material(
                color: fill,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: Center(
                      child: TikumIcon(icon, size: iconSize, color: iconColor),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Translucent circle with a play triangle, over a video's poster frame
/// (40px on thumbs, larger in the viewer).
class TikumPlayButton extends StatelessWidget {
  const TikumPlayButton({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: const DecoratedBox(
        decoration: BoxDecoration(color: _black50, shape: BoxShape.circle),
        child: CustomPaint(painter: _PlayPainter()),
      ),
    );
  }
}

class _PlayPainter extends CustomPainter {
  const _PlayPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final k = size.width / 40;
    final path = Path()
      ..moveTo(c.dx - 4 * k, c.dy - 7 * k)
      ..lineTo(c.dx + 8 * k, c.dy)
      ..lineTo(c.dx - 4 * k, c.dy + 7 * k)
      ..close();
    canvas.drawPath(path, Paint()..color = _white);
  }

  @override
  bool shouldRepaint(_PlayPainter oldDelegate) => false;
}

// ---------------------------------------------------------------------------
// Avatars
// ---------------------------------------------------------------------------

/// Stacked pair of circles for group chats ([size] 44 in rows, 36 in the
/// chat header). The front circle has a 2px Surface ring.
class TikumGroupAvatar extends StatelessWidget {
  const TikumGroupAvatar({
    super.key,
    required this.colors,
    this.size = 44,
    this.ringColor,
  });

  /// (back, front) circle colours.
  final (Color, Color) colors;
  final double size;

  /// Defaults to the palette's surface.
  final Color? ringColor;

  @override
  Widget build(BuildContext context) {
    final circle = size * 30 / 44;
    final ring = ringColor ?? context.colors.surface;
    final (back, front) = colors;
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              child: Container(
                width: circle,
                height: circle,
                decoration: BoxDecoration(color: back, shape: BoxShape.circle),
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: circle + 4,
                height: circle + 4,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(color: ring, shape: BoxShape.circle),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: front,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chat row (Inbox)
// ---------------------------------------------------------------------------

enum TikumChatRowType { dm, session, group }

/// Inbox row, 64px high, radius 14, Surface. Archived session rows use the
/// session type with a read-only preview. An empty [time] hides the time.
/// dm: [initials] + [avatarColor]; session: [day] + [month] + [categoryColor];
/// group: [groupColors].
class TikumChatRow extends StatelessWidget {
  const TikumChatRow({
    super.key,
    required this.type,
    required this.title,
    required this.time,
    required this.preview,
    this.unreadCount = 0,
    this.initials = '',
    this.avatarColor,
    this.day = '',
    this.month = '',
    this.categoryColor = TikumColors.accent,
    this.groupColors,
    this.onTap,
  });

  final TikumChatRowType type;
  final String title, time, preview;
  final int unreadCount;
  final String initials;
  final Color? avatarColor;
  final String day, month;
  final Color categoryColor;

  /// Defaults to (accent, the palette's inkSubtle).
  final (Color, Color)? groupColors;
  final VoidCallback? onTap;

  static const _radius = BorderRadius.all(Radius.circular(14));

  Widget _texts(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TikumText.title16,
              ),
            ),
            if (time.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(time, maxLines: 1, style: _mono11Muted(context)),
            ],
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                preview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TikumText.body14.copyWith(
                  color: context.colors.inkMuted,
                ),
              ),
            ),
            if (unreadCount > 0) ...[
              const SizedBox(width: 8),
              TikumBadge(unreadCount),
            ],
          ],
        ),
      ],
    );
  }

  Widget _dateBlock() {
    final base = TikumText.tag12.copyWith(
      letterSpacing: 0,
      color: TikumColors.onColor,
    );
    return ColoredBox(
      color: categoryColor,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              day,
              maxLines: 1,
              style: base.copyWith(fontSize: 24, height: 1.1),
            ),
            Text(
              month,
              maxLines: 1,
              style: base.copyWith(fontWeight: FontWeight.w600, height: 1.2),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (type == TikumChatRowType.session) {
      content = Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 56,
            child: _dateBlock(),
          ),
          const Positioned(
            left: 56,
            top: 0,
            bottom: 0,
            child: TikumPerforation(vertical: true),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(76, 10, 12, 10),
            child: _texts(context),
          ),
        ],
      );
    } else {
      content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            if (type == TikumChatRowType.dm)
              TikumAvatar(initials, size: 44, color: avatarColor)
            else
              TikumGroupAvatar(
                colors:
                    groupColors ??
                    (TikumColors.accent, context.colors.inkSubtle),
              ),
            const SizedBox(width: 12),
            Expanded(child: _texts(context)),
          ],
        ),
      );
    }

    final label = StringBuffer('$title. $preview');
    if (time.isNotEmpty) label.write('. $time');
    if (unreadCount > 0) label.write('. $unreadCount unread');

    return Semantics(
      button: onTap != null,
      label: label.toString(),
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: context.colors.surface,
        borderRadius: _radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: content,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Media thumb
// ---------------------------------------------------------------------------

/// Hero tag shared by a message's photo [index] in the chat and in the
/// media viewer, so the photo flies between them.
String chatMediaHeroTag(String messageId, int index) =>
    'chat-media-$messageId-$index';

/// Flies the viewer's image both ways (the destination on push, the source
/// on pop), so the cover-fit thumb doesn't jump to the contain-fit photo
/// when the flight lands.
Widget chatMediaHeroShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  final viewer = direction == HeroFlightDirection.push
      ? toHeroContext
      : fromHeroContext;
  return (viewer.widget as Hero).child;
}

/// [child] as the [Hero] of a chat photo; no flight under reduced motion
/// (the viewer route then only fades).
Widget chatMediaHero({
  required BuildContext context,
  required Object tag,
  required Widget child,
}) => HeroMode(
  enabled: !TikumMotion.reduced(context),
  child: Hero(
    tag: tag,
    flightShuttleBuilder: chatMediaHeroShuttle,
    child: child,
  ),
);

/// Cover image with rounded corners. Videos add a centred play circle
/// (unless [showPlayIcon] is false) and a bottom-left duration pill.
class TikumMediaThumb extends StatelessWidget {
  const TikumMediaThumb({
    super.key,
    required this.imagePath,
    this.bytes,
    this.isVideo = false,
    this.durationLabel,
    this.width = 232,
    this.height = 180,
    this.radius = 12,
    this.showPlayIcon = true,
    this.heroTag,
  });

  final String imagePath;

  /// Picked on the device: shown instead of [imagePath].
  final Uint8List? bytes;
  final bool isVideo;
  final String? durationLabel;
  final double width, height, radius;
  final bool showPlayIcon;

  /// [chatMediaHeroTag] of this photo, so it flies into the media viewer;
  /// null = no Hero.
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final tag = heroTag;
    final thumb = _thumb();
    if (tag == null) return thumb;
    return chatMediaHero(context: context, tag: tag, child: thumb);
  }

  Widget _thumb() {
    final inset = width < 100 ? 4.0 : 6.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            switch (bytes) {
              final bytes? => Image.memory(
                bytes,
                fit: BoxFit.cover,
                cacheWidth: (width * 3).round(),
                excludeFromSemantics: true,
              ),
              null => tikumImage(imagePath, fit: BoxFit.cover),
            },
            if (isVideo && showPlayIcon) const Center(child: TikumPlayButton()),
            if (isVideo && durationLabel != null)
              Positioned(
                left: inset,
                bottom: inset,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _black55,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    durationLabel!,
                    maxLines: 1,
                    style: TikumText.body12Medium.copyWith(
                      fontSize: 10,
                      height: 1.3,
                      color: _white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chat message
// ---------------------------------------------------------------------------

/// One message. Others: 28px avatar, optional [senderName] (session/group
/// chats), Surface muted bubble, time. Me: right-aligned Ink bubble with time
/// and [status] ("✓✓ Read" / "✓ Sent", or "Not sent" in Alert with
/// [alertStatus] while it isn't stored; [pending] shows "Sending…" instead).
/// [media]: one item 232x180, two side by side 114x152, more as a 2-column
/// grid. Bubbles are at most 70% of the parent width.
///
/// With [onLinkTap], web addresses in [text] are underlined and open on a
/// tap ([TikumLinkText]). [linkPreview] (a session card for an invite link)
/// sits under the bubble, at most as wide as a bubble can be.
///
/// A reply shows its [quote] at the top of the bubble; [reactions] sit
/// under it as pills, one tap target ([onReactionsTap]). [onAvatarTap]
/// makes others' avatar and name open their profile.
class TikumChatBubble extends StatelessWidget {
  const TikumChatBubble({
    super.key,
    required this.isMe,
    this.senderName,
    this.text,
    required this.time,
    this.status,
    this.alertStatus = false,
    this.initials = '',
    this.avatarColor,
    this.media = const [],
    this.onMediaTap,
    this.onTap,
    this.onLongPress,
    this.pending = false,
    this.mediaHeroId,
    this.onLinkTap,
    this.linkPreview,
    this.quote,
    this.reactions = const [],
    this.onReactionsTap,
    this.onAvatarTap,
    this.avatarLabel,
  });

  final bool isMe;
  final String? senderName;
  final String? text;
  final String time;
  final String? status;
  final bool alertStatus;
  final String initials;
  final Color? avatarColor;
  final List<TikumMediaItem> media;
  final ValueChanged<int>? onMediaTap;
  final VoidCallback? onTap, onLongPress;

  /// My message before the server confirmed it: 60% opacity and a
  /// "Sending…" caption in place of the time.
  final bool pending;

  /// The message's id: its photos fly into the media viewer under
  /// [chatMediaHeroTag]. Null = no Hero (e.g. a pending message).
  final String? mediaHeroId;

  final ValueChanged<Uri>? onLinkTap;
  final Widget? linkPreview;

  /// The message this one replies to.
  final TikumQuote? quote;

  /// By emoji, as the screen orders them.
  final List<TikumReactionCount> reactions;
  final VoidCallback? onReactionsTap;

  /// Others' messages: opens the sender's profile (or a sheet for it).
  final VoidCallback? onAvatarTap;

  /// What the avatar announces, e.g. "Bima's profile".
  final String? avatarLabel;

  static const double _mediaWidth = 232;
  static const _bubbleRadius = BorderRadius.all(Radius.circular(16));
  static const _thumbRadius = BorderRadius.all(Radius.circular(12));

  bool get _hasText => text != null && text!.isNotEmpty;

  Widget _thumb(int index, double width, double height) {
    final item = media[index];
    final tap = onMediaTap == null ? null : () => onMediaTap!(index);
    return Semantics(
      button: tap != null,
      label: item.isVideo ? 'Video ${index + 1}' : 'Photo ${index + 1}',
      onTap: tap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TikumMediaThumb(
              imagePath: item.imagePath,
              bytes: item.bytes,
              isVideo: item.isVideo,
              durationLabel: item.durationLabel,
              width: width,
              height: height,
              // The viewer plays videos in place of a still, so only
              // photos fly.
              heroTag: mediaHeroId == null || item.isVideo
                  ? null
                  : chatMediaHeroTag(mediaHeroId!, index),
            ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: _thumbRadius,
                onTap: tap,
                onLongPress: onLongPress,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mediaLayout(double width) {
    if (media.length == 1) {
      return _thumb(0, width, width * 180 / _mediaWidth);
    }
    final cell = (width - 4) / 2;
    if (media.length == 2) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _thumb(0, cell, cell * 152 / 114),
          const SizedBox(width: 4),
          _thumb(1, cell, cell * 152 / 114),
        ],
      );
    }
    final rows = <Widget>[];
    for (var i = 0; i < media.length; i += 2) {
      if (i + 1 < media.length) {
        rows.add(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _thumb(i, cell, cell),
              const SizedBox(width: 4),
              _thumb(i + 1, cell, cell),
            ],
          ),
        );
      } else {
        rows.add(_thumb(i, width, cell));
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: rows,
    );
  }

  Widget _bubble(BuildContext context, double maxWidth) {
    final colors = context.colors;
    final fill = isMe ? colors.ink : colors.surfaceMuted;
    final textStyle = TikumText.body14.copyWith(
      color: isMe ? colors.onInk : colors.ink,
    );

    final quoted = quote;
    final Widget inner;
    if (media.isEmpty) {
      final body = TikumLinkText(
        text ?? '',
        style: textStyle,
        onTap: onLinkTap,
      );
      inner = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: quoted == null
            ? Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: body,
              )
            // As wide as the wider of the quote and the text.
            : IntrinsicWidth(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 9),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _QuoteBox(quote: quoted, onDark: isMe),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                        child: body,
                      ),
                    ],
                  ),
                ),
              ),
      );
    } else {
      final mediaWidth = math.max(0.0, math.min(_mediaWidth, maxWidth - 8));
      inner = SizedBox(
        width: mediaWidth + 8,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (quoted != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: SizedBox(
                    width: mediaWidth,
                    child: _QuoteBox(quote: quoted, onDark: isMe),
                  ),
                ),
              _mediaLayout(mediaWidth),
              if (_hasText)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 7, 8, 5),
                  child: TikumLinkText(
                    text!,
                    style: textStyle,
                    onTap: onLinkTap,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Material(
      color: fill,
      borderRadius: _bubbleRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, onLongPress: onLongPress, child: inner),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 412.0;
        final available = isMe ? width : width - 36;
        final maxBubble = math.max(0.0, math.min(width * 0.7, available));
        final bubble = _bubble(context, maxBubble);
        final meta = _meta10(context);
        final preview = linkPreview == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxBubble),
                  child: linkPreview,
                ),
              );
        final reacted = reactions.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 4),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxBubble),
                  child: TikumReactionPills(
                    reactions: reactions,
                    onTap: onReactionsTap,
                  ),
                ),
              );

        if (isMe) {
          return Align(
            alignment: Alignment.centerRight,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                AnimatedOpacity(
                  opacity: pending ? 0.6 : 1,
                  duration: TikumMotion.fadeOf(context, TikumMotion.short),
                  curve: TikumMotion.enter,
                  child: bubble,
                ),
                ?reacted,
                ?preview,
                const SizedBox(height: 3),
                if (pending)
                  Semantics(
                    container: true,
                    liveRegion: true,
                    label: 'Sending',
                    excludeSemantics: true,
                    child: Text('Sending…', style: meta),
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(time, style: meta),
                      if (status != null) ...[
                        const SizedBox(width: 4),
                        Text(
                          status!,
                          style: alertStatus
                              ? meta.copyWith(color: TikumColors.alert)
                              : meta,
                        ),
                      ],
                    ],
                  ),
              ],
            ),
          );
        }

        Widget avatar = TikumAvatar(initials, size: 28, color: avatarColor);
        Widget? name = senderName == null
            ? null
            : Text(
                senderName!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TikumText.body11.copyWith(
                  fontWeight: FontWeight.w500,
                  color: context.colors.inkMuted,
                ),
              );
        final openProfile = onAvatarTap;
        if (openProfile != null) {
          avatar = Semantics(
            container: true,
            button: true,
            label: avatarLabel ?? 'Profile',
            onTap: openProfile,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: openProfile,
              child: avatar,
            ),
          );
          // The avatar announces the person already.
          if (name != null) {
            name = ExcludeSemantics(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: openProfile,
                child: name,
              ),
            );
          }
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            avatar,
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (name != null) ...[name, const SizedBox(height: 3)],
                  bubble,
                  ?reacted,
                  ?preview,
                  const SizedBox(height: 3),
                  Text(time, style: meta),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Replies and reactions
// ---------------------------------------------------------------------------

/// The quoted message of a reply: who wrote it and its text ("Photo",
/// "Message unsent"). [onTap] jumps to it.
class TikumQuote {
  const TikumQuote({required this.name, required this.text, this.onTap});

  /// "Bima", or "You" for my own message.
  final String name;
  final String text;
  final VoidCallback? onTap;
}

/// One emoji under a message: how many chose it, and whether I did.
class TikumReactionCount {
  const TikumReactionCount(this.emoji, this.count, {this.mine = false});

  final String emoji;
  final int count;
  final bool mine;
}

/// [TikumQuote] in a bubble: an accent bar, the name and up to two lines.
class _QuoteBox extends StatelessWidget {
  const _QuoteBox({required this.quote, required this.onDark});

  final TikumQuote quote;

  /// In my (Ink) bubble.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fill = onDark
        ? colors.onInk.withValues(alpha: 0.14)
        : colors.ink.withValues(alpha: 0.06);
    final ink = onDark ? colors.onInk : colors.ink;
    final muted = onDark
        ? colors.onInk.withValues(alpha: 0.72)
        : colors.inkMuted;
    final tap = quote.onTap;
    return Semantics(
      container: true,
      button: tap != null,
      label: 'Reply to ${quote.name}: ${quote.text}',
      onTap: tap,
      excludeSemantics: true,
      // A long press still reaches the bubble's message sheet.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: fill,
              border: const Border(
                left: BorderSide(color: TikumColors.accent, width: 3),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(9, 6, 10, 7),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    quote.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TikumText.body12.copyWith(
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                  Text(
                    quote.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TikumText.body12.copyWith(color: muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The reactions under a bubble: a pill per emoji with its count, mine
/// outlined in Accent. The whole row is one tap target (who reacted).
class TikumReactionPills extends StatelessWidget {
  const TikumReactionPills({super.key, required this.reactions, this.onTap});

  final List<TikumReactionCount> reactions;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = [for (final r in reactions) '${r.emoji} ${r.count}']
        .join(', ');
    return Semantics(
      button: onTap != null,
      label: 'Reactions: $label',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final r in reactions)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: r.mine
                      ? TikumColors.accent.withValues(alpha: 0.12)
                      : colors.surface,
                  border: Border.all(
                    color: r.mine ? TikumColors.accent : colors.border,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  child: Text(
                    r.count > 1 ? '${r.emoji} ${r.count}' : r.emoji,
                    style: TikumText.body12.copyWith(color: colors.ink),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The reactions to pick from, in a row (top of the message sheet).
/// [selected] is mine, tinted; picking it again removes it.
class TikumReactionPicker extends StatelessWidget {
  const TikumReactionPicker({
    super.key,
    required this.emojis,
    this.selected,
    required this.onPick,
  });

  final List<String> emojis;
  final String? selected;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final e in emojis)
            Semantics(
              button: true,
              selected: e == selected,
              label: e == selected ? 'Remove reaction $e' : 'React with $e',
              onTap: () => onPick(e),
              excludeSemantics: true,
              child: Material(
                color: e == selected
                    ? TikumColors.accent.withValues(alpha: 0.16)
                    : colors.surfaceMuted,
                shape: CircleBorder(
                  side: e == selected
                      ? const BorderSide(color: TikumColors.accent)
                      : BorderSide.none,
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onPick(e),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                      child: Text(
                        e,
                        style: const TextStyle(fontSize: 24, height: 1.2),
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
}

/// Swipe a message right to reply. It follows the finger up to 72 px while
/// a reply icon fades in; let go past [trigger] (a light tick marks it) to
/// reply, then it springs back. Without [onReply] it doesn't move, and the
/// tree stays the same, so a bubble keeps its state when replying becomes
/// possible (the outbox's copy giving way to the stored one).
class TikumSwipeToReply extends StatefulWidget {
  const TikumSwipeToReply({super.key, required this.child, this.onReply});

  final Widget child;
  final VoidCallback? onReply;

  static const double trigger = 56;
  static const double _max = 72;

  @override
  State<TikumSwipeToReply> createState() => _TikumSwipeToReplyState();
}

class _TikumSwipeToReplyState extends State<TikumSwipeToReply>
    with SingleTickerProviderStateMixin {
  late final AnimationController _dx = AnimationController(
    vsync: this,
    upperBound: TikumSwipeToReply._max,
  );
  bool _armed = false;

  @override
  void dispose() {
    _dx.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails details) {
    _dx.value = (_dx.value + details.delta.dx).clamp(
      0.0,
      TikumSwipeToReply._max,
    );
    final armed = _dx.value >= TikumSwipeToReply.trigger;
    if (armed && !_armed) HapticFeedback.selectionClick();
    _armed = armed;
  }

  void _end([DragEndDetails? _]) {
    if (_armed) widget.onReply?.call();
    _armed = false;
    final duration = TikumMotion.of(context, TikumMotion.short);
    if (duration == Duration.zero) {
      _dx.value = 0;
    } else {
      _dx.animateTo(0, duration: duration, curve: TikumMotion.standard);
    }
  }

  @override
  void didUpdateWidget(TikumSwipeToReply oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onReply == null) {
      _armed = false;
      if (_dx.value != 0) _dx.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onReply != null;
    final colors = context.colors;
    // Reply is in the message sheet too, for screen readers.
    return GestureDetector(
      excludeFromSemantics: true,
      onHorizontalDragUpdate: enabled ? _update : null,
      onHorizontalDragEnd: enabled ? _end : null,
      onHorizontalDragCancel: enabled ? _end : null,
      child: AnimatedBuilder(
        animation: _dx,
        child: widget.child,
        builder: (context, child) {
          final dx = _dx.value;
          final shown = (dx / TikumSwipeToReply.trigger).clamp(0.0, 1.0);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: ExcludeSemantics(
                  child: Center(
                    child: Opacity(
                      opacity: shown,
                      child: Transform.scale(
                        scale: 0.6 + 0.4 * shown,
                        child: Container(
                          width: 30,
                          height: 30,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: colors.surfaceMuted,
                          ),
                          child: TikumIcon(
                            TikumIcons.reply,
                            size: 16,
                            color: colors.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Transform.translate(offset: Offset(dx, 0), child: child),
            ],
          );
        },
      ),
    );
  }
}

/// "Replying to Bima" above the composer's field, with a close button.
class _ReplyBar extends StatelessWidget {
  const _ReplyBar({required this.quote, this.onCancel});

  final TikumQuote quote;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(3, 0, 3, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceMuted,
            border: const Border(
              left: BorderSide(color: TikumColors.accent, width: 3),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  container: true,
                  label: 'Replying to ${quote.name}: ${quote.text}',
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Replying to ${quote.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TikumText.body12.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                        Text(
                          quote.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TikumText.body13.copyWith(
                            color: colors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              _IconTap(
                label: 'Cancel reply',
                onTap: onCancel,
                child: TikumIcon(TikumIcons.x, size: 18, color: colors.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [text] in [style], with each web address in it ([findLinks]) underlined
/// and passed to [onTap] when tapped. A long press still reaches the bubble
/// (the message sheet). Without [onTap] it's plain text.
class TikumLinkText extends StatefulWidget {
  const TikumLinkText(this.text, {super.key, required this.style, this.onTap});

  final String text;
  final TextStyle style;
  final ValueChanged<Uri>? onTap;

  @override
  State<TikumLinkText> createState() => _TikumLinkTextState();
}

class _TikumLinkTextState extends State<TikumLinkText> {
  static const _linkStyle = TextStyle(decoration: TextDecoration.underline);

  final _recognizers = <TapGestureRecognizer>[];

  /// Null: no address in the text, or no [TikumLinkText.onTap].
  List<InlineSpan>? _spans;

  /// Where the addresses are in the text.
  List<TextRange> _links = const [];

  @override
  void initState() {
    super.initState();
    _split();
  }

  @override
  void didUpdateWidget(TikumLinkText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        (oldWidget.onTap == null) != (widget.onTap == null)) {
      _disposeRecognizers();
      _split();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  void _split() {
    final text = widget.text;
    final links = widget.onTap == null ? const <TextLink>[] : findLinks(text);
    if (links.isEmpty) {
      _spans = null;
      return;
    }
    final spans = <InlineSpan>[];
    var at = 0;
    for (final link in links) {
      if (link.start > at) {
        spans.add(TextSpan(text: text.substring(at, link.start)));
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => widget.onTap?.call(link.uri);
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: text.substring(link.start, link.end),
          style: _linkStyle,
          recognizer: recognizer,
        ),
      );
      at = link.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    _spans = spans;
    _links = [
      for (final link in links) TextRange(start: link.start, end: link.end),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final spans = _spans;
    if (spans == null) return Text(widget.text, style: widget.style);
    return _LineGapHit(
      links: _links,
      child: Text.rich(TextSpan(children: spans), style: widget.style),
    );
  }
}

/// Lets a tap in the space between two lines of a link reach it. Flutter
/// hits a span only inside its glyphs, and a line height above 1 leaves
/// a strip between lines that belongs to no glyph. A tap there inside a
/// link's line is moved up or down onto the link's glyphs.
class _LineGapHit extends SingleChildRenderObjectWidget {
  const _LineGapHit({required this.links, required super.child});

  final List<TextRange> links;

  @override
  _RenderLineGapHit createRenderObject(BuildContext context) =>
      _RenderLineGapHit(links);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLineGapHit renderObject,
  ) {
    renderObject.links = links;
  }
}

class _RenderLineGapHit extends RenderProxyBox {
  _RenderLineGapHit(this.links);

  List<TextRange> links;

  /// The paragraph under the wrappers [Text] may add (same geometry).
  RenderParagraph? get _paragraph {
    RenderObject? node = child;
    while (node != null && node is! RenderParagraph) {
      node = node is RenderObjectWithChildMixin<RenderBox> ? node.child : null;
    }
    return node as RenderParagraph?;
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final paragraph = _paragraph;
    return super.hitTestChildren(
      result,
      position: paragraph == null ? position : _onGlyphs(paragraph, position),
    );
  }

  Offset _onGlyphs(RenderParagraph paragraph, Offset position) {
    for (final link in links) {
      final selection = TextSelection(
        baseOffset: link.start,
        extentOffset: link.end,
      );
      final lines = paragraph.getBoxesForSelection(
        selection,
        boxHeightStyle: ui.BoxHeightStyle.includeLineSpacingMiddle,
      );
      for (final line in lines) {
        final lineRect = line.toRect();
        if (!lineRect.contains(position)) continue;
        for (final glyphs in paragraph.getBoxesForSelection(selection)) {
          final rect = glyphs.toRect();
          if (rect.center.dy > lineRect.top &&
              rect.center.dy < lineRect.bottom) {
            return Offset(position.dx, rect.center.dy);
          }
        }
      }
    }
    return position;
  }
}

/// Centred day label ("Yesterday", "Today", "Wed 19 Nov").
class TikumChatDay extends StatelessWidget {
  const TikumChatDay(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Center(
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: _mono11Muted(context),
        ),
      ),
    );
  }
}

/// Centred Surface muted pill ("Bima joined the session").
class TikumSystemMessage extends StatelessWidget {
  const TikumSystemMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: context.colors.surfaceMuted,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TikumText.body12.copyWith(color: context.colors.inkMuted),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chat header
// ---------------------------------------------------------------------------

/// Chat app bar. Includes top safe-area padding. [avatar] e.g. TikumAvatar
/// size 36 or TikumGroupAvatar size 36. [media] = viewer variant: black
/// background, no avatar, no bottom line, download + more actions.
/// onBack default = Navigator.maybePop.
class TikumChatHeader extends StatelessWidget implements PreferredSizeWidget {
  const TikumChatHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.avatar,
    this.onBack,
    this.onMore,
    this.media = false,
    this.onDownload,
    this.onTitleTap,
    this.titleTapLabel,
  });

  final String title;
  final String? subtitle;
  final Widget? avatar;
  final VoidCallback? onBack, onMore, onDownload;
  final bool media;

  /// The avatar and title as one tap target, e.g. the other person's
  /// profile; [titleTapLabel] says where it goes ("View profile").
  final VoidCallback? onTitleTap;
  final String? titleTapLabel;

  @override
  Size get preferredSize => const Size.fromHeight(62);

  @override
  Widget build(BuildContext context) {
    // The media variant sits over black in both modes (light status bar
    // icons).
    if (media) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Theme(
          data: tikumTheme(Brightness.dark),
          child: Builder(builder: _header),
        ),
      );
    }
    return _header(context);
  }

  /// The avatar, title and subtitle; tappable with [onTitleTap].
  Widget _titleBlock(BuildContext context) {
    final block = Row(
      children: [
        if (!media && avatar != null) ...[
          ExcludeSemantics(child: avatar!),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TikumText.title16Bold.copyWith(fontSize: 17),
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TikumText.body12.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    final tap = onTitleTap;
    if (tap == null || media) return block;
    return Semantics(
      button: true,
      hint: titleTapLabel,
      onTap: tap,
      child: InkWell(
        onTap: tap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: block,
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Material(
      color: media ? _black : context.colors.canvas,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: media
              ? null
              : Border(bottom: BorderSide(color: context.colors.border)),
        ),
        child: SafeArea(
          bottom: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 62),
            // 48px tap boxes carry 12px of spacing around the 24px icons, so
            // the outer padding is 4 instead of 16.
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  _IconTap(
                    label: 'Back',
                    onTap: onBack ?? () => Navigator.of(context).maybePop(),
                    child: const TikumIcon(TikumIcons.chevronLeft),
                  ),
                  Expanded(child: _titleBlock(context)),
                  if (media)
                    _IconTap(
                      label: 'Download',
                      onTap: onDownload,
                      child: const TikumIcon(TikumIcons.download),
                    ),
                  _IconTap(
                    label: 'More options',
                    onTap: onMore,
                    child: const TikumIcon(TikumIcons.more),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Pinned session
// ---------------------------------------------------------------------------

/// Session card pinned above the messages of a session chat. The whole card
/// is the "View" tap target. The screen adds the 10,16 outer padding.
class TikumPinnedSession extends StatelessWidget {
  const TikumPinnedSession({
    super.key,
    required this.timeLabel,
    required this.categoryColor,
    required this.title,
    required this.detail,
    this.onView,
  });

  final String timeLabel;
  final Color categoryColor;
  final String title, detail;
  final VoidCallback? onView;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(Radius.circular(12)),
      side: BorderSide(color: context.colors.border),
    );
    return Semantics(
      button: onView != null,
      label: '$title, $timeLabel. $detail. View session',
      onTap: onView,
      excludeSemantics: true,
      child: Material(
        color: context.colors.surface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onView,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: categoryColor,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    timeLabel,
                    maxLines: 1,
                    style: TikumText.tag12.copyWith(
                      fontSize: 16,
                      letterSpacing: 0,
                      color: TikumColors.onColor,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body15SemiBold,
                      ),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TikumText.body13.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text('View', style: TikumText.body13Medium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Composer
// ---------------------------------------------------------------------------

/// Message composer. Includes bottom safe-area padding, which gives way to
/// the keyboard (10 above and below the field while it's open). Send is enabled when
/// the [controller] has text or [attachments] is not empty, and at most
/// [maxAttachments] items are attached. [readOnly] shows the lock line instead.
class TikumComposer extends StatelessWidget {
  const TikumComposer({
    super.key,
    this.controller,
    this.focusNode,
    this.onSend,
    this.onAttach,
    this.attachments = const [],
    this.onRemove,
    this.onAddMore,
    this.maxAttachments = 10,
    this.preparing = false,
    this.readOnly = false,
    this.readOnlyLabel = 'Archived chat · read-only',
    this.uploadProgress,
    this.uploadLabel,
    this.replyTo,
    this.onCancelReply,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final VoidCallback? onSend, onAttach, onAddMore;
  final List<TikumMediaItem> attachments;
  final ValueChanged<int>? onRemove;
  final int maxAttachments;

  /// A picked video is being compressed: the tray shows a spinner tile.
  final bool preparing;
  final bool readOnly;
  final String readOnlyLabel;

  /// Null when nothing is uploading; else the uploaded fraction (0–1),
  /// shown as a 2px bar along the top. Send stays free: the chat's outbox
  /// queues the next message.
  final double? uploadProgress;

  /// The field's hint while uploading, e.g. "Uploading 1 of 2…".
  final String? uploadLabel;

  /// The message being replied to: "Replying to Bima" above the field.
  final TikumQuote? replyTo;
  final VoidCallback? onCancelReply;

  static final _noText = ValueNotifier<TextEditingValue>(
    TextEditingValue.empty,
  );

  static const _pill = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(22)),
    borderSide: BorderSide.none,
  );

  Widget _readOnlyLine(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 42),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TikumIcon(TikumIcons.lock, size: 16, color: context.colors.inkMuted),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              readOnlyLabel,
              textAlign: TextAlign.center,
              style: TikumText.body13Medium.copyWith(
                color: context.colors.inkMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tray() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Row(
        spacing: 8,
        children: [
          // A thumb fades in once, when it first joins the tray; a batch
          // arrives one after another.
          for (var i = 0; i < attachments.length; i++)
            TikumStaggeredFadeIn(
              index: i,
              child: _TrayThumb(
                item: attachments[i],
                index: i,
                onRemove: onRemove == null ? null : () => onRemove!(i),
              ),
            ),
          if (preparing) const _PreparingTile(),
          if (onAddMore != null) _AddMoreTile(onTap: onAddMore!),
        ],
      ),
    );
  }

  Widget _editor(BuildContext context) {
    final colors = context.colors;
    final hint =
        uploadLabel ?? (attachments.isEmpty ? 'Message' : 'Add a caption');
    final quote = replyTo;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Like the tray, it grows open upwards from the input row.
        TikumAnimatedSize(
          duration: TikumMotion.of(context, TikumMotion.medium),
          curve: TikumMotion.enter,
          alignment: Alignment.bottomCenter,
          child: quote != null
              ? _ReplyBar(quote: quote, onCancel: onCancelReply)
              : const SizedBox(width: double.infinity),
        ),
        // The tray grows open upwards from the input row, so the field
        // doesn't jump (motion #26).
        TikumAnimatedSize(
          duration: TikumMotion.of(context, TikumMotion.medium),
          curve: TikumMotion.enter,
          alignment: Alignment.bottomCenter,
          child: attachments.isNotEmpty || preparing
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _tray(),
                )
              : const SizedBox(width: double.infinity),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _CircleButton(
              label: 'Attach photos or videos',
              icon: TikumIcons.image,
              iconSize: 20,
              fill: colors.surfaceMuted,
              iconColor: colors.ink,
              onTap: onAttach,
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  minLines: 1,
                  maxLines: 5,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  style: TikumText.body14.copyWith(color: colors.ink),
                  cursorColor: TikumColors.accent,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: hint,
                    hintStyle: TikumText.body14.copyWith(
                      color: colors.inkMuted,
                    ),
                    filled: true,
                    fillColor: colors.surfaceMuted,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    border: _pill,
                    enabledBorder: _pill,
                    focusedBorder: _pill,
                    disabledBorder: _pill,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 5),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller ?? _noText,
              builder: (context, value, _) {
                final canSend =
                    onSend != null &&
                    attachments.length <= maxAttachments &&
                    (value.text.trim().isNotEmpty || attachments.isNotEmpty);
                return _CircleButton(
                  label: 'Send',
                  icon: TikumIcons.send,
                  iconSize: 18,
                  fill: colors.ink,
                  iconColor: colors.onInk,
                  onTap: canSend ? onSend : null,
                );
              },
            ),
          ],
        ),
      ],
    );
  }

  /// The 2px upload bar. It stays in the tree and fades, so it leaves
  /// smoothly when the upload ends.
  Widget _progressBar(BuildContext context) {
    final uploading = uploadProgress != null;
    return IgnorePointer(
      child: ExcludeSemantics(
        excluding: !uploading,
        child: AnimatedOpacity(
          key: const ValueKey('composer-upload-progress'),
          opacity: uploading ? 1 : 0,
          duration: TikumMotion.fadeOf(context, TikumMotion.short),
          curve: uploading ? TikumMotion.enter : TikumMotion.exit,
          child: LinearProgressIndicator(
            value: uploadProgress ?? 1,
            minHeight: 2,
            color: TikumColors.accent,
            backgroundColor: const Color(0x00000000),
            semanticsLabel: 'Uploading',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _BottomInsets(
    builder: (context, systemBar, keyboard) =>
        _build(context, _bottomSpace(systemBar, keyboard)),
  );

  /// The space under the field: 28, or the system bar plus 12, with the
  /// keyboard closed. As the keyboard rises it takes that space until 10
  /// are left, the same as above the field, so the field holds still
  /// until the keyboard reaches it and then rides on it.
  static double _bottomSpace(double systemBar, double keyboard) {
    final rest = systemBar + 12 > 28 ? systemBar + 12 : 28.0;
    return rest - keyboard > 10 ? rest - keyboard : 10.0;
  }

  Widget _build(BuildContext context, double bottom) {
    final content = DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.colors.border)),
      ),
      // The 48px tap boxes add 3px around the 42px circles, so the editor
      // padding is 3px smaller than the Figma 10,16,28,16.
      child: Padding(
        padding: readOnly
            ? EdgeInsets.fromLTRB(16, 10, 16, bottom)
            : EdgeInsets.fromLTRB(13, 7, 13, bottom - 3),
        child: readOnly ? _readOnlyLine(context) : _editor(context),
      ),
    );

    return Material(
      color: context.colors.surface,
      child: readOnly
          ? content
          : Stack(
              children: [
                content,
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _progressBar(context),
                ),
              ],
            ),
    );
  }
}

/// The system bar under the app and the on-screen keyboard, in logical
/// pixels, for [builder]. A resizing Scaffold takes the keyboard out of
/// its body's MediaQuery and shrinks the system bar by it, so both are read
/// from the view, again on each metrics change.
class _BottomInsets extends StatefulWidget {
  const _BottomInsets({required this.builder});

  final Widget Function(BuildContext context, double systemBar, double keyboard)
  builder;

  @override
  State<_BottomInsets> createState() => _BottomInsetsState();
}

class _BottomInsetsState extends State<_BottomInsets>
    with WidgetsBindingObserver {
  var _systemBar = 0.0, _keyboard = 0.0;

  void _read() {
    final view = View.of(context);
    _systemBar = view.viewPadding.bottom / view.devicePixelRatio;
    _keyboard = view.viewInsets.bottom / view.devicePixelRatio;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _read();
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final before = (_systemBar, _keyboard);
    _read();
    if ((_systemBar, _keyboard) != before) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _systemBar, _keyboard);
}

/// 64x64 attachment preview with a remove button at the top-right.
class _TrayThumb extends StatelessWidget {
  const _TrayThumb({
    required this.item,
    required this.index,
    required this.onRemove,
  });

  final TikumMediaItem item;
  final int index;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final duration = item.durationLabel;
    final label = item.isVideo
        ? (duration == null
              ? 'Video ${index + 1}'
              : 'Video ${index + 1}, $duration')
        : 'Photo ${index + 1}';
    return SizedBox(
      width: 64,
      height: 64,
      child: Stack(
        children: [
          Semantics(
            label: label,
            image: true,
            excludeSemantics: true,
            child: TikumMediaThumb(
              imagePath: item.imagePath,
              bytes: item.bytes,
              isVideo: item.isVideo,
              durationLabel: item.durationLabel,
              width: 64,
              height: 64,
              radius: 10,
              showPlayIcon: false,
            ),
          ),
          if (onRemove != null)
            Positioned(
              top: 0,
              right: 0,
              child: Semantics(
                button: true,
                label: 'Remove item ${index + 1}',
                onTap: onRemove,
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onRemove,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Container(
                          width: 20,
                          height: 20,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: _black60,
                            shape: BoxShape.circle,
                          ),
                          child: const TikumIcon(
                            TikumIcons.x,
                            size: 12,
                            color: _white,
                          ),
                        ),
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
}

/// 64x64 tile with a spinner while a picked video is compressed.
class _PreparingTile extends StatelessWidget {
  const _PreparingTile();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Preparing video',
      child: Container(
        width: 64,
        height: 64,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.colors.surfaceMuted,
          borderRadius: BorderRadius.circular(10),
        ),
        child: const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: TikumColors.accent,
          ),
        ),
      ),
    );
  }
}

/// 64x64 "Add more" tile with a Border strong stroke and a plus icon.
class _AddMoreTile extends StatelessWidget {
  const _AddMoreTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(Radius.circular(10)),
      side: BorderSide(color: context.colors.borderStrong),
    );
    return Semantics(
      button: true,
      label: 'Add more',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: context.colors.surface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: const SizedBox(
            width: 64,
            height: 64,
            child: Center(child: TikumIcon(TikumIcons.plus, size: 20)),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Message request card
// ---------------------------------------------------------------------------

/// Message request: sender, first message, context line, then a perforation
/// and Block / Delete / Accept actions.
class TikumRequestCard extends StatelessWidget {
  const TikumRequestCard({
    super.key,
    required this.name,
    required this.initials,
    this.avatarColor,
    required this.attendedText,
    required this.time,
    required this.message,
    this.contextLine,
    this.onBlock,
    this.onDelete,
    this.onAccept,
  });

  final String name, initials, attendedText, time, message;
  final Color? avatarColor;
  final String? contextLine;
  final VoidCallback? onBlock, onDelete, onAccept;

  static const _messageRadius = BorderRadius.only(
    topLeft: Radius.circular(4),
    topRight: Radius.circular(14),
    bottomRight: Radius.circular(14),
    bottomLeft: Radius.circular(14),
  );

  @override
  Widget build(BuildContext context) {
    final muted13 = TikumText.body13.copyWith(color: context.colors.inkMuted);

    return Material(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Row(
                  children: [
                    TikumAvatar(initials, size: 44, color: avatarColor),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TikumText.title16,
                          ),
                          Text(attendedText, style: muted13),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(time, maxLines: 1, style: _mono11Muted(context)),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: context.colors.surfaceMuted,
                    borderRadius: _messageRadius,
                  ),
                  child: Text(message, style: TikumText.body14),
                ),
                if (contextLine != null)
                  Row(
                    children: [
                      TikumIcon(
                        TikumIcons.ticket,
                        size: 14,
                        color: context.colors.inkMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          contextLine!,
                          style: TikumText.body12.copyWith(
                            color: context.colors.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const TikumPerforation(),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 14, 14),
            // The buttons contain Flexible labels, so each one gets a bounded
            // width here (a Spacer would leave them unbounded).
            child: Row(
              children: [
                Flexible(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TikumTextButton(
                      label: 'Block',
                      tone: TikumTone.alert,
                      onPressed: onBlock,
                    ),
                  ),
                ),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Flexible(
                        child: TikumButton(
                          label: 'Delete',
                          variant: TikumButtonVariant.secondary,
                          size: TikumButtonSize.small,
                          expand: false,
                          onPressed: onDelete,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: TikumButton(
                          label: 'Accept',
                          size: TikumButtonSize.small,
                          expand: false,
                          onPressed: onAccept,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
