import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tikum/core/providers.dart' show textScaleProvider;
import 'package:tikum/core/theme.dart';
import 'package:tikum/core/widgets/bars.dart';
import 'package:tikum/core/widgets/buttons.dart';
import 'package:tikum/core/widgets/chat_widgets.dart';
import 'package:tikum/core/widgets/feedback.dart';
import 'package:tikum/core/widgets/icon.dart';
import 'package:tikum/core/widgets/inputs.dart';
import 'package:tikum/core/widgets/labels.dart';
import 'package:tikum/core/widgets/profile_widgets.dart';
import 'package:tikum/core/widgets/rows.dart';
import 'package:tikum/core/widgets/ticket.dart';
import 'package:tikum/main.dart' show TikumTextScale;

import 'test_app.dart';

// U1: Settings > Text size goes up to Extra large (1.3x), on top of the
// phone's own font size (TikumTextScale multiplies them). These pump what
// is most likely to clip, 360 px wide (a small phone), at 1.3x and at 2x
// (Extra large on a phone set to about 1.5x), and check that nothing
// overflows and no text is cut off.

const _scales = [1.3, 2.0];

/// The app's own fonts: the test font is much wider than they are.
Future<void> _loadFonts() async {
  const fonts = {
    'Plus Jakarta Sans': 'PlusJakartaSans',
    'Barlow Condensed': 'BarlowCondensed',
    'Roboto Mono': 'RobotoMono',
  };
  final files = Directory('assets/fonts').listSync().whereType<File>();
  for (final MapEntry(key: family, value: name) in fonts.entries) {
    final loader = FontLoader(family);
    for (final file in files.where((f) => f.path.contains('$name-'))) {
      loader.addFont(file.readAsBytes().then((b) => b.buffer.asByteData()));
    }
    await loader.load();
  }
}

