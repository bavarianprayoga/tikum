import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/feedback.dart' show showTikumToast;
import '../../core/widgets/icon.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/profile_widgets.dart';

/// (question, answer) pairs shown under "Common questions".
const List<(String, String)> _questions = [
  (
    'How does joining work?',
    'Open sessions confirm you right away. Request sessions wait for the '
        "host to approve you. Friend-only sessions are for the host's friends.",
  ),
  (
    'What is the confirmation deadline?',
    "The deadline is the last moment to join. If the minimum isn't reached "
        'by then, the host reschedules or cancels, or the session cancels '
        'itself when auto-cancel is on. You can leave until the session '
        'starts by telling the host why.',
  ),
  (
    'How does Split total work?',
    'The host enters the total cost and it is divided by the people who '
        'join. The range on the card goes from the price at maximum to the '
        'price at minimum, so the price drops as more people join and rises '
        'if someone leaves.',
  ),
  (
    'What happens when a session is rescheduled?',
    'A new session is created and the old one is marked Rescheduled, with '
        'its chat archived. Everyone who joined gets an invitation to the new '
        'time and decides again.',
  ),
  (
    'Do I pay in the app?',
    'No. Tikum shows the fee, and you pay the host directly at or before '
        'the session.',
  ),
  (
    'How do I report someone?',
    'Use Report on the session, on a chat message or on their profile. '
        "They won't know who reported, and you can block them at the same "
        'time.',
  ),
];

/// The address behind "Contact us" (`CONTACT_EMAIL`); tests override it.
final contactEmailProvider = Provider<String>((ref) => Env.contactEmail);

/// Help ('/settings/help'). Not in Figma: built from the existing system.
/// Common questions (one open at a time) and a Contact us row.
class HelpScreen extends ConsumerStatefulWidget {
  const HelpScreen({super.key});

  @override
  ConsumerState<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends ConsumerState<HelpScreen> {
  /// Index of the open question, null = all closed.
  int? _open;

  /// Opens the mail app; without one, shows the address to copy.
  Future<void> _writeTo(String address) async {
    final opened = await launchUrl(Uri(scheme: 'mailto', path: address))
        .catchError((Object _) => false);
    if (!opened && mounted) showTikumToast(context, 'Write to $address');
  }

  @override
  Widget build(BuildContext context) {
    final contact = ref.watch(contactEmailProvider);
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Help & feedback'),
      body: ListView(
        padding: TikumInsets.page.copyWith(top: 0),
        children: [
          Semantics(
            header: true,
            child: const TikumSectionHeader('Common questions'),
          ),
          for (final (i, (question, answer)) in _questions.indexed)
            _QuestionRow(
              question: question,
              answer: answer,
              open: _open == i,
              onTap: () => setState(() => _open = _open == i ? null : i),
            ),
          if (contact.isNotEmpty) ...[
            const SizedBox(height: TikumSpace.xl),
            TikumSettingsRow(
              icon: TikumIcons.mail,
              label: 'Contact us',
              onTap: () => _writeTo(contact),
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: TikumSpace.xl),
            child: Center(
              child: Text(
                'Tikum 1.0.0',
                textAlign: TextAlign.center,
                style: TikumText.mono11.copyWith(
                  color: context.colors.inkSubtle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Expandable question in the TikumSettingsRow look: help icon, question
/// and a chevron that turns 90 degrees when open; the answer shows below,
/// aligned under the question text.
class _QuestionRow extends StatelessWidget {
  const _QuestionRow({
    required this.question,
    required this.answer,
    required this.open,
    required this.onTap,
  });

  final String question;
  final String answer;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = TikumMotion.of(context, TikumMotion.short);
    final header = Semantics(
      button: true,
      expanded: open,
      label: question,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: TikumSpace.md),
              child: Row(
                children: [
                  const TikumIcon(TikumIcons.help, size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(question, style: TikumText.body15Medium),
                  ),
                  const SizedBox(width: 12),
                  AnimatedRotation(
                    turns: open ? 0.25 : 0,
                    duration: duration,
                    curve: Curves.easeOut,
                    child: TikumIcon(
                      TikumIcons.chevronRight,
                      size: 18,
                      color: context.colors.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.colors.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          TikumAnimatedSize(
            duration: duration,
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: open
                ? Padding(
                    padding: const EdgeInsets.only(
                      left: TikumSpace.xxl,
                      bottom: TikumSpace.md,
                    ),
                    child: Text(
                      answer,
                      style: TikumText.body14.copyWith(
                        color: context.colors.inkMuted,
                        height: 1.5,
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}
