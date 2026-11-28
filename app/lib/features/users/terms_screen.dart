import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';

/// (title, body) per Terms section, numbered from 01.
const List<(String, String)> _terms = [
  (
    'Using Tikum',
    'Tikum helps you find people for shared activities. Be honest about who '
        'you are and what you plan.',
  ),
  (
    'Hosting a session',
    'Hosts describe the time, place, fee and limits accurately and keep '
        'participants informed of changes.',
  ),
  (
    'Joining and leaving',
    'Join only what you plan to attend. Leave before the confirmation '
        'deadline if your plans change.',
  ),
  (
    'Payments',
    'Payments happen outside Tikum, between participants and the host. '
        'Tikum does not hold or refund money.',
  ),
  (
    'Safety and reports',
    'Report sessions, messages or people that break these rules. Reports '
        'are anonymous to the person reported.',
  ),
  (
    'Your account',
    'You can change your details in Settings or delete your account at any '
        'time.',
  ),
];

/// (title, body) per Privacy section, numbered from 01.
const List<(String, String)> _privacy = [
  (
    'What we keep',
    'Your profile, interests, the sessions you host or join, your messages '
        'and your settings.',
  ),
  (
    'Who can see it',
    'Other users see your name, username, interests and attendance count. '
        'Session chats are visible only to their members.',
  ),
  (
    'Location',
    'Your location is used only to show distances. When location is off, '
        'your home area is used instead.',
  ),
  (
    'Notifications',
    'You choose which push and email notifications you get in Settings.',
  ),
  (
    'Deleting your account',
    'Deleting your account removes your profile, friends and messages and '
        'cancels the sessions you host.',
  ),
];

const List<String> _changes = [
  'You now get a notice when we act on a report you sent.',
  "Senders of message requests can't see when you read them.",
  'Sessions you hide stay hidden on this device.',
];

/// Terms & privacy policy ('/settings/terms'). Not in Figma: built from the
/// existing system. Placeholder text, marked as such by the first notice.
class TermsScreen extends StatefulWidget {
  const TermsScreen({super.key});

  @override
  State<TermsScreen> createState() => _TermsScreenState();
}

class _TermsScreenState extends State<TermsScreen> {
  /// 0 Terms, 1 Privacy.
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final sections = _tab == 0 ? _terms : _privacy;

    return Scaffold(
      appBar: const TikumPageHeader(
        title: 'Terms & privacy policy',
        subtitle: 'Updated 7 Nov 2025',
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TikumNotice(
              tone: TikumTone.neutral,
              icon: TikumIcons.info,
              title: 'Sample text',
              body:
                  'This prototype shows placeholder terms. The final terms '
                  'will come from the Tikum team.',
            ),
            const SizedBox(height: 24),
            Semantics(
              header: true,
              child: const TikumSectionHeader('What changed'),
            ),
            const SizedBox(height: 8),
            const TikumBulletBox(lines: _changes),
            const SizedBox(height: 24),
            TikumSegmentedControl(
              segments: const ['Terms', 'Privacy'],
              selectedIndex: _tab,
              onChanged: (i) => setState(() => _tab = i),
            ),
            const SizedBox(height: 24),
            for (final (i, (title, body)) in sections.indexed) ...[
              if (i > 0) const SizedBox(height: 24),
              _Section(
                key: ValueKey('terms-$_tab-$i'),
                number: (i + 1).toString().padLeft(2, '0'),
                title: title,
                body: body,
              ),
            ],
            const SizedBox(height: 24),
            Center(
              child: TikumTextButton(
                label: 'Questions? Help & feedback',
                onPressed: () => context.push('/settings/help'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "01" (BC Bold 13 Accent), title (PJS SemiBold 16) and body (PJS Regular
/// 14 Ink muted).
class _Section extends StatelessWidget {
  const _Section({
    super.key,
    required this.number,
    required this.title,
    required this.body,
  });

  final String number;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          number,
          style: TikumText.tag12.copyWith(
            fontSize: 13,
            letterSpacing: 13 * 0.06,
            color: TikumColors.accent,
          ),
        ),
        const SizedBox(height: 4),
        Semantics(
          header: true,
          child: Text(title, style: TikumText.title16),
        ),
        const SizedBox(height: 6),
        Text(
          body,
          style: TikumText.body14.copyWith(
            color: TikumColors.inkMuted,
            height: 1.55,
          ),
        ),
      ],
    );
  }
}
