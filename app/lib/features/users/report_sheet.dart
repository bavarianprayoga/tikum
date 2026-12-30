import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';

/// Toast after a report was sent.
const String reportSentMessage =
    "Report sent. We'll review it within 24 hours.";

/// What is reported: a session (9l), a chat message (12h) or a person, from
/// their profile or as a session's host (9g).
enum ReportKind { session, message, user }

/// What a block does, as the block dialogs and Report's "Also block" say it
/// (social.md § Blocks apply everywhere): no direct messages from them, and
/// neither sees the other's sessions; shared group and session chats stay.
const String blockEffectMessage =
    "They can't message you, and you won't see each other's sessions. Group "
    'and session chats stay as they are.';

const String blockDialogMessage =
    '$blockEffectMessage You can unblock them in Settings.';

/// "Block Bima?" over a chat that stays open. Without a [userId] (a deleted
/// account) Block only closes the dialog.
void confirmBlock(
  BuildContext context,
  WidgetRef ref,
  String? userId,
  String name,
) {
  showTikumDialog<void>(
    context,
    builder: (dialogContext) => TikumDialog(
      title: 'Block $name?',
      body: blockDialogMessage,
      confirmLabel: 'Block',
      onConfirm: () async {
        Navigator.of(dialogContext).pop();
        if (userId == null) return;
        try {
          await ref.read(socialActionsProvider).block(userId);
        } on TikumApiException catch (e) {
          if (context.mounted) showTikumToast(context, e.message);
          return;
        }
        if (context.mounted) showTikumToast(context, '$name blocked');
      },
    ),
  );
}

/// The thing a report is about. [id] is the user id, the session id or the
/// message id; [name] is the first name of the person behind it (host,
/// sender, profile), used in the sheet texts.
class ReportTarget {
  const ReportTarget.session({required String sessionId, required this.name})
    : kind = ReportKind.session,
      id = sessionId,
      senderId = null;

  const ReportTarget.message({
    required String messageId,
    required String this.senderId,
    required this.name,
  }) : kind = ReportKind.message,
       id = messageId;

  const ReportTarget.user({required String userId, required this.name})
    : kind = ReportKind.user,
      id = userId,
      senderId = null;

  final ReportKind kind;
  final String id;
  final String name;

  /// A message's sender, blocked by "Also block": POST /reports takes
  /// `block_user` on user reports only (social.md).
  final String? senderId;
}

/// A reason's label and the `reason` code POST /reports takes for it
/// (social.md § POST /reports).
typedef _Reason = ({String label, String code});

const List<_Reason> _personReasons = [
  (label: "Didn't show up or cancelled last minute", code: 'no_show'),
  (
    label: 'Asked for more than the listed fee',
    code: 'asked_for_more_than_listed_fee',
  ),
  (
    label: 'Harassment or unsafe behaviour',
    code: 'harassment_or_unsafe_behaviour',
  ),
  (
    label: 'Session details were misleading',
    code: 'misleading_session_details',
  ),
  (label: 'Something else', code: 'something_else'),
];

const List<_Reason> _sessionReasons = [
  (label: 'Session details are misleading or fake', code: 'misleading_or_fake'),
  (label: 'Spam or advertising', code: 'spam_or_advertising'),
  (label: 'Unsafe or illegal activity', code: 'unsafe_or_illegal'),
  (label: 'Wrong category', code: 'wrong_category'),
  (label: 'Something else', code: 'something_else'),
];

const List<_Reason> _messageReasons = [
  (label: 'Sexual or violent content', code: 'sexual_or_violent_content'),
  (label: 'Spam or scam', code: 'spam_or_scam'),
  (
    label: 'Harassment or unsafe behaviour',
    code: 'harassment_or_unsafe_behaviour',
  ),
  (
    label: 'Asks for personal or payment details',
    code: 'asks_for_personal_or_payment_details',
  ),
  (label: 'Something else', code: 'something_else'),
];

/// Opens the report sheet for [target]. Submit sends POST /reports and
/// shows [reportSentMessage].
Future<void> showReportSheet(
  BuildContext context,
  WidgetRef ref, {
  required ReportTarget target,
}) async {
  final actions = ref.read(socialActionsProvider);
  final sent = await showTikumSheet<bool>(
    context,
    builder: (_) => ReportSheet(target: target, actions: actions),
  );
  if (sent == true && context.mounted) {
    showTikumToast(context, reportSentMessage);
  }
}

