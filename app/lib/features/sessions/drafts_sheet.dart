import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show draftMetaFacts;
import '../../core/models/models.dart' show Session;
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/buttons.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/host_widgets.dart';
import '../../core/widgets/labels.dart';

/// The Create tab (Figma 6j): a sheet with "New session" and the drafts, or
/// the create form directly when there are no drafts. [onLoaded] runs once
/// the drafts have loaded (or failed to), just before the sheet or form
/// opens.
Future<void> showCreateEntry(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onLoaded,
}) async {
  final router = GoRouter.of(context);
  final origin = router.routerDelegate.currentConfiguration;
  final deleting = ref.read(_deletingProvider);
  var drafts = const <Session>[];
  // A second tap on the tab while the drafts load would open a second
  // sheet. Only the load is guarded: the sheet then covers the tab bar.
  final first = await runOnce(() async {
    try {
      drafts = [
        for (final d in await readAnswer(ref, draftsProvider.future))
          if (!deleting.contains(d.id)) d,
      ];
    } on Object {
      // Opens the form, as with no drafts. The next tap asks again.
      if (context.mounted) ref.invalidate(draftsProvider);
    }
  }, key: 'create-entry');
  onLoaded?.call();
  if (!first || !context.mounted) return;
  // Another tab or detail won the race with the drafts request.
  if (router.routerDelegate.currentConfiguration != origin ||
      ModalRoute.isCurrentOf(context) == false) {
    return;
  }
  if (drafts.isEmpty) {
    router.push('/create/new');
    return;
  }
  final actions = ref.read(hostActionsProvider);
  await showTikumSheet<void>(
    context,
    builder: (_) => _CreateEntrySheet(
      onNew: () => router.push('/create/new'),
      onOpen: (id) => router.push(
        Uri(path: '/create/new', queryParameters: {'draft': id}).toString(),
      ),
      // The sheet closes after a delete, so the toast isn't hidden behind
      // it.
      onDeleted: (id) => _deleteAfterUndo(context, actions, deleting, id),
    ),
  );
}

/// Drafts whose Undo toast is showing; the sheet leaves them out. Per
/// scope, so a sign-out (a new scope) starts without them.
final _deletingProvider = Provider<Set<String>>((ref) => <String>{});

/// DELETE /sessions/{id} once the Undo toast closes without Undo, as
/// unsending a message waits: the API deletes the cover with the draft
/// (storage.md), so Undo keeps the draft itself, id and cover included,
/// instead of posting a copy. A refused DELETE says so in a toast.
Future<void> _deleteAfterUndo(
  BuildContext context,
  HostActions actions,
  Set<String> deleting,
  String id,
) async {
  deleting.add(id);
  try {
    if (context.mounted) {
      final closed = await showTikumToast(
        context,
        'Draft deleted',
        actionLabel: 'Undo',
        onAction: () {},
      );
      if (closed == SnackBarClosedReason.action) return;
    }
    await actions.deleteDraft(id);
  } on TikumApiException catch (e) {
    if (context.mounted) showTikumToast(context, e.message);
  } finally {
    deleting.remove(id);
  }
}

class _CreateEntrySheet extends ConsumerStatefulWidget {
  const _CreateEntrySheet({
    required this.onNew,
    required this.onOpen,
    required this.onDeleted,
  });

  final VoidCallback onNew;
  final ValueChanged<String> onOpen;

  /// After a delete tap, with the draft's id: it's deleted once Undo passes.
  final ValueChanged<String> onDeleted;

  @override
  ConsumerState<_CreateEntrySheet> createState() => _CreateEntrySheetState();
}

class _CreateEntrySheetState extends ConsumerState<_CreateEntrySheet> {
  void _delete(Session draft) {
    Navigator.of(context).pop();
    widget.onDeleted(draft.id);
  }

  @override
  Widget build(BuildContext context) {
    final drafts = [
      for (final d in ref.watch(draftsProvider).value ?? const <Session>[])
        if (!ref.read(_deletingProvider).contains(d.id)) d,
    ];

    return TikumSheet(
      showCancel: false,
      children: [
        TikumButton(
          label: 'New session',
          onPressed: () {
            Navigator.of(context).pop();
            widget.onNew();
          },
        ),
        if (drafts.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: TikumSpace.lg),
            child: Text(
              'Drafts',
              style: TikumText.body12Medium.copyWith(
                color: context.colors.inkMuted,
              ),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.5,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < drafts.length; i++) ...[
                    if (i > 0) const TikumDivider(),
                    TikumDraftRow(
                      key: ValueKey(drafts[i].id),
                      title: drafts[i].displayName,
                      meta: draftMetaFacts(drafts[i]),
                      swatchColor: drafts[i].hasCategory
                          ? TikumColors.category(drafts[i].category.slug)
                          : null,
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onOpen(drafts[i].id);
                      },
                      onDelete: () => _delete(drafts[i]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
