import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui'
    as ui
    show BoxHeightStyle, ImageFilter, Picture, PictureRecorder;

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        ContainerBoxParentData,
        ContainerRenderObjectMixin,
        CustomSemanticsAction,
        RenderBoxContainerDefaultsMixin,
        RenderObjectWithChildMixin,
        RenderParagraph,
        RenderProxyBox;
import 'package:flutter/services.dart'
    show LengthLimitingTextInputFormatter, SystemUiOverlayStyle;
import 'package:flutter_svg/flutter_svg.dart' show SvgAssetLoader, vg;
import 'package:material_ui/material_ui.dart';

import '../haptics.dart';
import '../links.dart';
import '../motion.dart';
import '../theme.dart';
import 'bars.dart' show tikumBarSize;
import 'buttons.dart';
import 'host_widgets.dart' show TikumMapPreview;
import 'icon.dart';
import 'image.dart';
import 'labels.dart';
import 'menu.dart';
import 'motion_widgets.dart';
import 'profile_widgets.dart' show TikumAnswerCallback, TikumAnswerSwitch;
import 'ticket.dart';

part 'chat_bubble.dart';
part 'chat_focus.dart';

/// Media overlays (outside the token palette on purpose).
const _white = Color(0xFFFFFFFF);
const _black = Color(0xFF000000);
const _black50 = Color(0x80000000);
const _black55 = Color(0x8C000000);
const _black60 = Color(0x99000000);

TextStyle _mono11Muted(BuildContext context) =>
    TikumText.mono11.copyWith(color: context.colors.inkMuted);

/// Secondary text on my (accent) bubble: the time, "Forwarded", an address.
/// As faint as it can be and still read (4.5:1) in every accent.
Color _mutedOnAccent(TikumPalette colors) =>
    colors.onAccent.withValues(alpha: 0.86);

/// The tint behind a quote in someone else's bubble.
Color _quoteTint(Brightness brightness) =>
    _black.withValues(alpha: brightness == Brightness.dark ? 0.22 : 0.05);