/// A 360 x 780 px phone.
void _smallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Pumps [home] on a small phone with Settings > Text size at [scale], the
/// way the app applies it ([TikumTextScale], dialogs included).
Future<void> _pumpScaled(WidgetTester tester, double scale, Widget home) async {
  _smallPhone(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [textScaleProvider.overrideWithValue(scale)],
      child: MaterialApp(
        theme: tikumTheme(),
        builder: (context, child) => TikumTextScale(child: child!),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// [children] down a scrolling page.
Widget _page(List<Widget> children) => Scaffold(
  body: SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: children,
    ),
  ),
);

/// Texts laid out shorter than their lines need: cut off at the bottom.
List<String> _cutOff(WidgetTester tester) => [
  for (final p in tester.allRenderObjects.whereType<RenderParagraph>())
    if (p.hasSize &&
        p.size.width > 0 &&
        p.getMinIntrinsicHeight(p.size.width) > p.size.height + 0.5)
      p.text.toPlainText(),
];

/// Texts under [within] that lost words to an ellipsis or a cut line.
List<String> _shortened(WidgetTester tester, Finder within) => [
  for (final p in tester.renderObjectList<RenderParagraph>(
    find.descendant(of: within, matching: find.byType(RichText)),
  ))
    if (p.didExceedMaxLines) p.text.toPlainText(),
];

/// Texts under [within] with a word broken over two lines.
List<String> _brokenWords(WidgetTester tester, Finder within) => [
  for (final p in tester.renderObjectList<RenderParagraph>(
    find.descendant(of: within, matching: find.byType(RichText)),
  ))
    if (p.getMinIntrinsicWidth(double.infinity) > p.size.width + 0.5)
      p.text.toPlainText(),
];

/// Nothing overflowed (a RenderFlex overflow is reported as an exception)
/// and no text is cut off.
void _expectFits(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  expect(_cutOff(tester), isEmpty);
}

/// The action bars the app shows, with their real labels.
final _actionBars = <String, TikumActionBar>{
  'Request to join': TikumActionBar(
    primaryLabel: 'Request to join',
    onPrimary: () {},
  ),
  'View chat': TikumActionBar(primaryLabel: 'View chat', onPrimary: () {}),
  'Find other sessions': TikumActionBar(
    primaryLabel: 'Find other sessions',
    onPrimary: () {},
  ),
  "You can't join this session anymore": const TikumActionBar(
    primaryLabel: "You can't join this session anymore",
    onPrimary: null,
  ),
  'Chat | Manage': TikumActionBar(
    secondaryLabel: 'Chat',
    onSecondary: () {},
    primaryLabel: 'Manage',
    onPrimary: () {},
  ),
  'Chat | Contact host': TikumActionBar(
    secondaryLabel: 'Chat',
    onSecondary: () {},
    primaryLabel: 'Contact host',
    onPrimary: () {},
  ),
  'Contact host | Chat': TikumActionBar(
    secondaryLabel: 'Contact host',
    onSecondary: () {},
    primaryLabel: 'Chat',
    onPrimary: () {},
  ),
  'Leave | Chat': TikumActionBar(
    secondaryLabel: 'Leave',
    secondaryTone: TikumTone.alert,
    secondaryFlex: 5,
    primaryFlex: 8,
    onSecondary: () {},
    primaryLabel: 'Chat',
    onPrimary: () {},
  ),
  'Decline | Accept & join': TikumActionBar(
    secondaryLabel: 'Decline',
    secondaryTone: TikumTone.alert,
    onSecondary: () {},
    primaryLabel: 'Accept & join',
    onPrimary: () {},
  ),
  'Cancel | Send report': TikumActionBar(
    secondaryLabel: 'Cancel',
    onSecondary: () {},
    primaryLabel: 'Send report',
    onPrimary: () {},
  ),
  'Chat | Host again': TikumActionBar(
    secondaryLabel: 'Chat',
    onSecondary: () {},
    primaryLabel: 'Host again',
    onPrimary: () {},
  ),
  'Forward: Send': TikumActionBar(
    leading: Text(
      'Pick up to 5 chats',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TikumText.body13,
    ),
    secondaryFlex: 2,
    primaryLabel: 'Send',
    onPrimary: () {},
  ),
};

const _cover = 'assets/images/sessions/board-game-night.jpg';

List<Widget> _tickets() => [
  TikumHeroTicket(
    categoryName: 'Creative & Learning',
    categoryColor: TikumColors.category('creative_learning'),
    whenLabel: 'Happening now, until 21:00',
    title: 'Board Game Night at Kopi Ruang',
    imagePath: _cover,
    locationLine: 'Kopi Ruang, Pondok Aren',
    distance: '2.4 km away',
    feeLabel: 'Rp50k–100k',
    filled: 12,
    max: 12,
    hostLabel: 'Hosted by Raka Pratama',
    actionLabel: 'Open chat',
    onAction: () {},
  ),
  TikumSessionTicket(
    categoryName: 'Automotive',
    categoryColor: TikumColors.category('automotive'),
    whenLabel: 'Sat 15 Nov, 06:00',
    title: 'Sunday Morning Ride to Puncak',
    imagePath: _cover,
    tags: const [('Friends only', TikumTagStyle.outline)],
    infoRows: const [
      TikumInfoRow(
        icon: TikumIcons.pin,
        title: 'Lapangan Basket Sektor 9, Pondok Aren',
        detail: 'Jl. Sektor 9 Raya, South Tangerang',
      ),
    ],
    filled: 3,
    max: 10,
    slotCaption: const ['3 of 10 spots taken', 'min 4'],
  ),
  for (final status in TikumListStatus.values)
    TikumSessionListRow(
      status: status,
      timeLabel: '19:00',
      untilLabel: 'to 21:00',
      title: 'Padel for Beginners',
      isHost: status == TikumListStatus.upcoming,
      locationLine: 'Senayan Padel, Tanah Abang',
      distance: '12.5 km',
      category: 'Sports',
      filled: 7,
      max: 12,
      reservedLabel: '2 reserved',
      feeLabel: 'Rp50k–100k',
      note: switch (status) {
        TikumListStatus.cancelled => 'Cancelled by host',
        TikumListStatus.rescheduled => 'Moved to a new session',
        _ => null,
      },
      imagePath: _cover,
      categoryColor: TikumColors.category('sports'),
    ),
];

List<Widget> _sessionCards() => [
  for (final width in [null, 156.0])
    TikumSessionCard(
      categoryName: 'Food & Drinks',
      categoryColor: TikumColors.category('food_drinks'),
      whenLabel: 'Sun 16 Nov, 17:00',
      title: 'Coffee Cupping for Beginners',
      imagePath: _cover,
      venue: 'Seduh Lab',
      area: 'Kebayoran Lama',
      distance: '8.1 km',
      feeLabel: 'Rp50k–100k',
      filled: 4,
      max: 8,
      hostLabel: 'Hosted by Sari Wulandari',
      width: width,
    ),
  TikumActionCard(
    categoryName: 'Sports',
    categoryColor: TikumColors.category('sports'),
    whenLabel: '15 Nov, 14:00',
    title: 'Futsal Sabtu Pagi',
    time: '2h',
    unread: true,
    message: 'Raka invited you to join.',
    locationLine: 'Lapangan Basket Sektor 9, Pondok Aren',
    distance: '2.4 km',
    feeLabel: 'Rp25k',
    filled: 8,
    max: 10,
    minLabel: 'min 6',
    note: 'Join by Fri 14 Nov, 22:00',
    secondaryLabel: 'Decline',
    onSecondary: () {},
    primaryLabel: 'Accept & join',
    onPrimary: () {},
  ),
];

/// The other profile's stat cards, as other_profile_screen lays them out.
Widget _statRow() => Row(
  spacing: TikumSpace.md,
  children: [
    Expanded(
      child: TikumStat(
        value: '18 of 18',
        label: 'attended',
        card: true,
        onTap: () {},
      ),
    ),
    Expanded(
      child: TikumStat(value: '12', label: 'hosted', card: true, onTap: () {}),
    ),
    const Expanded(
      child: TikumStat(
        value: '148',
        label: 'friends',
        card: true,
        locked: true,
      ),
    ),
  ],
);

List<Widget> _chips() => [
  Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      TikumChip(label: 'Nearby', selected: true, onTap: () {}),
      TikumChip(
        label: 'Food & Drinks',
        selected: true,
        style: TikumChipStyle.category,
        categorySlug: 'food_drinks',
        onTap: () {},
      ),
      TikumChip(
        label: 'This weekend',
        selected: false,
        icon: TikumIcons.calendar,
        trailingIcon: TikumIcons.caretDown,
        onTap: () {},
      ),
      TikumChip(
        label: 'Free',
        selected: false,
        size: TikumChipSize.small,
        onTap: () {},
      ),
      const TikumTag('Creative & Learning', style: TikumTagStyle.category),
      const TikumTag('Host', style: TikumTagStyle.accent),
      const TikumTag('Friends only', style: TikumTagStyle.outline),
      const TikumBadge(128),
      TikumReactionChip(
        reactions: const [
          TikumReactionCount('👍', 3),
          TikumReactionCount('😂', 2),
        ],
        onTap: () {},
      ),
    ],
  ),
];