/// TikumSheet-style body with scrolling fields above Cancel and Submit.
/// Pops true once the report was sent and Submit has shown its check.
class ReportSheet extends StatefulWidget {
  const ReportSheet({super.key, required this.target, required this.actions});

  final ReportTarget target;
  final SocialActions actions;

  @override
  State<ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<ReportSheet> {
  final TextEditingController _details = TextEditingController();
  _Reason? _reason;
  bool _toggle = false;
  bool _sending = false;

  /// Sent: Submit shows its check before the sheet closes.
  bool _sent = false;

  /// The API's refusal, shown above Submit: a toast would be painted under
  /// the sheet.
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  ReportTarget get _t => widget.target;

  String get _title => switch (_t.kind) {
    ReportKind.session => 'Report this session',
    ReportKind.message => 'Report message',
    _ => 'Report ${_t.name}',
  };

  String get _subtitle => switch (_t.kind) {
    ReportKind.session => "The host won't know it was you",
    _ => "${_t.name} won't know it was you",
  };

  List<_Reason> get _reasons => switch (_t.kind) {
    ReportKind.session => _sessionReasons,
    ReportKind.message => _messageReasons,
    _ => _personReasons,
  };

  String get _detailsHint => switch (_t.kind) {
    ReportKind.message => "What's wrong with this message?",
    ReportKind.session => "What's wrong with this session?",
    _ => 'What happened?',
  };

  String get _toggleLabel => _t.kind == ReportKind.session
      ? 'Hide this session'
      : 'Also block ${_t.name}';

  String get _toggleDescription => _t.kind == ReportKind.session
      ? "You won't see it in Home or Discover again"
      : blockEffectMessage;

  Future<void> _submit() async {
    final reason = _reason;
    if (reason == null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    final details = _details.text.trim();
    final isSession = _t.kind == ReportKind.session;
    try {
      await widget.actions.report(
        reason: reason.code,
        details: details.isEmpty ? null : details,
        messageId: _t.kind == ReportKind.message ? _t.id : null,
        sessionId: isSession ? _t.id : null,
        userId: _t.kind == ReportKind.user ? _t.id : null,
        alsoBlock: !isSession && _toggle,
        blockUserId: _t.senderId,
        hideSession: isSession && _toggle,
      );
      if (!mounted) return;
      setState(() => _sent = true);
      await Future<void>.delayed(TikumMotion.doneHold);
      // A sheet dismissed during the hold may still be animating out.
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      Navigator.of(context).pop(true);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final canSubmit = _reason != null && !_sending;

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.9),
        child: Material(
          color: context.colors.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(vertical: TikumSpace.sm),
                child: TikumSheetHandle(),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: TikumInsets.pageAboveBar,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: TikumSpace.lg,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: TikumSpace.xs,
                        children: [
                          Text(_title, style: TikumText.title18Bold),
                          Text(
                            _subtitle,
                            style: TikumText.body13.copyWith(
                              color: context.colors.inkMuted,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final reason in _reasons)
                            TikumRadioRow(
                              label: reason.label,
                              selected: _reason == reason,
                              onTap: () => setState(() => _reason = reason),
                            ),
                        ],
                      ),
                      TikumTextField(
                        label: 'Details (optional)',
                        hint: _detailsHint,
                        controller: _details,
                        multiline: true,
                        maxLength: 500,
                      ),
                      TikumToggleRow(
                        label: _toggleLabel,
                        description: _toggleDescription,
                        value: _toggle,
                        onChanged: (v) => setState(() => _toggle = v),
                      ),
                    ],
                  ),
                ),
              ),
              if (_error case final error?)
                Padding(
                  padding: TikumInsets.pageAboveBar,
                  child: TikumErrorLine(error),
                ),
              TikumActionBar(
                secondaryLabel: 'Cancel',
                onSecondary: () => Navigator.of(context).pop(false),
                primaryLabel: 'Send report',
                primaryFlex: 3,
                secondaryFlex: 2,
                onPrimary: canSubmit ? _submit : null,
                primaryBusy: _sending && !_sent,
                primaryDone: _sent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
