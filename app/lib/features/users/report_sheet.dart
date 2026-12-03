import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/inputs.dart';
import '../../core/widgets/rows.dart';

/// Toast after a report was sent.
const String reportSentMessage =
    "Report sent. Thanks, we'll review it within 24 hours.";

/// What is reported: a session's host (9g), a session (9l), a chat message
/// (12h) or a person from their profile.
enum ReportKind { host, session, message, user }

/// The thing a report is about. [id] is the user id (host, user), the
/// session id or the message id; [name] is the first name of the person
/// behind it (host, sender, profile), used in the sheet texts.
class ReportTarget {
  const ReportTarget.host({required String userId, required this.name})
    : kind = ReportKind.host,
      id = userId;

  const ReportTarget.session({required String sessionId, required this.name})
    : kind = ReportKind.session,
      id = sessionId;

  const ReportTarget.message({required String messageId, required this.name})
    : kind = ReportKind.message,
      id = messageId;

  const ReportTarget.user({required String userId, required this.name})
    : kind = ReportKind.user,
      id = userId;

  final ReportKind kind;
  final String id;
  final String name;
}

const List<String> _personReasons = [
  "Didn't show up or cancelled last minute",
  'Asked for more than the listed fee',
  'Harassment or unsafe behaviour',
  'Session details were misleading',
  'Something else',
];

const List<String> _sessionReasons = [
  'Session details are misleading or fake',
  'Spam or advertising',
  'Unsafe or illegal activity',
  'Wrong category',
  'Something else',
];

const List<String> _messageReasons = [
  'Sexual or violent content',
  'Spam or scam',
  'Harassment or unsafe behaviour',
  'Asks for personal or payment details',
  'Something else',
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

/// TikumSheet-style body: title, reasons, details, toggle, Submit / Cancel.
/// Pops true once the report was sent.
class ReportSheet extends StatefulWidget {
  const ReportSheet({super.key, required this.target, required this.actions});

  final ReportTarget target;
  final SocialActions actions;

  @override
  State<ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<ReportSheet> {
  final TextEditingController _details = TextEditingController();
  String? _reason;
  bool _toggle = false;
  bool _sending = false;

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
    ReportKind.session => "The host won't know who reported.",
    _ => "${_t.name} won't know who reported.",
  };

  List<String> get _reasons => switch (_t.kind) {
    ReportKind.session => _sessionReasons,
    ReportKind.message => _messageReasons,
    _ => _personReasons,
  };

  String get _detailsHint => switch (_t.kind) {
    ReportKind.message => 'Add anything that helps us review this message.',
    ReportKind.session => 'Add anything that helps us review this session.',
    _ => 'Add anything that helps us review this report.',
  };

  String get _toggleLabel => _t.kind == ReportKind.session
      ? 'Hide this session'
      : 'Also block ${_t.name}';

  String get _toggleDescription => _t.kind == ReportKind.session
      ? "It won't appear in your Home or Discover again."
      : "You won't see each other's sessions or messages.";

  Future<void> _submit() async {
    final reason = _reason;
    if (reason == null) return;
    setState(() => _sending = true);
    final details = _details.text.trim();
    final isSession = _t.kind == ReportKind.session;
    try {
      await widget.actions.report(
        reason: reason,
        details: details.isEmpty ? null : details,
        messageId: _t.kind == ReportKind.message ? _t.id : null,
        sessionId: isSession ? _t.id : null,
        userId: (_t.kind == ReportKind.host || _t.kind == ReportKind.user)
            ? _t.id
            : null,
        alsoBlock: !isSession && _toggle,
        hideSession: isSession && _toggle,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      showTikumToast(context, e.message);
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
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, 10, 16, 28 + media.padding.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.colors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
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
                        label: reason,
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
                ),
                TikumToggleRow(
                  label: _toggleLabel,
                  description: _toggleDescription,
                  value: _toggle,
                  onChanged: (v) => setState(() => _toggle = v),
                ),
                TikumButton(
                  label: 'Submit report',
                  onPressed: canSubmit ? _submit : null,
                ),
                TikumButton(
                  label: 'Cancel',
                  variant: TikumButtonVariant.secondary,
                  onPressed: () => Navigator.of(context).pop(false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