void main() {
  setUpAll(_loadFonts);

  for (final scale in _scales) {
    group('text ${scale}x, 360 px wide', () {
      for (final MapEntry(key: name, value: bar) in _actionBars.entries) {
        testWidgets('action bar $name fits, labels whole', (tester) async {
          await _pumpScaled(
            tester,
            scale,
            Scaffold(body: const SizedBox.expand(), bottomNavigationBar: bar),
          );
          _expectFits(tester);
          expect(_shortened(tester, find.byType(TikumActionBar)), isEmpty);
        });
      }

      testWidgets('ticket cards fit', (tester) async {
        await _pumpScaled(tester, scale, _page(_tickets()));
        _expectFits(tester);
        // Prices shrink to fit rather than lose digits.
        expect(
          _shortened(tester, find.byType(Scaffold)),
          isNot(contains('Rp50k–100k')),
        );
      });

      testWidgets('session cards fit', (tester) async {
        await _pumpScaled(tester, scale, _page(_sessionCards()));
        _expectFits(tester);
        expect(
          _shortened(tester, find.byType(Scaffold)),
          isNot(anyOf(contains('Rp50k–100k'), contains('Rp25k'))),
        );
      });

      testWidgets('profile stat row fits', (tester) async {
        await _pumpScaled(tester, scale, _page([_statRow()]));
        _expectFits(tester);
      });

      testWidgets('chips, tags, badges and reactions fit', (tester) async {
        await _pumpScaled(tester, scale, _page(_chips()));
        _expectFits(tester);
        expect(_shortened(tester, find.byType(Scaffold)), isEmpty);
      });

      testWidgets('tab bar fits, labels whole', (tester) async {
        await _pumpScaled(
          tester,
          scale,
          Scaffold(
            body: const SizedBox.expand(),
            bottomNavigationBar: TikumTabBar(
              currentIndex: 1,
              onTap: (_) {},
              homeCount: 3,
              socialCount: 128,
            ),
          ),
        );
        _expectFits(tester);
        for (final label in ['Home', 'Discover', 'Create', 'Social']) {
          final text = tester.renderObject<RenderParagraph>(find.text(label));
          expect(
            text.size.width,
            greaterThanOrEqualTo(
              text.getMaxIntrinsicWidth(double.infinity) - 0.5,
            ),
            reason: label,
          );
        }
      });

      testWidgets('page, top and chat headers grow to fit', (tester) async {
        await _pumpScaled(
          tester,
          scale,
          Scaffold(
            appBar: const TikumPageHeader(
              title: 'Participants',
              subtitle: 'Futsal Sabtu Pagi',
              actionLabel: 'Done',
            ),
            body: Column(
              children: [
                SizedBox(
                  height: 160,
                  child: Scaffold(
                    appBar: TikumTopBar(
                      title: 'Good evening, Alvin',
                      unreadCount: 3,
                      onNotifications: () {},
                      onProfile: () {},
                    ),
                  ),
                ),
                const SizedBox(
                  height: 200,
                  child: Scaffold(
                    appBar: TikumChatHeader(
                      title: 'Futsal Sabtu Pagi',
                      sessionWhen: 'Sat 15 Nov, 07:00',
                      subtitle: '9 members',
                      avatar: TikumAvatar('FS', size: 36),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        _expectFits(tester);
        expect(
          tester.getSize(find.byType(TikumPageHeader)).height,
          greaterThanOrEqualTo(TikumPageHeader.height),
        );
      });

      testWidgets('dialogs fit', (tester) async {
        await _pumpScaled(
          tester,
          scale,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TikumButton(
                  label: 'Open',
                  onPressed: () => showTikumDialog<void>(
                    context,
                    builder: (_) => TikumDialog(
                      title: 'Delete your account?',
                      body:
                          "You'll lose your profile and friends, and we'll "
                          'cancel the sessions you host. Your messages '
                          "stay. You can't undo this.",
                      cancelLabel: 'Keep account',
                      confirmLabel: 'Delete account',
                      holdLabel: 'Hold to delete',
                      onConfirm: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        _expectFits(tester);
        expect(_shortened(tester, find.byType(TikumDialog)), isEmpty);
        Navigator.of(tester.element(find.byType(TikumDialog))).pop();
        await tester.pumpAndSettle();

        // The two-button kind, with the longest cancel label.
        showTikumDialog<void>(
          tester.element(find.text('Open')),
          builder: (_) => TikumDialog(
            title: 'Discard profile changes?',
            body: "Your changes won't be saved",
            cancelLabel: 'Keep editing',
            confirmLabel: 'Discard',
            onConfirm: () {},
          ),
        );
        await tester.pumpAndSettle();
        _expectFits(tester);
        expect(_shortened(tester, find.byType(TikumDialog)), isEmpty);
      });
    });
  }

  // Extra large on a phone at its largest font size: their fixed heights cut
  // the text off.
  testWidgets('the search field and the segments grow at 2.6x', (tester) async {
    final text = TextEditingController(text: 'futsal');
    addTearDown(text.dispose);
    await _pumpScaled(
      tester,
      2.6,
      _page([
        TikumSearchField(controller: text),
        TikumSegmentedControl(
          segments: const ['All', 'Free'],
          selectedIndex: 0,
          onChanged: (_) {},
        ),
      ]),
    );
    _expectFits(tester);
    final field = tester.renderObject<RenderBox>(find.byType(EditableText));
    expect(
      field.size.height,
      greaterThanOrEqualTo(field.getMinIntrinsicHeight(field.size.width)),
    );
  });

  // The phone's largest size with Extra large on top: "Dec…", "Friend…" and
  // "Leav" over "e".
  testWidgets('labels stay whole on one line at 2.6x', (tester) async {
    await _pumpScaled(
      tester,
      2.6,
      _page([
        TikumUserRow(
          initials: 'ND',
          name: 'Nadia',
          subtitle: '@nadia',
          trailing: TikumAnswerButtons(onDecline: () {}, onAccept: () {}),
        ),
        TikumSegmentedControl(
          segments: const ['Open', 'Request', 'Friends only'],
          selectedIndex: 0,
          onChanged: (_) {},
        ),
        // As wide as Stay and Leave in a dialog.
        Row(
          spacing: 12,
          children: [
            for (final label in ['Stay', 'Leave'])
              SizedBox(
                width: 134,
                child: TikumButton(label: label, onPressed: () {}),
              ),
          ],
        ),
      ]),
    );
    _expectFits(tester);
    for (final part in [
      find.byType(TikumButton),
      find.byType(TikumSegmentedControl),
    ]) {
      expect(_shortened(tester, part), isEmpty);
      expect(_brokenWords(tester, part), isEmpty);
    }
    final heights = {
      for (final b in find.byType(TikumButton).evaluate().take(2))
        b.size!.height.round(),
    };
    expect(heights, hasLength(1), reason: 'Decline is as tall as Accept');
  });

  // The whole app, text set the way a user sets it: Settings > Text size >
  // Extra large, on a phone at its default font size (1.3x) or at about
  // 1.5x (2x).
  group('screens at the largest text, 360 px wide', () {
    const routes = [
      '/home',
      '/discover',
      '/discover/category/sports',
      '/inbox',
      '/sessions',
      '/notifications',
      '/profile',
      '/user/u-raka',
      '/friends',
      '/settings',
      '/session/s19',
      '/session/s4-full',
      '/session/s15-requested',
      '/session/s21',
      '/chat/c-sunmori',
      '/chat/c-sunmori/search',
    ];
    for (final phone in [1.0, 2.0 / 1.3]) {
      final scale = (1.3 * phone).toStringAsFixed(1);
      for (final route in routes) {
        testWidgets('$route at ${scale}x', (tester) async {
          SharedPreferencesAsyncPlatform.instance =
              InMemorySharedPreferencesAsync.empty();
          final prefs = (await tester.runAsync(() async {
            final p = await devicePrefs();
            await p.setString('text_size', 'extra_large');
            return p;
          }))!;
          await pumpTikumApp(tester, prefs: prefs);
          _smallPhone(tester);
          tester.platformDispatcher.textScaleFactorTestValue = phone;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpAndSettle();
          GoRouter.of(tester.element(find.byType(Scaffold).first)).push(route);
          await tester.pumpAndSettle();
          _expectFits(tester);
          // Further down the page too.
          final list = find.byType(Scrollable);
          if (list.evaluate().isNotEmpty) {
            await tester.drag(list.last, const Offset(0, -600));
            await tester.pumpAndSettle();
            _expectFits(tester);
          }
        });
      }
    }
  });
}
