import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/widgets/bars.dart';
import '../core/widgets/buttons.dart';
import '../core/widgets/chat_widgets.dart';
import '../core/widgets/feedback.dart';
import '../core/widgets/host_widgets.dart';
import '../core/widgets/icon.dart';
import '../core/widgets/illustration.dart';
import '../core/widgets/inputs.dart';
import '../core/widgets/labels.dart';
import '../features/auth/auth_widgets.dart';
import '../core/widgets/menu.dart';
import '../core/widgets/profile_widgets.dart';
import '../core/widgets/rows.dart';
import '../core/widgets/ticket.dart';

const _slugs = [
  'sports',
  'games',
  'automotive',
  'food_drinks',
  'entertainment',
  'creative_learning',
  'others',
];

List<(String, Color)> _colourSwatches(TikumPalette p) => [
  ('canvas', p.canvas),
  ('surface', p.surface),
  ('surfaceMuted', p.surfaceMuted),
  ('ink', p.ink),
  ('inkMuted', p.inkMuted),
  ('inkSubtle', p.inkSubtle),
  ('onInk', p.onInk),
  ('onColor', TikumColors.onColor),
  ('border', p.border),
  ('borderStrong', p.borderStrong),
  ('accent', p.accent),
  ('onAccent', p.onAccent),
  ('violet', TikumColors.violet),
  ('alert', TikumColors.alert),
  ('alertSubtle', p.alertSubtle),
  ('scrim', TikumColors.scrim),
];

const _textStyles = <(String, TextStyle)>[
  ('title24', TikumText.title24),
  ('title20', TikumText.title20),
  ('title18Bold', TikumText.title18Bold),
  ('title18', TikumText.title18),
  ('title16Bold', TikumText.title16Bold),
  ('title16', TikumText.title16),
  ('body15', TikumText.body15),
  ('body15Medium', TikumText.body15Medium),
  ('body15SemiBold', TikumText.body15SemiBold),
  ('body14', TikumText.body14),
  ('body14Medium', TikumText.body14Medium),
  ('body14SemiBold', TikumText.body14SemiBold),
  ('body13', TikumText.body13),
  ('body13Medium', TikumText.body13Medium),
  ('body13SemiBold', TikumText.body13SemiBold),
  ('body12', TikumText.body12),
  ('body12Medium', TikumText.body12Medium),
  ('body12SemiBold', TikumText.body12SemiBold),
  ('body11', TikumText.body11),
  ('body11Bold', TikumText.body11Bold),
  ('tag12', TikumText.tag12),
  ('tag11', TikumText.tag11),
  ('mono12', TikumText.mono12),
  ('mono11', TikumText.mono11),
];