/// [color] (a person's avatar colour, made to carry light text) as the
/// colour of their name: the same hue, lighter in dark mode and darker in
/// light mode until it reads (4.5:1) on their bubble and in a quote there.
Color _nameColor(BuildContext context, Color color) {
  final brightness = Theme.of(context).brightness;
  final bubble = context.colors.surfaceMuted;
  final step = brightness == Brightness.dark ? 0.01 : -0.01;
  final grounds = [
    for (final c in [bubble, Color.alphaBlend(_quoteTint(brightness), bubble)])
      c.computeLuminance() + 0.05,
  ];
  bool reads(Color c) {
    final text = c.computeLuminance() + 0.05;
    return grounds.every(
      (ground) => math.max(text, ground) / math.min(text, ground) >= 4.5,
    );
  }

  var name = color;
  var hsl = HSLColor.fromColor(color);
  while (!reads(name) && hsl.lightness > 0 && hsl.lightness < 1) {
    hsl = hsl.withLightness((hsl.lightness + step).clamp(0, 1));
    name = hsl.toColor();
  }
  return name;
}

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
    this.height = 48,
    required this.child,
  });

  final String label;
  final VoidCallback? onTap;
  final double height;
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
          child: SizedBox(
            width: 48,
            height: height,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

/// The 48px round button beside the composer's field: the camera (Surface
/// muted) while there is nothing to send, Send (accent) once there is. The
/// camera turns out (−90°) as Send turns in from 90° (short, standard); a
/// crossfade under reduced motion. Without its callback it shows at 40%.
class _SendOrCamera extends StatelessWidget {
  const _SendOrCamera({
    required this.typing,
    required this.onSend,
    required this.onCamera,
    this.editing = false,
  });

  final bool typing;
  final VoidCallback? onSend, onCamera;

  /// Editing a message: a check that saves it ("Save edit").
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ready = typing || editing;
    final onTap = ready ? onSend : onCamera;
    final spin = TikumMotion.of(context, TikumMotion.short);
    final fade = TikumMotion.fadeOf(context, TikumMotion.short);
    Widget face(TikumIcons icon, Color color, bool shown, double away) =>
        AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: fade,
          curve: TikumMotion.standard,
          child: AnimatedRotation(
            turns: shown ? 0 : away,
            duration: spin,
            curve: TikumMotion.standard,
            child: AnimatedScale(
              scale: shown ? 1 : 0.5,
              duration: spin,
              curve: TikumMotion.standard,
              child: TikumIcon(icon, size: 20, color: color),
            ),
          ),
        );
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: editing ? 'Save edit' : (typing ? 'Send' : 'Camera'),
      onTap: onTap,
      excludeSemantics: true,
      child: Opacity(
        opacity: onTap != null ? 1 : 0.4,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: fade,
            curve: TikumMotion.standard,
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: ready ? colors.accent : colors.surfaceMuted,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                face(TikumIcons.camera, colors.ink, !ready, -0.25),
                face(
                  TikumIcons.send,
                  colors.onAccent,
                  typing && !editing,
                  0.25,
                ),
                if (editing) face(TikumIcons.check, colors.onAccent, true, 0),
              ],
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
/// dm: [initials] + [avatarColor] + [photoUrl]; session: [day] + [month] +
/// [categoryColor]; group: [groupColors].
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
    this.photoUrl,
    this.day = '',
    this.month = '',
    this.categoryColor = TikumColors.violet,
    this.groupColors,
    this.onTap,
    this.onLongPress,
    this.pinned = false,
    this.checked,
  });

  final TikumChatRowType type;
  final String title, time, preview;
  final int unreadCount;
  final String initials;
  final Color? avatarColor;
  final String? photoUrl;
  final String day, month;
  final Color categoryColor;

  /// Defaults to (accent, the palette's inkSubtle).
  final (Color, Color)? groupColors;
  final VoidCallback? onTap;

  /// The row's options (Inbox: pin and archive).
  final VoidCallback? onLongPress;

  /// Pinned on top of Messages: a pin before the time.
  final bool pinned;

  /// Non-null in a picker (Forward to): a check circle at the end, ticked
  /// when true.
  final bool? checked;

  static const _radius = BorderRadius.all(Radius.circular(14));

  Widget _texts(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: TikumSpace.xs,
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
            if (pinned) ...[
              const SizedBox(width: 8),
              TikumIcon(
                TikumIcons.pushpin,
                size: 14,
                color: context.colors.inkMuted,
              ),
            ],
            if (time.isNotEmpty) ...[
              SizedBox(width: pinned ? 4 : 8),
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
    Widget content;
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
              TikumAvatar(
                initials,
                size: 44,
                color: avatarColor,
                photoUrl: photoUrl,
              )
            else
              TikumGroupAvatar(
                colors:
                    groupColors ??
                    (TikumColors.violet, context.colors.inkSubtle),
              ),
            const SizedBox(width: 12),
            Expanded(child: _texts(context)),
          ],
        ),
      );
    }
    final tick = checked;
    if (tick != null) {
      final colors = context.colors;
      content = Row(
        children: [
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: content,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tick ? colors.ink : colors.surface,
                border: tick
                    ? null
                    : Border.all(color: colors.border, width: 1.5),
              ),
              child: tick
                  ? TikumIcon(TikumIcons.check, size: 16, color: colors.onInk)
                  : null,
            ),
          ),
        ],
      );
    }

    final label = StringBuffer('$title. $preview');
    if (time.isNotEmpty) label.write('. $time');
    if (unreadCount > 0) label.write('. $unreadCount unread');
    if (pinned) label.write('. Pinned');

    return Semantics(
      button: onTap != null,
      checked: checked,
      label: label.toString(),
      onTap: onTap,
      onLongPress: onLongPress,
      onLongPressHint: onLongPress == null ? null : 'Chat options',
      excludeSemantics: true,
      child: Material(
        color: context.colors.surface,
        borderRadius: _radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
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
// Location card
// ---------------------------------------------------------------------------

/// A shared location inside a bubble (chats.md § Share a location): a still
/// map with the pin, then the name and the address. [onTap] opens the point
/// in Google Maps. [onAccent] for my (Accent) bubbles.
class TikumLocationCard extends StatelessWidget {
  const TikumLocationCard({
    super.key,
    required this.lat,
    required this.lng,
    this.name,
    this.address,
    this.onAccent = false,
    this.onTap,
  });

  final double lat, lng;
  final String? name, address;
  final bool onAccent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ink = onAccent ? context.colors.onAccent : context.colors.ink;
    final muted = onAccent
        ? _mutedOnAccent(context.colors)
        : context.colors.inkMuted;
    final title = name?.trim() ?? '';
    final place = address?.trim() ?? '';
    return Semantics(
      button: onTap != null,
      label: [
        'Location',
        if (title.isNotEmpty) title,
        if (place.isNotEmpty) place,
      ].join(', '),
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 240,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TikumMapPreview(
                center: (lat: lat, lng: lng),
                height: 140,
                showMovePin: false,
              ),
              if (title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 5, 0),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TikumText.body14.copyWith(
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ),
              if (place.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(6, title.isEmpty ? 6 : 1, 5, 0),
                  child: Text(
                    place,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TikumText.body12.copyWith(color: muted),
                  ),
                ),
            ],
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

  /// What every thumb decodes its photo for, whatever its own size: the
  /// largest one's area. The bubble, the media grid and the viewer's first
  /// frame then share one copy.
  static const decodeSize = Size(232, 180);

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
              null => tikumImage(
                imagePath,
                fit: BoxFit.cover,
                decodeSize: decodeSize,
              ),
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
// Chat message: see chat_bubble.dart; long-press focus view: chat_focus.dart
// ---------------------------------------------------------------------------

/// The quoted message above the composer's field: the name in its colour
/// ("You" or a first name), one line of the text, and a close button.
/// [compact] has the name and the text on one line.
class _ReplyBar extends StatelessWidget {
  const _ReplyBar({required this.quote, required this.compact, this.onCancel});

  final TikumQuote quote;
  final bool compact;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = TikumText.body12.copyWith(fontSize: 12.5);
    return Padding(
      padding: EdgeInsets.fromLTRB(2, 0, 2, compact ? 4 : 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceMuted,
          borderRadius: const BorderRadius.all(Radius.circular(12)),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 40 : 52),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  container: true,
                  label: 'Replying to ${quote.name}: ${quote.text}',
                  excludeSemantics: true,
                  child: _QuoteLines(
                    compact: compact,
                    padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                    title: quote.name,
                    titleStyle: style.copyWith(
                      fontWeight: FontWeight.w600,
                      color: _nameColor(context, quote.color ?? colors.accent),
                    ),
                    text: quote.text,
                    textStyle: style.copyWith(color: colors.inkMuted),
                  ),
                ),
              ),
              _IconTap(
                label: 'Cancel reply',
                height: compact ? 40 : 48,
                onTap: onCancel,
                child: TikumIcon(TikumIcons.x, size: 16, color: colors.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The message being edited, above the composer's field: "Edit message",
/// one line of its text as sent, and a close button. [compact] has both on
/// one line.
class _EditBar extends StatelessWidget {
  const _EditBar({required this.text, required this.compact, this.onCancel});

  final String text;
  final bool compact;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = TikumText.body12.copyWith(fontSize: 12.5);
    return Padding(
      padding: EdgeInsets.fromLTRB(2, 0, 2, compact ? 4 : 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceMuted,
          borderRadius: const BorderRadius.all(Radius.circular(12)),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 40 : 52),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: TikumIcon(
                  TikumIcons.pencil,
                  size: 16,
                  color: colors.accent,
                ),
              ),
              Expanded(
                child: Semantics(
                  container: true,
                  label: 'Edit message: $text',
                  excludeSemantics: true,
                  child: _QuoteLines(
                    compact: compact,
                    padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                    title: 'Edit message',
                    titleStyle: style.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colors.accent,
                    ),
                    text: text,
                    textStyle: style.copyWith(color: colors.inkMuted),
                  ),
                ),
              ),
              _IconTap(
                label: 'Cancel edit',
                height: compact ? 40 : 48,
                onTap: onCancel,
                child: TikumIcon(TikumIcons.x, size: 16, color: colors.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The texts of [_ReplyBar] and [_EditBar]: [title] above [text], or before
/// it when [compact].
class _QuoteLines extends StatelessWidget {
  const _QuoteLines({
    required this.compact,
    required this.padding,
    required this.title,
    required this.titleStyle,
    required this.text,
    required this.textStyle,
  });

  final bool compact;
  final EdgeInsets padding;
  final String title, text;
  final TextStyle titleStyle, textStyle;

  @override
  Widget build(BuildContext context) {
    final first = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: titleStyle,
    );
    final second = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: textStyle,
    );
    return Padding(
      padding: compact ? padding.copyWith(top: 0, bottom: 0) : padding,
      child: compact
          ? Row(
              spacing: TikumSpace.sm,
              children: [
                Flexible(child: first),
                Expanded(flex: 3, child: second),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [first, second],
            ),
    );
  }
}

/// [text] in [style], with each web address in it ([findLinks]) underlined
/// and passed to [onTap] when tapped, and each of [mentions]' "@Name" in
/// [mentionColor], semibold, opening that member when tapped. A long press
/// still reaches the bubble (the message sheet). Without [onTap] and
/// [mentions] it's plain text.
class TikumLinkText extends StatefulWidget {
  const TikumLinkText(
    this.text, {
    super.key,
    required this.style,
    this.onTap,
    this.linkColor,
    this.mentions = const [],
    this.mentionColor,
  });

  final String text;
  final TextStyle style;
  final ValueChanged<Uri>? onTap;

  /// The addresses' colour; null = the text's.
  final Color? linkColor;
  final List<TikumMention> mentions;

  /// The mentions' colour; null = the text's.
  final Color? mentionColor;

  @override
  State<TikumLinkText> createState() => _TikumLinkTextState();
}

/// A tappable part of a [TikumLinkText]: an address, or a mention (the
/// index of its [TikumMention]).
typedef _TextPart = ({int start, int end, Uri? uri, int mention});

class _TikumLinkTextState extends State<TikumLinkText> {
  TextStyle get _linkStyle => TextStyle(
    decoration: TextDecoration.underline,
    color: widget.linkColor,
    decorationColor: widget.linkColor,
  );

  TextStyle get _mentionStyle =>
      TextStyle(color: widget.mentionColor, fontWeight: FontWeight.w600);

  /// A name goes on after "@Bima" in "@Bimasakti": not a mention of Bima.
  static final _nameChar = RegExp(r'[A-Za-z0-9_]');

  final _recognizers = <TapGestureRecognizer>[];

  /// Null: no address (or no [TikumLinkText.onTap]) and no mention in the
  /// text.
  List<InlineSpan>? _spans;

  /// Where the tappable parts are in the text.
  List<TextRange> _links = const [];

  /// What decides the parts besides the text: the mentions' names.
  static String _mentionKey(List<TikumMention> mentions) =>
      [for (final m in mentions) m.names.join('\u0001')].join('\u0002');

  @override
  void initState() {
    super.initState();
    _split();
  }

  @override
  void didUpdateWidget(TikumLinkText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.linkColor != widget.linkColor ||
        oldWidget.mentionColor != widget.mentionColor ||
        _mentionKey(oldWidget.mentions) != _mentionKey(widget.mentions) ||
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
    final parts = <_TextPart>[
      for (final link in links)
        (start: link.start, end: link.end, uri: link.uri, mention: -1),
    ];
    bool free(int start, int end) =>
        parts.every((p) => end <= p.start || start >= p.end);
    // Addresses first; then the mentions' names, the longest first across
    // all mentions, where the text isn't taken yet: "@Muhammad Rizki" goes
    // to Rizki even when another mentioned Muhammad comes first.
    final names = [
      for (var i = 0; i < widget.mentions.length; i++)
        for (final n in widget.mentions[i].names)
          if (n.trim().isNotEmpty) (name: n.trim(), mention: i),
    ]..sort((a, b) => b.name.length.compareTo(a.name.length));
    for (final (:name, :mention) in names) {
      final needle = '@$name';
      var from = 0;
      while (from < text.length) {
        final at = text.indexOf(needle, from);
        if (at < 0) break;
        final end = at + needle.length;
        from = end;
        if (end < text.length && _nameChar.hasMatch(text[end])) continue;
        if (!free(at, end)) continue;
        parts.add((start: at, end: end, uri: null, mention: mention));
      }
    }
    if (parts.isEmpty) {
      _spans = null;
      _links = const [];
      return;
    }
    parts.sort((a, b) => a.start.compareTo(b.start));
    final spans = <InlineSpan>[];
    var at = 0;
    for (final part in parts) {
      if (part.start > at) {
        spans.add(TextSpan(text: text.substring(at, part.start)));
      }
      final uri = part.uri;
      final mention = part.mention;
      final recognizer = TapGestureRecognizer()
        ..onTap = uri != null
            ? () => widget.onTap?.call(uri)
            : () {
                // The latest widget's callback: the names are the same.
                final mentions = widget.mentions;
                if (mention < mentions.length) mentions[mention].onTap?.call();
              };
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: text.substring(part.start, part.end),
          style: uri != null ? _linkStyle : _mentionStyle,
          recognizer: recognizer,
        ),
      );
      at = part.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    _spans = spans;
    _links = [
      for (final part in parts) TextRange(start: part.start, end: part.end),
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

/// Chat app bar. Includes top safe-area padding, and grows with large text
/// ([tikumBarSize]). [avatar] e.g. TikumAvatar
/// size 36 or TikumGroupAvatar size 36. [media] = viewer variant: black
/// background, no avatar, no bottom line, download + more actions.
/// onBack default = Navigator.maybePop.
class TikumChatHeader extends StatelessWidget implements PreferredSizeWidget {
  const TikumChatHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.sessionWhen,
    this.avatar,
    this.onBack,
    this.onMore,
    this.media = false,
    this.onDownload,
    this.onTitleTap,
    this.titleTapLabel,
    this.showMore = true,
    this.subtitleActive = false,
  });

  final String title;
  final String? subtitle;

  /// Always visible alongside a session's changing status.
  final String? sessionWhen;

  /// Draws [subtitle] in the accent text colour: "typing…", "online".
  final bool subtitleActive;
  final Widget? avatar;
  final VoidCallback? onBack, onDownload;

  /// The rows of the ⋯ menu, which grows out of its button.
  final List<TikumMenuAction> Function()? onMore;
  final bool media;

  /// The avatar and title as one tap target, e.g. the other person's
  /// profile; [titleTapLabel] says where it goes ("View profile").
  final VoidCallback? onTitleTap;
  final String? titleTapLabel;

  /// False on pages without options (Message info).
  final bool showMore;

  /// The header's height at normal text; larger text makes it taller.
  static const double height = 62;

  @override
  Size get preferredSize => tikumBarSize(height);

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

  Widget _status(BuildContext context) => AnimatedSwitcher(
    duration: TikumMotion.fadeOf(context, TikumMotion.short),
    reverseDuration: TikumMotion.exitOf(context, TikumMotion.short),
    switchInCurve: TikumMotion.fade,
    switchOutCurve: TikumMotion.fadeAway,
    layoutBuilder: (current, previous) => Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [...previous, ?current],
    ),
    child: Semantics(
      key: ValueKey(subtitle),
      // "typing…" and "online" are announced as they change.
      liveRegion: subtitleActive,
      child: Text(
        subtitle!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TikumText.body12.copyWith(
          color: subtitleActive
              ? context.colors.accent
              : context.colors.inkMuted,
        ),
      ),
    ),
  );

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
              if (sessionWhen case final dateTime?)
                Row(
                  children: [
                    Flexible(
                      flex: 3,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          dateTime,
                          style: TikumText.body12.copyWith(
                            color: context.colors.inkMuted,
                          ),
                        ),
                      ),
                    ),
                    if (subtitle != null) ...[
                      Text(
                        ' · ',
                        style: TikumText.body12.copyWith(
                          color: context.colors.inkMuted,
                        ),
                      ),
                      Flexible(flex: 2, child: _status(context)),
                    ],
                  ],
                )
              else if (subtitle != null)
                _status(context),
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
      color: media ? _black : context.colors.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: media
              ? null
              : Border(bottom: BorderSide(color: context.colors.border)),
        ),
        child: SafeArea(
          bottom: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: height),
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
                  if (showMore)
                    TikumMenuButton(
                      icon: TikumIcons.more,
                      label: 'More options',
                      actions: onMore,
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
// Pinned message
// ---------------------------------------------------------------------------

/// The room's pinned message above the chat's messages: a full-width
/// Surface bar with a pin, the sender's [name] in accent text and one line
/// of [text]. Tapping it ([onTap]) shows the message; [onUnpin] adds an
/// Unpin button at the end.
class TikumPinnedMessage extends StatelessWidget {
  const TikumPinnedMessage({
    super.key,
    required this.name,
    required this.text,
    this.onTap,
    this.onUnpin,
  });

  /// The sender's first name.
  final String name;

  /// The message on one line ("Photo" for a photo without a caption).
  final String text;
  final VoidCallback? onTap, onUnpin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final unpin = onUnpin;
    return Material(
      color: colors.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: onTap != null,
                label: 'Pinned message from $name: $text',
                onTap: onTap,
                excludeSemantics: true,
                child: InkWell(
                  onTap: onTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        TikumSpace.page,
                        TikumSpace.sm,
                        unpin == null ? TikumSpace.page : TikumSpace.xs,
                        TikumSpace.sm,
                      ),
                      child: Row(
                        children: [
                          TikumIcon(
                            TikumIcons.pushpin,
                            size: 16,
                            color: colors.inkMuted,
                          ),
                          const SizedBox(width: 10),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 140),
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TikumText.body13.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colors.accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TikumText.body13.copyWith(
                                color: colors.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (unpin != null)
              _IconTap(
                label: 'Unpin message',
                onTap: unpin,
                child: TikumIcon(
                  TikumIcons.x,
                  size: 16,
                  color: colors.inkMuted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Composer
// ---------------------------------------------------------------------------

/// Message composer. Includes bottom safe-area padding, which gives way to
/// the keyboard (10 above and below the field while it's open). The field
/// is a pill with the attach button inside; the round button beside it is
/// the camera ([onCamera]) while the field is empty and Send once the
/// [controller] has text or [attachments] is not empty (Send is enabled
/// with at most [maxAttachments] items). [readOnly] shows the lock line
/// instead.
class TikumComposer extends StatelessWidget {
  const TikumComposer({
    super.key,
    this.controller,
    this.focusNode,
    this.onSend,
    this.onAttach,
    this.onCamera,
    this.attachments = const [],
    this.onRemove,
    this.onAddMore,
    this.maxAttachments = 10,
    this.preparing = false,
    this.readOnly = false,
    this.readOnlyLabel = "You can't send messages here",
    this.onReadOnlyTap,
    this.uploadProgress,
    this.uploadLabel,
    this.replyTo,
    this.onCancelReply,
    this.editing,
    this.onCancelEdit,
    this.editCanBeEmpty = false,
    this.compact = false,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final VoidCallback? onSend, onAttach, onAddMore;

  /// The round button while there is nothing to send: take a photo or a
  /// video.
  final VoidCallback? onCamera;
  final List<TikumMediaItem> attachments;
  final ValueChanged<int>? onRemove;
  final int maxAttachments;

  /// A picked video is being compressed: the tray shows a spinner tile.
  final bool preparing;
  final bool readOnly;
  final String readOnlyLabel;

  /// Makes the [readOnly] line a full-width button with a ban icon, e.g.
  /// "You blocked Bima. Tap to unblock."
  final VoidCallback? onReadOnlyTap;

  /// Null when nothing is uploading; else the uploaded fraction (0–1),
  /// shown as a 2px bar along the top. Send stays free: the chat's outbox
  /// queues the next message.
  final double? uploadProgress;

  /// The field's hint while uploading, e.g. "Uploading 1 of 2…".
  final String? uploadLabel;

  /// The message being replied to: its sender and text above the field.
  final TikumQuote? replyTo;
  final VoidCallback? onCancelReply;

  /// The text of the message being edited, as sent: the edit bar above the
  /// field, and Send turns into a check that saves it ("Save edit").
  /// Editing and [replyTo] don't go together.
  final String? editing;
  final VoidCallback? onCancelEdit;

  /// Editing a caption: Save stays enabled with an empty field (the API
  /// then removes the caption). Otherwise an empty field disables it.
  final bool editCanBeEmpty;

  /// The reply or edit bar on one line and close to the field, for a phone
  /// in landscape with the keyboard up.
  final bool compact;

  static final _noText = ValueNotifier<TextEditingValue>(
    TextEditingValue.empty,
  );

  Widget _readOnlyLine(BuildContext context) {
    final tap = onReadOnlyTap;
    final color = tap == null ? context.colors.inkMuted : context.colors.accent;
    final line = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 42),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TikumIcon(
            tap == null ? TikumIcons.lock : TikumIcons.ban,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              readOnlyLabel,
              textAlign: TextAlign.center,
              style: TikumText.body13Medium.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
    if (tap == null) return line;
    return Semantics(
      button: true,
      label: readOnlyLabel,
      onTap: tap,
      excludeSemantics: true,
      child: InkWell(
        onTap: tap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(width: double.infinity, child: line),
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
    final edit = editing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Like the tray, it grows open upwards from the input row.
        TikumAnimatedSize(
          duration: TikumMotion.of(context, TikumMotion.medium),
          curve: TikumMotion.enter,
          alignment: Alignment.bottomCenter,
          child: edit != null
              ? _EditBar(text: edit, compact: compact, onCancel: onCancelEdit)
              : quote != null
              ? _ReplyBar(
                  quote: quote,
                  compact: compact,
                  onCancel: onCancelReply,
                )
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
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceMuted,
                  borderRadius: const BorderRadius.all(Radius.circular(24)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        minLines: 1,
                        maxLines: 5,
                        // A message (or an edit, or a caption) holds up to
                        // 4000 characters (chats.md § POST
                        // /chats/{id}/messages): longer would only fail.
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(4000),
                        ],
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        textAlignVertical: TextAlignVertical.center,
                        style: TikumText.body14.copyWith(color: colors.ink),
                        cursorColor: colors.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: hint,
                          hintStyle: TikumText.body14.copyWith(
                            color: colors.inkMuted,
                          ),
                          constraints: const BoxConstraints(minHeight: 48),
                          contentPadding: const EdgeInsets.fromLTRB(
                            16,
                            14,
                            4,
                            14,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                        ),
                      ),
                    ),
                    Opacity(
                      opacity: onAttach == null ? 0.4 : 1,
                      child: _IconTap(
                        label: 'Attach photos, videos or a location',
                        onTap: onAttach,
                        child: TikumIcon(
                          TikumIcons.image,
                          size: 20,
                          color: colors.inkMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller ?? _noText,
              builder: (context, value, _) {
                final hasText = value.text.trim().isNotEmpty;
                final typing = hasText || attachments.isNotEmpty;
                final canSend =
                    onSend != null &&
                    attachments.length <= maxAttachments &&
                    (edit == null || hasText || editCanBeEmpty);
                return _SendOrCamera(
                  typing: typing,
                  editing: edit != null,
                  onSend: canSend ? onSend : null,
                  onCamera: onCamera,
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
            color: context.colors.accent,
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

  /// The keyboard first takes up the resting gutter, then lifts the field
  /// with the same gap above and below it.
  static double _bottomSpace(double systemBar, double keyboard) => math.max(
    TikumInsets.bottomGutterFor(systemBar) - keyboard,
    TikumSpace.md,
  );

  Widget _build(BuildContext context, double bottom) {
    final content = DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.colors.border)),
      ),
      child: Padding(
        padding: TikumInsets.horizontal.copyWith(
          top: compact ? TikumSpace.xs : TikumSpace.md,
          bottom: bottom,
        ),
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
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: context.colors.accent,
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
    this.photoUrl,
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
  final String? photoUrl;
  final String? contextLine;
  final VoidCallback? onBlock;

  /// Return a `Future<bool>`: the button works until it answers, and the
  /// card says "Deleted" or "Accepted" ([TikumAnswerSwitch]).
  final TikumAnswerCallback? onDelete, onAccept;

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
              spacing: TikumSpace.sm,
              children: [
                Row(
                  children: [
                    TikumAvatar(
                      initials,
                      size: 44,
                      color: avatarColor,
                      photoUrl: photoUrl,
                    ),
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
            child: TikumAnswerSwitch(
              answers: const ['Deleted', 'Accepted'],
              buttons: (context, busy, press) => Row(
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
                            variant: TikumButtonVariant.secondaryDestructive,
                            size: TikumButtonSize.small,
                            expand: false,
                            busy: busy == 0,
                            onPressed: press(0, onDelete),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: TikumButton(
                            label: 'Accept',
                            size: TikumButtonSize.small,
                            expand: false,
                            busy: busy == 1,
                            onPressed: press(1, onAccept),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
