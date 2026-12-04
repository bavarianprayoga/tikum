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
/// the create form directly when there are no drafts.
Future<void> showCreateEntry(BuildContext context, WidgetRef ref) async {
  final router = GoRouter.of(context);
  List<Session> drafts;
  try {
    drafts = await ref.read(draftsProvider.future);
  } on Object {
    drafts = const [];
  }
  if (!context.mounted) return;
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
      onDelete: (draft) => _deleteDraft(context, actions, draft),
    ),
  );
}

Future<void> _deleteDraft(
  BuildContext context,
  HostActions actions,
  Session draft,
) async {
  try {
    // DELETE answers 204: Undo posts the draft again from its own fields.
    final body = draft.toBody();
    await actions.deleteDraft(draft.id);
    if (!context.mounted) return;
    showTikumToast(
      context,
      'Draft deleted',
      actionLabel: 'Undo',
      onAction: () => actions.restoreDraft(body),
    );
  } on TikumApiException catch (e) {
    if (!context.mounted) return;
    showTikumToast(context, e.message);
  }
}

class _CreateEntrySheet extends ConsumerWidget {
  const _CreateEntrySheet({
    required this.onNew,
    required this.onOpen,
    required this.onDelete,
  });

  final VoidCallback onNew;
  final ValueChanged<String> onOpen;
  final ValueChanged<Session> onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drafts = ref.watch(draftsProvider).value ?? const <Session>[];

    return TikumSheet(
      showCancel: false,
      children: [
        const SizedBox(height: 8),
        TikumButton(
          label: 'New session',
          onPressed: () {
            Navigator.of(context).pop();
            onNew();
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
                        onOpen(drafts[i].id);
                      },
                      onDelete: () => onDelete(drafts[i]),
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