String _hex(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

/// Debug-only gallery of every shared widget, for comparing with Figma.
class DevComponentsScreen extends StatefulWidget {
  const DevComponentsScreen({super.key});

  @override
  State<DevComponentsScreen> createState() => _DevComponentsScreenState();
}

class _DevComponentsScreenState extends State<DevComponentsScreen> {
  final _typed = TextEditingController(text: 'Futsal Sabtu pagi');
  final _search = TextEditingController();
  final _selectedSlugs = <String>{'sports'};
  bool _toggleOn = true;
  bool _toggleOff = false;
  bool _neutralMedium = true;
  bool _neutralSmall = false;
  int _segmentsTwo = 0;
  int _segmentsThree = 1;
  int _distanceKm = 8;
  final _interests = <String>{'sports'};
  int _radioIndex = 0;
  final _mapSearch = TextEditingController();
  bool _autoCancel = true;
  bool _came = true;
  bool _noShow = false;
  int _areaIndex = 0;
  final _composerText = TextEditingController();
  final _captionText = TextEditingController(
    text: 'Games are set up at the long table at the back',
  );
  final _trayItems = <TikumMediaItem>[
    TikumMediaItem(imagePath: _categoryImage('games')),
    TikumMediaItem(
      imagePath: _categoryImage('sports'),
      isVideo: true,
      durationLabel: '0:12',
    ),
    TikumMediaItem(imagePath: _categoryImage('food_drinks')),
  ];
  bool _pushSessionUpdates = true;
  bool _pushMessages = false;

  @override
  void dispose() {
    _typed.dispose();
    _search.dispose();
    _mapSearch.dispose();
    _composerText.dispose();
    _captionText.dispose();
    super.dispose();
  }

  void _toast(String message) => showTikumToast(context, message);

  void _openDialog() {
    showTikumDialog<void>(
      context,
      builder: (ctx) => TikumDialog(
        title: 'Cancel this session?',
        body: 'Everyone who joined will be told it is cancelled.',
        confirmLabel: 'Cancel session',
        cancelLabel: 'Keep it',
        onConfirm: () => Navigator.of(ctx).pop(),
      ),
    );
  }

  void _openSheet() {
    showTikumSheet<void>(
      context,
      builder: (ctx) => TikumSheet(
        title: 'Session options',
        subtitle: 'Futsal Sabtu pagi',
        children: [
          TikumSheetActionRow(
            icon: TikumIcons.pencil,
            label: 'Edit session',
            onTap: () => Navigator.of(ctx).pop(),
          ),
          TikumSheetActionRow(
            icon: TikumIcons.copy,
            label: 'Copy link',
            onTap: () => Navigator.of(ctx).pop(),
          ),
          TikumSheetActionRow(
            icon: TikumIcons.trash,
            label: 'Cancel session',
            tone: TikumTone.alert,
            onTap: () => Navigator.of(ctx).pop(),
          ),
        ],
      ),
    );
  }

  Widget _caption(String text) {
    return Text(
      text,
      style: TikumText.mono11.copyWith(color: context.colors.inkMuted),
    );
  }

  List<Widget> _section(String title, List<Widget> children) {
    return [
      TikumSectionHeader(title),
      const SizedBox(height: 12),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: children,
      ),
      const SizedBox(height: 32),
    ];
  }

  /// Bars carry their own safe-area padding; the gallery strips it so each
  /// bar shows at its design height.
  Widget _frame(Widget child) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: context.colors.border),
      ),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        child: child,
      ),
    );
  }

  List<Widget> _coloursSection() {
    return _section('Colours', [
      for (final (name, color) in _colourSwatches(context.colors))
        _Swatch(name, color),
      for (final slug in _slugs)
        _Swatch('category($slug)', TikumColors.category(slug)),
    ]);
  }

  List<Widget> _textSection() {
    return _section('Text', [
      for (final (name, style) in _textStyles) Text(name, style: style),
    ]);
  }

  List<Widget> _iconsSection() {
    return _section('Icons', [
      Wrap(
        spacing: 8,
        runSpacing: 12,
        children: [for (final icon in TikumIcons.values) _IconCell(icon)],
      ),
    ]);
  }

  List<Widget> _buttonsSection() {
    return _section('Buttons', [
      for (final variant in TikumButtonVariant.values) ...[
        _caption(variant.name),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final size in TikumButtonSize.values)
              TikumButton(
                label: size.name,
                variant: variant,
                size: size,
                expand: false,
                onPressed: () {},
              ),
          ],
        ),
      ],
      _caption('icon, disabled, full width'),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TikumButton(
            label: 'With icon',
            icon: TikumIcons.plus,
            expand: false,
            onPressed: () {},
          ),
          const TikumButton(label: 'Disabled', expand: false, onPressed: null),
        ],
      ),
      TikumButton(label: 'Full width', onPressed: () {}),
      _caption('text buttons'),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TikumTextButton(
            label: 'Neutral',
            icon: TikumIcons.pencil,
            onPressed: () {},
          ),
          TikumTextButton(
            label: 'Alert',
            tone: TikumTone.alert,
            icon: TikumIcons.trash,
            onPressed: () {},
          ),
        ],
      ),
      _caption('icon button'),
      Align(
        alignment: Alignment.centerLeft,
        child: TikumIconButton(
          icon: TikumIcons.more,
          semanticLabel: 'More',
          onPressed: () {},
        ),
      ),
    ]);
  }

  List<Widget> _inputsSection() {
    return _section('Inputs', [
      const TikumTextField(label: 'Title', hint: 'Session title'),
      TikumTextField(label: 'Title (typed)', controller: _typed),
      const TikumTextField(
        label: 'Title (error)',
        hint: 'Session title',
        errorText: 'Title is required',
      ),
      const TikumTextField(
        label: 'Description',
        hint: 'What should people know?',
        multiline: true,
      ),
      TikumTextField(
        label: 'Date (picker)',
        hint: 'Pick a date',
        readOnly: true,
        leadingIcon: TikumIcons.calendar,
        onTap: () => _toast('Date picker tapped'),
      ),
      const TikumTextField(
        label: 'Location',
        tagLabel: 'Optional',
        hint: 'Where do you meet?',
      ),
      TikumSearchField(
        controller: _search,
        onFilterTap: () => _toast('Filter tapped'),
      ),
      Row(
        children: [
          TikumToggle(
            value: _toggleOn,
            semanticLabel: 'Toggle on',
            onChanged: (value) => setState(() => _toggleOn = value),
          ),
          const SizedBox(width: 8),
          const Text('On', style: TikumText.body14),
          const SizedBox(width: 24),
          TikumToggle(
            value: _toggleOff,
            semanticLabel: 'Toggle off',
            onChanged: (value) => setState(() => _toggleOff = value),
          ),
          const SizedBox(width: 8),
          const Text('Off', style: TikumText.body14),
        ],
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final slug in _slugs)
            TikumChip(
              label: slug.replaceAll('_', ' '),
              selected: _selectedSlugs.contains(slug),
              style: TikumChipStyle.category,
              categorySlug: slug,
              onTap: () => setState(() {
                if (!_selectedSlugs.remove(slug)) {
                  _selectedSlugs.add(slug);
                }
              }),
            ),
        ],
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TikumChip(
            label: 'Neutral medium',
            selected: _neutralMedium,
            icon: TikumIcons.filter,
            onTap: () => setState(() => _neutralMedium = !_neutralMedium),
          ),
          TikumChip(
            label: 'Neutral small',
            selected: _neutralSmall,
            size: TikumChipSize.small,
            onTap: () => setState(() => _neutralSmall = !_neutralSmall),
          ),
        ],
      ),
      TikumSegmentedControl(
        segments: const ['Upcoming', 'Past'],
        selectedIndex: _segmentsTwo,
        onChanged: (index) => setState(() => _segmentsTwo = index),
      ),
      TikumSegmentedControl(
        segments: const ['Chats', 'Requests', 'Archived'],
        badges: const [null, 3, null],
        selectedIndex: _segmentsThree,
        onChanged: (index) => setState(() => _segmentsThree = index),
      ),
    ]);
  }

  List<Widget> _labelsSection() {
    return _section('Labels', [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final style in TikumTagStyle.values)
            TikumTag(
              style.name,
              style: style,
              categorySlug: style == TikumTagStyle.category ? 'sports' : null,
            ),
        ],
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final tone in TikumBadgeTone.values) TikumBadge(3, tone: tone),
        ],
      ),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final size in const [28.0, 36.0, 44.0, 72.0, 88.0])
            TikumAvatar('AW', size: size),
          const TikumAvatar('AW', isSelf: true),
          TikumAvatar('JD', color: TikumColors.category('games')),
        ],
      ),
      const TikumDivider(),
      const Row(
        children: [
          Text('Left', style: TikumText.body14),
          SizedBox(width: 12),
          TikumDivider(vertical: true),
          SizedBox(width: 12),
          Text('Right', style: TikumText.body14),
        ],
      ),
      const TikumSectionTitle(
        'Upcoming sessions',
        count: '3',
        subtitle: 'This week',
      ),
    ]);
  }

  List<Widget> _feedbackSection() {
    return _section('Feedback', [
      const TikumCallout(
        title: 'Heads up',
        body: 'Sessions close for joining one hour before they start.',
      ),
      const TikumNotice(
        title: 'This session was cancelled',
        body: 'The host cancelled it. You can look for another one.',
      ),
      TikumNotice(
        tone: TikumTone.neutral,
        icon: TikumIcons.info,
        title: 'Waiting for the host',
        body: 'The host has not replied to your request yet.',
        linkLabel: 'Learn more',
        onLink: () => _toast('Link tapped'),
        primaryLabel: 'Remind host',
        onPrimary: () => _toast('Primary tapped'),
        secondaryLabel: 'Withdraw',
        onSecondary: () => _toast('Secondary tapped'),
      ),
      const TikumEmptyState(
        icon: TikumIcons.search,
        illustration: TikumIllustration.search,
        title: 'No sessions found',
        body: 'Try another search or clear the filters.',
      ),
      TikumActionBar(primaryLabel: 'Join session', onPrimary: () {}),
      TikumActionBar(
        primaryLabel: 'Request to join',
        onPrimary: () {},
        secondaryLabel: 'Message host',
        onSecondary: () {},
      ),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          TikumButton(
            label: 'Dialog',
            variant: TikumButtonVariant.secondary,
            size: TikumButtonSize.medium,
            expand: false,
            onPressed: _openDialog,
          ),
          TikumButton(
            label: 'Sheet',
            variant: TikumButtonVariant.secondary,
            size: TikumButtonSize.medium,
            expand: false,
            onPressed: _openSheet,
          ),
          TikumButton(
            label: 'Toast',
            variant: TikumButtonVariant.secondary,
            size: TikumButtonSize.medium,
            expand: false,
            onPressed: () => showTikumToast(
              context,
              'Session archived',
              actionLabel: 'Undo',
              onAction: () {},
            ),
          ),
        ],
      ),
    ]);
  }

  List<Widget> _barsSection() {
    return _section('Bars', [
      _caption('top bar, unread'),
      _frame(
        TikumTopBar(
          title: 'Home',
          unreadCount: 3,
          onNotifications: () {},
          onProfile: () {},
        ),
      ),
      _caption('top bar, read'),
      _frame(
        TikumTopBar(title: 'Home', onNotifications: () {}, onProfile: () {}),
      ),
      _caption('top bar, back + past'),
      _frame(TikumTopBar(title: 'Sessions', onBack: () {}, onPast: () {})),
      _caption('page header, back'),
      _frame(TikumPageHeader(title: 'Session details', onLeading: () {})),
      _caption('page header, close with subtitle'),
      _frame(
        TikumPageHeader(
          title: 'Create session',
          subtitle: 'Step 1 of 3',
          leading: TikumHeaderLeading.close,
          onLeading: () {},
        ),
      ),
      _caption('page header, action icon'),
      _frame(
        TikumPageHeader(
          title: 'Session details',
          actionIcon: TikumIcons.more,
          actionLabel: 'More options',
          onLeading: () {},
          onAction: () {},
        ),
      ),
      for (var i = 0; i < 5; i++) ...[
        _caption('tab bar, currentIndex $i'),
        _frame(TikumTabBar(currentIndex: i, onTap: (_) {})),
      ],
      _caption('tab bar, homeCount and socialCount'),
      _frame(
        TikumTabBar(
          currentIndex: 1,
          homeCount: 3,
          socialCount: 2,
          onTap: (_) {},
        ),
      ),
    ]);
  }

  static const _categoryRows = <(String, String, String)>[
    ('sports', 'Sports', 'Badminton, futsal, running, hiking'),
    ('games', 'Games', 'Video games, board games, chess'),
    ('automotive', 'Automotive', 'Morning rides, touring, car meetups'),
    ('food_drinks', 'Food & Drinks', 'Coffee, dining, food hunting'),
    ('entertainment', 'Entertainment', 'Concerts, karaoke, movies, parties'),
    (
      'creative_learning',
      'Creative & Learning',
      'Photography, workshops, study groups',
    ),
    ('others', 'Others', "Anything that doesn't fit above"),
  ];

  static String _categoryImage(String slug) =>
      'assets/images/categories/$slug.jpg';

  Widget _badmintonCard({double? width}) {
    return TikumSessionCard(
      categoryName: 'Sports',
      categoryColor: TikumColors.category('sports'),
      whenLabel: '15 Nov, 16:00',
      title: 'Badminton Doubles',
      imagePath: _categoryImage('sports'),
      venue: 'GOR Bintaro',
      distance: '3.2 km',
      area: 'Pondok Aren',
      feeLabel: 'Rp50k–100k / person',
      filled: 6,
      max: 10,
      hostLabel: 'Hosted by Dimas',
      width: width,
      onTap: () => _toast('Card tapped'),
    );
  }

  List<Widget> _sessionWidgetsSection() {
    final sports = TikumColors.category('sports');
    final games = TikumColors.category('games');
    return _section('Session widgets', [
      _caption('perforation (horizontal, vertical)'),
      ColoredBox(color: context.colors.canvas, child: const TikumPerforation()),
      const SizedBox(
        height: 60,
        child: Row(children: [TikumPerforation(vertical: true)]),
      ),
      _caption('slot meter (regular, small)'),
      const Align(
        alignment: Alignment.centerLeft,
        child: TikumSlotMeter(filled: 6, max: 10, minLabel: 'min 4'),
      ),
      const Align(
        alignment: Alignment.centerLeft,
        child: TikumSlotMeter(
          filled: 7,
          max: 20,
          small: true,
          reservedLabel: '1 reserved',
        ),
      ),
      _caption('session card (240, horizontal list)'),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            _badmintonCard(width: 240),
            TikumSessionCard(
              categoryName: 'Food & Drinks',
              categoryColor: TikumColors.category('food_drinks'),
              whenLabel: '16 Nov, 09:00',
              title: 'Coffee Cupping Morning',
              imagePath: _categoryImage('food_drinks'),
              venue: 'Kopi Ruang',
              distance: '1.8 km',
              area: 'Pondok Aren',
              feeLabel: 'Free',
              filled: 3,
              max: 8,
              hostLabel: 'Hosted by you',
              width: 240,
              onTap: () => _toast('Card tapped'),
            ),
          ],
        ),
      ),
      _caption('session card (fill width)'),
      _badmintonCard(),
      _caption('hero ticket'),
      TikumHeroTicket(
        categoryName: 'Games',
        categoryColor: games,
        whenLabel: 'Happening now, until 21:00',
        title: 'Board Game Night',
        imagePath: _categoryImage('games'),
        locationLine: 'Kopi Ruang, Pondok Aren',
        distance: '1.8 km',
        feeLabel: 'Free',
        filled: 5,
        max: 8,
        hostLabel: 'Hosted by you',
        actionLabel: 'Open chat',
        onAction: () => _toast('Chat comes in milestone 4'),
        onTap: () => _toast('Hero tapped'),
      ),
      _caption('session ticket'),
      TikumSessionTicket(
        categoryName: 'Sports',
        categoryColor: sports,
        whenLabel: 'Sat 15 Nov · 19:00',
        title: 'Badminton Doubles',
        imagePath: _categoryImage('sports'),
        tags: const [
          ('JOINED', TikumTagStyle.strong),
          ('REQUEST TO JOIN', TikumTagStyle.outline),
        ],
        infoRows: const [
          TikumInfoRow(
            icon: TikumIcons.calendar,
            title: 'Sat 15 Nov, 19:00–21:00',
            detail: 'Deadline: Sat 15 Nov, 18:00',
          ),
          TikumInfoRow(
            icon: TikumIcons.pin,
            title: 'GOR Bintaro',
            detail: 'Pondok Aren, South Tangerang · 3.2 km',
          ),
          TikumInfoRow(
            icon: TikumIcons.user,
            title: 'Hosted by Raka',
            detail: 'Attended 18 of 18, hosted 6',
          ),
        ],
        filled: 8,
        max: 10,
        slotCaption: ['8/10 spots taken', 'min 5'],
      ),
      const TikumFeeSummary(
        label: 'Split the total',
        amount: 'Rp62.5k / person',
        detail: 'Rp50k–100k for 5–10 people',
      ),
      TikumParticipantsStrip(
        avatars: [
          ('AW', TikumColors.category('creative_learning'), null),
          ('RK', TikumColors.violet, null),
          ('TK', sports, null),
          ('SR', games, null),
          ('DM', TikumColors.category('food_drinks'), null),
          ('LN', TikumColors.category('entertainment'), null),
        ],
        extraCount: 2,
        caption: 'You, Raka and 6 others',
      ),
      _caption('date header + list rows (all statuses)'),
      const TikumDateHeader(title: 'Today', date: 'Fri 14 Nov'),
      TikumSessionListRow(
        status: TikumListStatus.ongoing,
        timeLabel: '19:00',
        untilLabel: 'to 21:00',
        title: 'Board Game Night',
        isHost: true,
        category: 'Games',
        locationLine: 'Kopi Ruang, Pondok Aren',
        filled: 5,
        max: 8,
        feeLabel: 'Free',
        imagePath: _categoryImage('games'),
        categoryColor: games,
        onTap: () => _toast('Row tapped'),
      ),
      TikumSessionListRow(
        status: TikumListStatus.upcoming,
        timeLabel: '19:00',
        untilLabel: 'to 21:00',
        title: 'Badminton Doubles',
        category: 'Sports',
        locationLine: 'GOR Bintaro, Pondok Aren',
        filled: 6,
        max: 10,
        reservedLabel: '1 reserved',
        feeLabel: 'Rp50k–100k',
        imagePath: _categoryImage('sports'),
        categoryColor: sports,
        onTap: () => _toast('Row tapped'),
      ),
      TikumSessionListRow(
        status: TikumListStatus.ended,
        timeLabel: '07:00',
        untilLabel: '07:00–08:00',
        title: 'Morning Run',
        category: 'Sports',
        locationLine: 'Taman Bintaro, Pondok Aren',
        filled: 12,
        max: 30,
        feeLabel: 'Free',
        imagePath: _categoryImage('sports'),
        categoryColor: sports,
        onTap: () => _toast('Row tapped'),
      ),
      TikumSessionListRow(
        status: TikumListStatus.cancelled,
        timeLabel: '20:00',
        untilLabel: 'to 22:00',
        title: 'Karaoke Night',
        category: 'Entertainment',
        locationLine: 'Inul Vizta, Bintaro',
        filled: 2,
        max: 8,
        note: 'Cancelled, too few people joined',
        imagePath: _categoryImage('entertainment'),
        categoryColor: TikumColors.category('entertainment'),
        onTap: () => _toast('Row tapped'),
      ),
      TikumSessionListRow(
        status: TikumListStatus.rescheduled,
        timeLabel: '20:00',
        untilLabel: 'to 22:00',
        title: 'Futsal Thursday',
        category: 'Sports',
        locationLine: 'Futsal Arena, Ciputat',
        filled: 3,
        max: 10,
        note: 'Rescheduled to Sun 16 Nov',
        imagePath: _categoryImage('sports'),
        categoryColor: sports,
        onTap: () => _toast('Row tapped'),
      ),
      _caption('category tiles'),
      for (final (slug, label, activities) in _categoryRows.take(3))
        TikumCategoryTile(
          label: label,
          activities: activities,
          imagePath: _categoryImage(slug),
          categoryColor: TikumColors.category(slug),
          onTap: () => _toast('$label tapped'),
        ),
      _caption('interest rows'),
      for (final (slug, label, activities) in _categoryRows)
        TikumInterestRow(
          label: label,
          activities: activities,
          imagePath: _categoryImage(slug),
          categoryColor: TikumColors.category(slug),
          selected: _interests.contains(slug),
          onTap: () => setState(() {
            if (!_interests.remove(slug)) _interests.add(slug);
          }),
        ),
      _caption('user rows'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TikumUserRow(
            initials: 'RK',
            avatarColor: TikumColors.violet,
            name: 'Raka Pratama',
            subtitle: '@raka · attended 24 of 24',
            trailing: TikumApproveButtons(
              onReject: () => _toast('Declined'),
              onApprove: () => _toast('Approved'),
            ),
          ),
          TikumUserRow(
            initials: 'TK',
            avatarColor: sports,
            name: 'Tika',
            subtitle: 'Friend',
            trailing: TikumButton(
              label: 'Invite',
              variant: TikumButtonVariant.secondary,
              size: TikumButtonSize.small,
              expand: false,
              onPressed: () {},
            ),
          ),
          TikumUserRow(
            initials: 'DM',
            avatarColor: games,
            name: 'Dimas',
            subtitle: 'Host',
            trailing: const TikumTag('HOST'),
          ),
        ],
      ),
      _caption('stats (plain, card)'),
      const Row(
        spacing: 24,
        children: [
          TikumStat(value: '24', label: 'Attended'),
          TikumStat(value: '6', label: 'Hosted'),
        ],
      ),
      const Row(
        spacing: 12,
        children: [
          Expanded(
            child: TikumStat(value: '24', label: 'Attended', card: true),
          ),
          Expanded(
            child: TikumStat(value: '6', label: 'Hosted', card: true),
          ),
          Expanded(
            child: TikumStat(value: '100%', label: 'Show-up', card: true),
          ),
        ],
      ),
      _caption('distance slider'),
      Text('Within $_distanceKm km of you', style: TikumText.body14SemiBold),
      TikumDistanceSlider(
        valueKm: _distanceKm,
        onChanged: (km) => setState(() => _distanceKm = km),
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'Under 1 km',
            style: TikumText.body13.copyWith(color: context.colors.inkMuted),
          ),
          Text(
            'Over 20 km',
            style: TikumText.body13.copyWith(color: context.colors.inkMuted),
          ),
        ],
      ),
      _caption('radio rows'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, label) in const [
            'Everyone',
            'Friends only',
            'Nobody',
          ].indexed)
            TikumRadioRow(
              label: label,
              selected: _radioIndex == i,
              onTap: () => setState(() => _radioIndex = i),
            ),
        ],
      ),
      _caption('nav card'),
      TikumNavCard(
        icon: TikumIcons.users,
        title: 'Join requests',
        detail: 'Review who wants to join',
        badgeCount: 3,
        onTap: () => _toast('Nav card tapped'),
      ),
      _caption('auth widgets'),
      const Align(alignment: Alignment.centerLeft, child: TikumLogo()),
      const TikumOrDivider(),
      TikumGoogleButton(onPressed: () => _toast('Google tapped')),
      TikumAuthFooter(
        prompt: 'Remember your password?',
        link: 'Log in',
        onLink: () => _toast('Log in tapped'),
      ),
    ]);
  }

  static const _areas = <(String, String)>[
    ('Cipulir', 'Kebayoran Lama, South Jakarta'),
    ('Grogol Selatan', 'Kebayoran Lama, South Jakarta'),
    ('Kebayoran Lama Utara', 'Kebayoran Lama, South Jakarta'),
    ('Kebayoran Lama Selatan', 'Kebayoran Lama, South Jakarta'),
    ('Ulujami', 'Pesanggrahan, South Jakarta'),
    ('Petukangan Utara', 'Pesanggrahan, South Jakarta'),
  ];

  static const _places = <(String, String)>[
    (
      'Leo Sport Hall Futsal & Badminton',
      'Jl. Raya Kby. Lama No.182, Cipulir, Kota Jakarta Selatan',
    ),
    ('Leo Sport Futsal', 'Pondok Kacang Timur, Kota Tangerang Selatan'),
    ('Leo Sport Center', 'Kelapa Gading, Kota Jakarta Utara'),
    ('Leo Sports Badminton', 'Sudimara Barat, Kota Tangerang'),
  ];

  List<Widget> _hostWidgetsSection() {
    return _section('Host widgets', [
      _caption('toggle row'),
      TikumToggleRow(
        label: 'Auto-cancel if under minimum',
        description:
            'Cancel if fewer than 4 have joined at the confirmation deadline',
        value: _autoCancel,
        onChanged: (value) => setState(() => _autoCancel = value),
      ),
      _caption('place rows'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TikumPlaceRow(
            title: 'Use current location',
            icon: TikumIcons.locate,
            onTap: () => _toast('Current location tapped'),
          ),
          const TikumDivider(),
          for (final (title, subtitle) in _places)
            TikumPlaceRow(
              title: title,
              subtitle: subtitle,
              onTap: () => _toast('$title tapped'),
            ),
        ],
      ),
      _caption('area rows'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, (name, detail)) in _areas.indexed) ...[
            if (i > 0) const TikumDivider(),
            TikumAreaRow(
              name: name,
              detail: detail,
              selected: _areaIndex == i,
              onTap: () => setState(() => _areaIndex = i),
            ),
          ],
        ],
      ),
      _caption('draft rows'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TikumDraftRow(
            title: 'Untitled session',
            meta: ['Sat 15 Nov, 19:00', 'Edited Fri 14 Nov'],
            onTap: () => _toast('Draft tapped'),
            onDelete: () => _toast('Draft deleted'),
          ),
          const TikumDivider(),
          TikumDraftRow(
            title: 'Futsal Night',
            meta: ['Sports', 'Thu 20 Nov, 20:00', 'Edited Thu 13 Nov'],
            swatchColor: TikumColors.category('sports'),
            onTap: () => _toast('Draft tapped'),
            onDelete: () => _toast('Draft deleted'),
          ),
        ],
      ),
      _caption('map view + pin'),
      ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: const SizedBox(
          height: 360,
          child: Stack(
            fit: StackFit.expand,
            children: [
              TikumMapView(),
              Center(child: TikumMapPin()),
            ],
          ),
        ),
      ),
      _caption('map pin'),
      const Align(alignment: Alignment.centerLeft, child: TikumMapPin()),
      _caption('map search bar (editable, read-only)'),
      TikumMapSearchBar(
        controller: _mapSearch,
        onBack: () => _toast('Back tapped'),
        onChanged: (_) {},
      ),
      TikumMapSearchBar(
        onBack: () => _toast('Back tapped'),
        onTap: () => _toast('Search tapped'),
      ),
      _caption('venue sheet body'),
      MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: TikumVenueSheetBody(
          placeName: 'Leo Sport Hall Futsal & Badminton',
          address:
              'Jl. Raya Kby. Lama No.182, RT.4/RW.3, Cipulir, Kec. Kebayoran '
              'Lama, Kota Jakarta Selatan',
          areaName: 'Cipulir',
          areaDetail: 'Kebayoran Lama, South Jakarta',
          onChangeArea: () => _toast('Change area tapped'),
          onUse: () => _toast('Use this location tapped'),
        ),
      ),
      _caption('attendance toggle (came, no-show)'),
      Align(
        alignment: Alignment.centerLeft,
        child: TikumAttendanceToggle(
          cameSelected: _came,
          onChanged: (value) => setState(() => _came = value),
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TikumAttendanceToggle(
          cameSelected: !_noShow,
          onChanged: (value) => setState(() => _noShow = !value),
        ),
      ),
      _caption('map preview'),
      TikumMapPreview(onMovePin: () => _toast('Move pin tapped')),
      _caption('bullet box'),
      const TikumBulletBox(
        lines: [
          'A new session is created for Sun 23 Nov, 10:00',
          'This session is marked Rescheduled and its chat is archived',
          'The 2 people who joined get an invite to the new one',
          'The new session is also open to new people',
        ],
      ),
    ]);
  }

  List<Widget> _chatWidgetsSection() {
    final games = TikumColors.category('games');
    final sports = TikumColors.category('sports');
    final automotive = TikumColors.category('automotive');
    final entertainment = TikumColors.category('entertainment');
    void longPress() => _toast('Message options');
    void mediaTap(int index) => _toast('Media ${index + 1} tapped');

    return _section('Chat widgets', [
      _caption('chat rows (session, group, dm)'),
      TikumChatRow(
        type: TikumChatRowType.session,
        title: 'Board Game Night',
        time: '1h',
        preview: 'Nadia: See you at 7!',
        unreadCount: 3,
        day: '14',
        month: 'Nov',
        categoryColor: games,
        onTap: () => _toast('Chat tapped'),
      ),
      TikumChatRow(
        type: TikumChatRowType.group,
        title: 'Sunmori Crew',
        time: '2h',
        preview: 'Bima: Sunday 06:00 at BSD?',
        unreadCount: 5,
        groupColors: (automotive, sports),
        onTap: () => _toast('Chat tapped'),
      ),
      TikumChatRow(
        type: TikumChatRowType.dm,
        title: 'Tika',
        time: '4h',
        preview: 'Coming to the Morning Run on Sunday?',
        unreadCount: 1,
        initials: 'TK',
        avatarColor: sports,
        onTap: () => _toast('Chat tapped'),
      ),
      TikumChatRow(
        type: TikumChatRowType.dm,
        title: 'Raka',
        time: '5h',
        preview: 'You: Nice. See you at the arena at 4!',
        initials: 'RK',
        avatarColor: TikumColors.violet,
        onTap: () => _toast('Chat tapped'),
      ),
      _caption('chat rows (archived)'),
      TikumChatRow(
        type: TikumChatRowType.session,
        title: 'Padel for Beginners · 13 Nov',
        time: '',
        preview: 'Moved to a new session',
        day: '13',
        month: 'Nov',
        categoryColor: sports,
        onTap: () => _toast('Chat tapped'),
      ),
      _caption('chat header (session, dm, group, media)'),
      _frame(
        TikumChatHeader(
          title: 'Board Game Night',
          subtitle: '5 people · Fri 14 Nov, 19:00',
          avatar: TikumAvatar('BG', size: 36, color: games),
          onBack: () {},
          onMore: () => [
            TikumMenuItem(label: 'Option', value: () => _toast('More tapped')),
          ],
        ),
      ),
      _frame(
        TikumChatHeader(
          title: 'Raka Pratama',
          subtitle: 'Friend',
          avatar: const TikumAvatar('RK', size: 36),
          onBack: () {},
          onMore: () => [
            TikumMenuItem(label: 'Option', value: () => _toast('More tapped')),
          ],
        ),
      ),
      _frame(
        TikumChatHeader(
          title: 'Sunmori Crew',
          subtitle: '6 members',
          avatar: TikumGroupAvatar(
            colors: (automotive, sports),
            size: 36,
            ringColor: context.colors.canvas,
          ),
          onBack: () {},
          onMore: () => [
            TikumMenuItem(label: 'Option', value: () => _toast('More tapped')),
          ],
        ),
      ),
      _frame(
        TikumChatHeader(
          media: true,
          title: 'Raka Pratama',
          subtitle: 'Today, 14:02',
          onBack: () {},
          onDownload: () => _toast('Saved to your gallery'),
          onMore: () => [
            TikumMenuItem(label: 'Option', value: () => _toast('More tapped')),
          ],
        ),
      ),
      _caption('pinned message'),
      TikumPinnedMessage(
        name: 'Raka',
        text: 'Parking is behind the hall, gate 2.',
        onTap: () => _toast('Pinned message tapped'),
        onUnpin: () => _toast('Unpin tapped'),
      ),
      _caption('messages (session chat)'),
      const TikumChatDay('Yesterday'),
      TikumChatBubble(
        isMe: true,
        text:
            "Hi all! I'll bring Catan and Codenames. "
            'Anything else you want to play?',
        time: '20:14',
        status: TikumMessageStatus.read,
        onLongPress: longPress,
      ),
      TikumChatBubble(
        isMe: false,
        senderName: 'Raka',
        initials: 'RK',
        avatarColor: TikumColors.violet,
        text: 'Splendor please 🙏',
        time: '20:20',
        onLongPress: longPress,
      ),
      TikumChatBubble(
        isMe: false,
        senderName: 'Lina',
        initials: 'LN',
        avatarColor: entertainment,
        text: 'I can bring Dixit. Is there parking near Kopi Ruang?',
        time: '20:31',
        onLongPress: longPress,
      ),
      const TikumSystemMessage('Bima joined the session'),
      const TikumChatDay('Today'),
      TikumChatBubble(
        isMe: true,
        text: "Yes, there's parking in front. See you at 7!",
        time: '09:02',
        status: TikumMessageStatus.read,
        media: [TikumMediaItem(imagePath: _categoryImage('games'))],
        onMediaTap: mediaTap,
        onLongPress: longPress,
      ),
      TikumChatBubble(
        isMe: false,
        senderName: 'Nadia',
        initials: 'NA',
        avatarColor: TikumColors.category('creative_learning'),
        text: 'See you at 7!',
        time: '18:02',
        onLongPress: longPress,
      ),
      _caption('messages (dm media, albums)'),
      TikumChatBubble(
        isMe: false,
        initials: 'RK',
        avatarColor: TikumColors.violet,
        text: 'Bibs are provided on Sunday, just bring your shoes.',
        time: '14:02',
        media: [TikumMediaItem(imagePath: _categoryImage('sports'))],
        onMediaTap: mediaTap,
        onLongPress: longPress,
      ),
      TikumChatBubble(
        isMe: true,
        time: '14:10',
        status: TikumMessageStatus.sent,
        media: [
          TikumMediaItem(imagePath: _categoryImage('games')),
          TikumMediaItem(
            imagePath: _categoryImage('sports'),
            isVideo: true,
            durationLabel: '0:12',
          ),
        ],
        onMediaTap: mediaTap,
        onLongPress: longPress,
      ),
      TikumChatBubble(
        isMe: true,
        text: 'Games are set up at the long table at the back',
        time: '19:01',
        status: TikumMessageStatus.sent,
        media: [
          TikumMediaItem(imagePath: _categoryImage('games')),
          TikumMediaItem(imagePath: _categoryImage('food_drinks')),
          TikumMediaItem(
            imagePath: _categoryImage('sports'),
            isVideo: true,
            durationLabel: '0:12',
          ),
        ],
        onMediaTap: mediaTap,
        onLongPress: longPress,
      ),
      _caption('media thumb (photo, video)'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          TikumMediaThumb(
            imagePath: _categoryImage('food_drinks'),
            width: 114,
            height: 152,
          ),
          TikumMediaThumb(
            imagePath: _categoryImage('sports'),
            isVideo: true,
            durationLabel: '0:12',
            width: 114,
            height: 152,
          ),
        ],
      ),
      _caption('composer (empty, attachments, read-only)'),
      _frame(
        TikumComposer(
          controller: _composerText,
          onSend: () {
            _toast('Sent: ${_composerText.text.trim()}');
            _composerText.clear();
          },
          onAttach: () => _toast('Attach tapped'),
        ),
      ),
      _frame(
        TikumComposer(
          controller: _captionText,
          attachments: _trayItems,
          onRemove: (index) => setState(() => _trayItems.removeAt(index)),
          onAddMore: () => setState(
            () => _trayItems.add(
              TikumMediaItem(imagePath: _categoryImage('creative_learning')),
            ),
          ),
          onSend: () => _toast('Sent ${_trayItems.length} items'),
          onAttach: () => _toast('Attach tapped'),
        ),
      ),
      _frame(const TikumComposer(readOnly: true)),
      _caption('request cards'),
      TikumRequestCard(
        name: 'Andre',
        initials: 'AN',
        avatarColor: TikumColors.category('food_drinks'),
        attendedText: 'Attended 12 of 13',
        time: '2h',
        message: 'Hi! Is Board Game Night still open?',
        contextLine: 'Requested Board Game Night',
        onBlock: () => _toast('Block tapped'),
        onDelete: () => _toast('Message request deleted'),
        onAccept: () => _toast('Accept tapped'),
      ),
      TikumRequestCard(
        name: 'lina',
        initials: 'LN',
        avatarColor: entertainment,
        attendedText: 'Attended 8 of 8',
        time: '1d',
        message: 'Are you joining padel on Sunday?',
        contextLine: 'Hosts Padel for Beginners',
        onBlock: () => _toast('Block tapped'),
        onDelete: () => _toast('Message request deleted'),
        onAccept: () => _toast('Accept tapped'),
      ),
    ]);
  }

  List<Widget> _profileWidgetsSection() {
    return _section('Profile widgets', [
      _caption('action cards'),
      TikumActionCard(
        categoryName: 'Automotive',
        categoryColor: TikumColors.category('automotive'),
        whenLabel: '15 Nov, 14:00',
        title: 'Car Meetup',
        time: '5h ago',
        unread: true,
        message: 'Only 2 of the 4 needed have joined.',
        locationLine: 'The Breeze, Cisauk',
        distance: '5.3 km',
        feeLabel: 'Free',
        filled: 2,
        max: 10,
        minLabel: 'min 4',
        secondaryLabel: 'Cancel session',
        onSecondary: () => _toast('Cancel session tapped'),
        primaryLabel: 'Reschedule',
        onPrimary: () => _toast('Reschedule tapped'),
        onTap: () => _toast('Action card tapped'),
      ),
      TikumActionCard(
        categoryName: 'Sports',
        categoryColor: TikumColors.category('sports'),
        whenLabel: '16 Nov, 16:00',
        title: 'Padel for Beginners',
        time: '1d ago',
        message: 'Lina rescheduled it from Thu 13 Nov.',
        locationLine: 'Padel Arena, Bintaro',
        distance: '2.1 km',
        feeLabel: 'Rp75k / person',
        filled: 3,
        max: 4,
        note: 'Invitation valid until Sun 16 Nov, 16:00 or until full',
        secondaryLabel: 'Decline',
        onSecondary: () => _toast('Invitation declined'),
        primaryLabel: 'Accept & join',
        onPrimary: () => _toast('Accepted'),
        onTap: () => _toast('Action card tapped'),
      ),
      _caption('notification cards (session, system, friend)'),
      TikumNotificationCard.session(
        day: '15',
        month: 'Nov',
        categoryColor: TikumColors.category('sports'),
        title: 'Badminton Doubles',
        time: 'now',
        message: 'Starts Sat 15 Nov, 19:00 at GOR Bintaro.',
        unread: true,
        onTap: () => _toast('Session notification tapped'),
      ),
      TikumNotificationCard.session(
        day: '12',
        month: 'Nov',
        categoryColor: TikumColors.category('entertainment'),
        title: 'Movie Night',
        time: '2d ago',
        message: "Cancelled because it didn't reach the minimum.",
        faded: true,
        onTap: () => _toast('Session notification tapped'),
      ),
      TikumNotificationCard.system(
        icon: TikumIcons.shieldCheck,
        title: 'Report reviewed',
        time: '1d ago',
        message: "We've reviewed your report.",
        unread: true,
        onTap: () => _toast('System notification tapped'),
      ),
      TikumNotificationCard.system(
        icon: TikumIcons.key,
        title: 'Password changed',
        time: '3d ago',
        message: "You're signed out on your other devices.",
        faded: true,
        onTap: () => _toast('System notification tapped'),
      ),
      TikumNotificationCard.friend(
        initials: 'NA',
        avatarColor: TikumColors.category('creative_learning'),
        title: 'Nadia',
        time: '12m ago',
        message: 'Sent you a friend request.',
        detail: 'Met at Board Game Night · 1 mutual friend',
        unread: true,
        onDecline: () => _toast('Friend request declined'),
        onAccept: () => _toast('Friend request accepted'),
        onTap: () => _toast('Friend notification tapped'),
      ),
      TikumNotificationCard.friend(
        initials: 'KV',
        avatarColor: TikumColors.category('food_drinks'),
        title: 'Kevin',
        time: '3d ago',
        message: 'Accepted your friend request.',
        faded: true,
        onTap: () => _toast('Friend notification tapped'),
      ),
      _caption('settings sections + rows (chevron, toggle, none, alert)'),
      TikumSettingsSection(
        label: 'Account',
        children: [
          TikumSettingsRow(
            icon: TikumIcons.mail,
            label: 'Email',
            value: 'alvin@mail.com',
            onTap: () => _toast('Email tapped'),
          ),
          TikumSettingsRow(
            icon: TikumIcons.key,
            label: 'Change password',
            onTap: () => _toast('Change password tapped'),
          ),
          TikumSettingsRow(
            icon: TikumIcons.pin,
            label: 'Home area',
            description: 'For distance when location is off',
            value: 'Pondok Aren, South Tangerang',
            onTap: () => _toast('Home area tapped'),
          ),
        ],
      ),
      TikumSettingsSection(
        label: 'Push notifications',
        children: [
          TikumSettingsRow(
            icon: TikumIcons.bell,
            label: 'Session updates',
            description:
                'Join requests and answers, changes, price changes, '
                'cancellations, low sign-ups',
            trailing: TikumSettingsTrailing.toggle,
            toggleValue: _pushSessionUpdates,
            onChanged: (value) => setState(() => _pushSessionUpdates = value),
          ),
          TikumSettingsRow(
            icon: TikumIcons.chat,
            label: 'Messages',
            trailing: TikumSettingsTrailing.toggle,
            toggleValue: _pushMessages,
            onChanged: (value) => setState(() => _pushMessages = value),
          ),
        ],
      ),
      TikumSettingsSection(
        label: 'Account actions',
        children: [
          TikumSettingsRow(
            icon: TikumIcons.logout,
            label: 'Log out',
            trailing: TikumSettingsTrailing.none,
            onTap: () => _toast('Log out tapped'),
          ),
          TikumSettingsRow(
            icon: TikumIcons.trash,
            label: 'Delete account',
            trailing: TikumSettingsTrailing.none,
            tone: TikumTone.alert,
            onTap: () => _toast('Delete account tapped'),
          ),
        ],
      ),
      _caption('profile pass'),
      TikumProfilePass(
        initials: 'AW',
        name: 'Alvin Wijaya',
        username: '@alvin',
        onEditProfile: () => _toast('Edit profile tapped'),
        onShareProfile: () => _toast('Share profile tapped'),
        stats: const [
          ('24 of 24', 'attended'),
          ('3', 'hosted'),
          ('38', 'friends'),
        ],
        onStatTap: (index) => _toast('Stat $index tapped'),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Components'),
      body: ListView(
        padding: TikumInsets.page.copyWith(top: TikumSpace.lg),
        children: [
          ..._coloursSection(),
          ..._textSection(),
          ..._iconsSection(),
          ..._buttonsSection(),
          ..._inputsSection(),
          ..._labelsSection(),
          ..._feedbackSection(),
          ..._barsSection(),
          ..._sessionWidgetsSection(),
          ..._hostWidgetsSection(),
          ..._chatWidgetsSection(),
          ..._profileWidgetsSection(),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.name, this.color);

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: context.colors.borderStrong),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(name, style: TikumText.body13Medium)),
        Text(
          _hex(color),
          style: TikumText.mono11.copyWith(color: context.colors.inkMuted),
        ),
      ],
    );
  }
}

class _IconCell extends StatelessWidget {
  const _IconCell(this.icon);

  final TikumIcons icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 88,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TikumIcon(icon),
          const SizedBox(height: 4),
          Text(
            icon.asset,
            textAlign: TextAlign.center,
            style: TikumText.mono11,
          ),
        ],
      ),
    );
  }
}
