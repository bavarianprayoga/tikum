import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ParticipantEntry;
import '../../core/motion.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/bars.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/handoff.dart';
import '../../core/widgets/icon.dart';
import '../../core/widgets/rows.dart';
import '../../core/widgets/skeleton.dart';
import 'participant_avatars.dart';

/// Mark attendance: the joined participants A–Z, each checked (= came) by
/// default, with Check all; saved with PUT /sessions/{id}/attendance. Figma
/// 11b still shows Came / No-show toggles; app-structure.md § Who's
/// going wins.
class MarkAttendanceScreen extends ConsumerStatefulWidget {
  const MarkAttendanceScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<MarkAttendanceScreen> createState() =>
      _MarkAttendanceScreenState();
}

class _MarkAttendanceScreenState extends ConsumerState<MarkAttendanceScreen> {
  /// Choices made on this screen (true = Came), by user id.
  final Map<String, bool> _came = {};
  bool _saving = false;

  /// Saved: the button shows its check before the page closes.
  bool _done = false;

  bool _cameOf(ParticipantEntry e) => _came[e.id] ?? e.attended ?? true;

  Future<void> _save(List<ParticipantEntry> people) async {
    setState(() => _saving = true);
    try {
      await ref.read(hostActionsProvider).saveAttendance(widget.sessionId, {
        for (final e in people) e.id: _cameOf(e),
      });
      if (!mounted) return;
      setState(() => _done = true);
      await Future<void>.delayed(TikumMotion.doneHold);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      unawaited(toastAfterLeaving(navigator, 'Attendance saved'));
      unawaited(navigator.maybePop());
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showTikumToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessionAsync = ref.watch(sessionProvider(widget.sessionId));
    final session = sessionAsync.value;
    final async = ref.watch(participantsProvider(widget.sessionId));
    final participants = async.value;
    final people =
        [
          for (final e in participants?.joined ?? const <ParticipantEntry>[])
            if (!e.isHost) e,
        ]..sort(
          (a, b) =>
              a.user.name.toLowerCase().compareTo(b.user.name.toLowerCase()),
        );

    final Widget? body;
    if (session != null && participants != null) {
      body = SingleChildScrollView(
        padding: TikumInsets.pageAboveBar,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TikumNotice(
              tone: TikumTone.neutral,
              icon: TikumIcons.info,
              title: "Uncheck anyone who didn't come",
              body:
                  "No-shows show on people's profiles. You can change them "
                  'until ${dayTimeLabel(session.attendanceClosesAt)}.',
            ),
            const SizedBox(height: TikumSpace.sm),
            if (people.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TikumTextButton(
                  label: 'Check all',
                  onPressed: _saving
                      ? null
                      : () => setState(() {
                          for (final e in people) {
                            _came[e.id] = true;
                          }
                        }),
                ),
              ),
            if (people.isEmpty)
              const TikumEmptyState(
                icon: TikumIcons.users,
                title: 'No one else joined this session',
              ),
            for (final e in people)
              // The whole row ticks. A screen reader still gets the
              // checkbox, which names the person.
              Material(
                key: ValueKey('attendance-${e.id}'),
                type: MaterialType.transparency,
                child: InkWell(
                  excludeFromSemantics: true,
                  onTap: _saving
                      ? null
                      : () => setState(() => _came[e.id] = !_cameOf(e)),
                  child: TikumUserRow(
                    initials: e.user.initials,
                    avatarColor: avatarColorFor(e.id),
                    photoUrl: e.user.photoUrl,
                    name: e.user.name,
                    subtitle: e.subtitle,
                    trailing: Checkbox(
                      value: _cameOf(e),
                      activeColor: context.colors.ink,
                      checkColor: context.colors.onInk,
                      semanticLabel: '${e.user.name} came',
                      onChanged: _saving
                          ? null
                          : (came) =>
                                setState(() => _came[e.id] = came ?? true),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    } else if (async.hasError || sessionAsync.hasError) {
      body = TikumLoadError(
        title: "Couldn't load who's going",
        retrying: async.isLoading || sessionAsync.isLoading,
        onRetry: () {
          if (sessionAsync.hasError) {
            ref.invalidate(sessionProvider(widget.sessionId));
          }
          if (async.hasError) {
            ref.invalidate(participantsProvider(widget.sessionId));
          }
        },
      );
    } else {
      body = null;
    }

    return Scaffold(
      appBar: TikumPageHeader(
        title: 'Attendance',
        subtitle: sessionSubtitle(session),
      ),
      body: TikumHandoff(
        skeleton: const Padding(
          padding: TikumInsets.horizontal,
          child: TikumRowsSkeleton(TikumRowKind.person, title: true),
        ),
        child: body,
      ),
      bottomNavigationBar: TikumActionBar(
        primaryLabel: 'Save attendance',
        onPrimary: session == null || people.isEmpty || _saving
            ? null
            : () => _save(people),
        primaryBusy: _saving && !_done,
        primaryDone: _done,
      ),
    );
  }
}
