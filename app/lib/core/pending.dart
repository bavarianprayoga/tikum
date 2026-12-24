/// What the user changed that the API's loaded answers don't show yet
/// (architecture.md § Changes before the API answers). Screens show the
/// loaded data with these on top. Kept for the whole app, so another page
/// with the same item agrees and leaving a screen doesn't lose them.
library;

import 'dart:async' show Completer, unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;

import 'api/tikum_api.dart' show apiProvider;
import 'models/profile_summary.dart' show Relationship;

/// Ids of the drafts, friendships (requests too) and messages the user
/// removed.
final removedProvider = NotifierProvider<Removed, Set<String>>(Removed.new);

/// Ids of the messages the user unsent. Apart from [removedProvider]: an
/// unsent message comes back as "This message was unsent".
final unsentProvider = NotifierProvider<Removed, Set<String>>(Removed.new);

/// Ids that hide at once. One comes back on Undo or when its request fails.
/// Once the API has removed it, it stays here: no id is used again, so
/// there is no reload to wait for.
class Removed extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.watch(apiProvider);
    return const {};
  }

  /// Hides [id] and [send]s its removal, which says whether it's removed.
  /// False when it isn't, or when [id] is already going.
  Future<bool> remove(String id, Future<bool> Function() send) async {
    if (state.contains(id)) return false;
    final current = ref;
    state = {...state, id};
    var removed = false;
    try {
      removed = await send();
    } finally {
      if (!removed && current.mounted) state = {...state}..remove(id);
    }
    return removed;
  }
}

/// My reaction on a message, by message id; null for none.
final pendingReactionsProvider =
    NotifierProvider<Pending<String?>, Map<String, String?>>(Pending.new);

/// Whether a chat is pinned or archived for me, by chat id. It's never both.
typedef ChatPlace = ({bool isPinned, bool isArchivedForMe});

final pendingChatPlacesProvider =
    NotifierProvider<Pending<ChatPlace>, Map<String, ChatPlace>>(Pending.new);

/// How I relate to a person, by their id: a request sent or accepted, or an
/// unblock. One that ends is in [removedProvider].
final pendingRelationshipsProvider =
    NotifierProvider<Pending<Relationship>, Map<String, Relationship>>(
      Pending.new,
    );

/// Push notification toggles, by type.
final pendingPushSettingsProvider =
    NotifierProvider<Pending<bool>, Map<String, bool>>(Pending.new);

/// A provider of one API answer.
typedef Loaded = ProviderBase<AsyncValue<Object?>>;

/// Values the user set, by the id of what they belong to, until the answers
/// that show them have loaded again.
class Pending<T> extends Notifier<Map<String, T>> {
  /// The change that owns each id: an earlier one that ends leaves a later
  /// one alone.
  final Map<String, Object> _owners = {};

  @override
  Map<String, T> build() {
    ref.watch(apiProvider);
    _owners.clear();
    return const {};
  }

  /// Shows [value] for [id] while [send] runs, then until those of [shownBy]
  /// that were loaded have loaded again ([send] invalidates them), also when
  /// their page is gone. One that fails to load keeps [value] until it
  /// loads: its old answer is wrong by now. A failed [send] takes [value]
  /// back at once. Done when [send] is.
  Future<void> hold(
    String id,
    T value,
    Future<void> Function() send, {
    required List<Loaded> shownBy,
  }) async {
    final current = ref;
    final change = _owners[id] = Object();
    state = {...state, id: value};
    void end() {
      if (!current.mounted || _owners[id] != change) return;
      _owners.remove(id);
      state = {...state}..remove(id);
    }

    try {
      await send();
    } on Object {
      end();
      rethrow;
    }
    if (!current.mounted) return;
    unawaited(
      Future.wait([
        for (final answer in shownBy)
          if (current.read(answer.exists)) _loaded(current, answer),
      ]).whenComplete(end),
    );
  }

  /// Waits for [answer] to load without an error.
  Future<void> _loaded(Ref ref, Loaded answer) {
    final loaded = Completer<void>();
    // The app listens, not this notifier: it's paused while no page shows
    // its values.
    final sub = ref.container.listen(answer, fireImmediately: true, (_, next) {
      if (next.isLoading || next.hasError || loaded.isCompleted) return;
      loaded.complete();
    });
    ref.onDispose(sub.close);
    return loaded.future.whenComplete(sub.close);
  }
}
