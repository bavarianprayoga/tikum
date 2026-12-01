import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets/bars.dart';
import 'widgets/buttons.dart';
import 'widgets/feedback.dart';
import 'widgets/icon.dart';
import 'widgets/inputs.dart';
import 'widgets/labels.dart';

const _slugs = [
  'sports',
  'games',
  'automotive',
  'food_drinks',
  'entertainment',
  'creative_learning',
  'others',
];

const _colourSwatches = <(String, Color)>[
  ('canvas', TikumColors.canvas),
  ('surface', TikumColors.surface),
  ('surfaceMuted', TikumColors.surfaceMuted),
  ('ink', TikumColors.ink),
  ('inkMuted', TikumColors.inkMuted),
  ('inkSubtle', TikumColors.inkSubtle),
  ('onInk', TikumColors.onInk),
  ('onColor', TikumColors.onColor),
  ('border', TikumColors.border),
  ('borderStrong', TikumColors.borderStrong),
  ('accent', TikumColors.accent),
  ('alert', TikumColors.alert),
  ('alertSubtle', TikumColors.alertSubtle),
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

  @override
  void dispose() {
    _typed.dispose();
    _search.dispose();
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
      style: TikumText.mono11.copyWith(color: TikumColors.inkMuted),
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
      decoration: BoxDecoration(border: Border.all(color: TikumColors.border)),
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
      for (final (name, color) in _colourSwatches) _Swatch(name, color),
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
          unread: true,
          onNotifications: () {},
          onProfile: () {},
        ),
      ),
      _caption('top bar, read'),
      _frame(
        TikumTopBar(title: 'Home', onNotifications: () {}, onProfile: () {}),
      ),
      _caption('top bar, back + past'),
      _frame(
        TikumTopBar(
          title: 'Sessions',
          onBack: () {},
          onPast: () {},
          onNotifications: () {},
          onProfile: () {},
        ),
      ),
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
          onLeading: () {},
          onAction: () {},
        ),
      ),
      for (var i = 0; i < 5; i++) ...[
        _caption('tab bar, currentIndex $i'),
        _frame(TikumTabBar(currentIndex: i, onTap: (_) {})),
      ],
      _caption('tab bar, showHomeDot'),
      _frame(TikumTabBar(currentIndex: 1, showHomeDot: true, onTap: (_) {})),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Components'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ..._coloursSection(),
          ..._textSection(),
          ..._iconsSection(),
          ..._buttonsSection(),
          ..._inputsSection(),
          ..._labelsSection(),
          ..._feedbackSection(),
          ..._barsSection(),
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
            border: Border.all(color: TikumColors.borderStrong),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(name, style: TikumText.body13Medium)),
        Text(
          _hex(color),
          style: TikumText.mono11.copyWith(color: TikumColors.inkMuted),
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
