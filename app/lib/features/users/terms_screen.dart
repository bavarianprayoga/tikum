import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';

const String _intro =
    "Tikum is a student project for finding people to do activities with. It's "
    'free and handles no payments: hosts collect any fee outside the app.';

/// (title, body) per section.
const List<(String, String)> _terms = [
  (
    'Your account',
    'You sign in with email or Google. Other users see your name, username, '
        'photo, interests, when you joined, your friend count, the sessions '
        "you're hosting and your attendance record (sessions hosted and "
        'attended). Your email and home area stay private.',
  ),
  (
    'What we store',
    'Your sessions, messages, photos and videos, friends, reports and '
        'notification settings are stored on Supabase. We read your location '
        'only if you allow it, to measure distances, and never track it.',
  ),
  (
    'Notifications',
    'Push notifications go through Firebase Cloud Messaging. You can turn '
        'each kind off in Settings.',
  ),
  (
    'Safety',
    'You can report sessions, messages and users, and block anyone. '
        "Don't share personal or payment details in chats.",
  ),
  (
    'Deleting your account',
    'Settings → Delete account cancels the upcoming sessions you host, takes '
        'you out of the ones you joined, and anonymises your profile.',
  ),
  ('Contact', 'Questions go to the address under Help → Contact us.'),
];

/// Terms & privacy policy ('/settings/terms'). Not in Figma: built from the
/// existing system.
class TermsScreen extends StatelessWidget {
  const TermsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(
        title: 'Terms & privacy policy',
        subtitle: 'Updated 8 December 2026',
      ),
      body: SingleChildScrollView(
        padding: TikumInsets.page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _intro,
              style: TikumText.body14.copyWith(
                color: context.colors.inkMuted,
                height: 1.55,
              ),
            ),
            for (final (title, body) in _terms) ...[
              const SizedBox(height: TikumSpace.xl),
              _Section(title: title, body: body),
            ],
            const SizedBox(height: TikumSpace.xl),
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

/// Title (PJS SemiBold 16) and body (PJS Regular 14 Ink muted).
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(title, style: TikumText.title16)),
        const SizedBox(height: TikumSpace.sm),
        Text(
          body,
          style: TikumText.body14.copyWith(
            color: context.colors.inkMuted,
            height: 1.55,
          ),
        ),
      ],
    );
  }
}
