import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';

import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/labels.dart';
import '../../core/widgets/ticket.dart';

/// (question, answer) pairs shown under "Common questions".
const List<(String, String)> _questions = [
  (
    'How does joining work?',
    'Open sessions confirm you right away. Request sessions wait for the '
        "host to approve you. Friend-only sessions are for the host's friends.",
  ),
  (
    'What is the confirmation deadline?',
    'You can leave a session until its confirmation deadline. After that, '
        "message the host if you can't make it. If the minimum isn't reached "
        'by the deadline, the host reschedules or cancels, or the session '
        'cancels itself when auto-cancel is on.',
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

const List<String> _topics = ['Bug', 'Idea', 'Other'];

const String feedbackSentMessage = 'Thanks, we read every message.';

/// Minimum message length (trimmed) before "Send feedback" is enabled.
const int _minFeedbackLength = 10;

/// Help & feedback ('/settings/help'). Not in Figma: built from the existing
/// system. Common questions (one open at a time) and a feedback card.
class HelpScreen extends ConsumerStatefulWidget {
  const HelpScreen({super.key});

  @override
  ConsumerState<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends ConsumerState<HelpScreen> {
  final TextEditingController _message = TextEditingController();
  bool _sending = false;

  /// Index of the open question, null = all closed.
  int? _open;

  /// Selected topic, default Idea.
  int _topic = 1;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  bool get _canSend => _message.text.trim().length >= _minFeedbackLength;

  /// POST /feedback; the text stays until it is really sent.
  Future<void> _send() async {
    if (!_canSend || _sending) return;
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      await ref
          .read(settingsActionsProvider)
          .sendFeedback(_topics[_topic], _message.text.trim());
      if (!mounted) return;
      _message.clear();
      showTikumToast(context, feedbackSentMessage);
    } on TikumApiException catch (e) {
      if (mounted) showTikumToast(context, e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _feedbackCard() {
    return Material(
      color: context.colors.surface,
      borderRadius: const BorderRadius.all(Radius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Semantics(
                  header: true,
                  child: const Text(
                    'Tell us what to improve',
                    style: TikumText.title16,
                  ),
                ),
                Text(
                  'We read every message.',
                  style: TikumText.body13.copyWith(
                    color: context.colors.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const TikumPerforation(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                TikumSegmentedControl(
                  segments: _topics,
                  selectedIndex: _topic,
                  onChanged: (i) => setState(() => _topic = i),
                ),
                TikumTextField(
                  label: 'Your message',
                  hint: 'What happened, or what would you like?',
                  controller: _message,
                  multiline: true,
                  onChanged: (_) => setState(() {}),
                ),
                TikumButton(
                  label: 'Send feedback',
                  onPressed: _canSend && !_sending ? _send : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const TikumPageHeader(title: 'Help & feedback'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Semantics(
            header: true,
            child: const TikumSectionHeader('Common questions'),
          ),
          const SizedBox(height: 4),
          for (final (i, (question, answer)) in _questions.indexed)
            _QuestionRow(
              question: question,
              answer: answer,
              open: _open == i,
              onTap: () => setState(() => _open = _open == i ? null : i),
            ),
          const SizedBox(height: 24),
          _feedbackCard(),
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Center(
              child: Text(
                'Tikum 1.0.0 · sample build',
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

  static const _duration = Duration(milliseconds: 150);

  @override
  Widget build(BuildContext context) {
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
              padding: const EdgeInsets.symmetric(vertical: 11),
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
                    duration: _duration,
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
          AnimatedSize(
            duration: _duration,
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: open
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(32, 0, 0, 14),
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
