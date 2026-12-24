import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/models/models.dart' show ParticipantEntry, Session;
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
/// 11b still shows Came / No-show toggles; app-structure.md § Manage
/// participants wins.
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

  /// "Attended 7 of 9, will be 7 of 10" for a new no-show. The record of
  /// someone marked before already counts this session: a saved no-show
  /// changes nothing, and a saved "came" turns into one.
  String _subtitle(ParticipantEntry e) {
    if (_cameOf(e) || e.attended == false) return e.subtitle;
    final attended = e.user.attendedCount;
    final recorded = e.user.recordedCount;
    if (attended == null || recorded == null) return e.subtitle;
    final (newAttended, newRecorded) = e.attended == null
        ? (attended, recorded + 1)
        : (attended - 1, recorded);
    return 'Attended $attended of $recorded, will be $newAttended of '
        '$newRecorded';
  }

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
      unawaited(
        toastAfterLeaving(
          navigator,
          'Attendance saved. You can change it for 48 hours.',
        ),
      );
      unawaited(navigator.maybePop());
    } on TikumApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showTikumToast(context, e.message);
    }
  }

  String? _headerSubtitle(Session? s) {
    if (s == null) return null;
    final verb = s.isEnded ? 'ended' : 'ends';
    return '${s.name} · $verb ${timeLabel(s.endTime)}';
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider(widget.sessionId)).value;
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
    if (participants != null) {
      body = SingleChildScrollView(
        padding: TikumInsets.pageAboveBar,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TikumNotice(
              tone: TikumTone.neutral,
              icon: TikumIcons.info,
              title: "Uncheck anyone who didn't come",
              body:
                  "No-shows show on people's profiles. You can change "
                  'them for 48 hours.',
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
                    subtitle: _subtitle(e),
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
    } else if (async.hasError) {
      body = TikumLoadError(
        title: "Couldn't load who's going",
        retrying: async.isLoading,
        onRetry: () => ref.invalidate(participantsProvider(widget.sessionId)),
      );
    } else {
      body = null;
    }

    return Scaffold(
      appBar: TikumPageHeader(
        title: 'Attendance',
        subtitle: _headerSubtitle(session),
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
        onPrimary: participants == null || people.isEmpty || _saving
            ? null
            : () => _save(people),
        primaryBusy: _saving && !_done,
        primaryDone: _done,
      ),
    );
  }
}
