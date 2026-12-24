import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/widgets/undo_toasts.dart';

/// One request can appear in Friends, Notifications and a profile. Hide
/// it everywhere until Undo, failure or a fresh answer from the API.
final friendRemovalsProvider = NotifierProvider<FriendRemovals, Set<String>>(
  FriendRemovals.new,
);

class FriendRemovals extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.watch(apiProvider);
    return const {};
  }

  /// Declines the request [id] once Undo is gone. DELETE can't distinguish
  /// an accepted friendship from a request, so don't offer Accept while it
  /// waits.
  Future<bool> remove(UndoToasts owner, String id) async {
    if (state.contains(id)) return false;
    final current = ref;
    final actions = current.read(socialActionsProvider);
    state = {...state, id};
    try {
      final sent = await owner.deferWithUndo(
        'Friend request declined',
        () => actions.declineOrRemoveFriend(id),
      );
      if (!sent || !current.mounted) return sent;

      // Invalidation keeps the old rows visible during refresh. Only
      // wait for lists already loaded, and don't treat a failed GET as
      // a failed DELETE.
      final notices = notificationsProvider('friends');
      await Future.wait([
        if (current.read(friendRequestsProvider.exists))
          current.read(friendRequestsProvider.future),
        if (current.read(notices.exists)) current.read(notices.future),
      ]).then<void>((_) {}, onError: (Object _) {});
      return true;
    } finally {
      if (current.mounted) state = {...state}..remove(id);
    }
  }
}
