import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart' show draftMetaLabel;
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
  var drafts = const <Session>[];
  // A second tap on the tab while the drafts load would open a second
  // sheet. Only the load is guarded: the sheet then covers the tab bar.
  final first = await runOnce(() async {
    try {
      drafts = await ref.read(draftsProvider.future);
    } on Object {
      // Opens the form, as with no drafts.
    }
  });
  onLoaded?.call();
  if (!first || !context.mounted) return;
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
      // it. DELETE answers 204: Undo posts the draft again from its fields.
      onDeleted: (body) {
        if (!context.mounted) return;
        showTikumToast(
          context,
          'Draft deleted',
          actionLabel: 'Undo',
          onAction: () => actions.restoreDraft(body),
        );
      },
    ),
  );
}

class _CreateEntrySheet extends ConsumerStatefulWidget {
  const _CreateEntrySheet({
    required this.onNew,
    required this.onOpen,
    required this.onDeleted,
  });

  final VoidCallback onNew;
  final ValueChanged<String> onOpen;

  /// After a delete, with the deleted draft's body for Undo.
  final ValueChanged<Map<String, Object?>> onDeleted;

  @override
  ConsumerState<_CreateEntrySheet> createState() => _CreateEntrySheetState();
}

class _CreateEntrySheetState extends ConsumerState<_CreateEntrySheet> {
  String? _error;

  Future<void> _delete(Session draft) async {
    final body = draft.toBody();
    final onDeleted = widget.onDeleted;
    setState(() => _error = null);
    try {
      await ref.read(hostActionsProvider).deleteDraft(draft.id);
    } on TikumApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    }
    // Undo is offered even if the sheet was dismissed meanwhile.
    if (mounted) Navigator.of(context).pop();
    onDeleted(body);
  }

  @override
  Widget build(BuildContext context) {
    final drafts = ref.watch(draftsProvider).value ?? const <Session>[];

    return TikumSheet(
      showCancel: false,
      children: [
        const SizedBox(height: 8),
        TikumButton(
          label: 'New session',
          onPressed: () {
            Navigator.of(context).pop();
            widget.onNew();
          },
        ),
        if (drafts.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Drafts',
            style: TikumText.body12Medium.copyWith(
              color: context.colors.inkMuted,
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
                      meta: draftMetaLabel(drafts[i]),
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
        if (_error case final error?) TikumErrorLine(error),
      ],
    );
  }
}
