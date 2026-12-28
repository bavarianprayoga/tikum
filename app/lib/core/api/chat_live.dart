import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// New and changed messages of an open chat (docs/backend/realtime.md):
/// Supabase Realtime Postgres Changes on `public.messages`, and on
/// `public.chat_room_changes` for reactions and reads. The payload is the
/// raw row, so it's only a signal: the screen loads the messages through
/// the API. The same channel carries the typing Broadcast
/// (realtime.md § Typing).
abstract interface class ChatLive {
  /// Calls [onMessage] with the id of each new text message of
  /// [chatRoomId], mine too. Calls [onRoomChange] for everything else: an
  /// edit or unsend, a system message (which changes the room), a change
  /// signal (a reaction, a pin or someone's read), and each time the channel
  /// (re)subscribes, since missed events aren't replayed. Only a change
  /// signal has a `changedAt`: a read's is the reader's new `last_read_at`.
  /// Calls [onTyping] for every typing event another member broadcasts;
  /// [meId] goes into the ones this device sends. Returns the channel.
  ChatChannel watch(
    String chatRoomId, {
    required String meId,
    required void Function(String messageId) onMessage,
    required void Function([DateTime? changedAt]) onRoomChange,
    required void Function(String userId, bool typing) onTyping,
  });
}

/// An open chat's live channel, returned by [ChatLive.watch].
abstract interface class ChatChannel {
  /// Broadcasts my typing state (realtime.md § Typing).
  void sendTyping(bool typing);

  /// Removes the channel.
  void close();
}

/// The live channel when the app runs against Supabase (main.dart overrides
/// this); null on sample data and in tests.
final chatLiveProvider = Provider<ChatLive?>((ref) => null);

/// [ChatLive] on `supabase_flutter`, which joins with the user's access
/// token so the `messages` RLS policy sees the current user.
class SupabaseChatLive implements ChatLive {
  SupabaseChatLive(this._client) {
    // supabase_flutter gives Realtime the token of a sign-in and of a refresh,
    // but not the one a reset link signs in with. The stream also carries
    // errors, such as an expired link's.
    _client.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.passwordRecovery) {
        unawaited(_client.realtime.setAuth(state.session?.accessToken));
      }
    }, onError: (Object _) {});
  }

  final SupabaseClient _client;

  /// Each open room's channel, shared by every screen watching that room
  /// (the same chat pushed twice): a second channel on the topic makes
  /// realtime_client leave the first one's (`leaveOpenTopic`), which would
  /// leave the screen below without live messages.
  final _rooms = <String, _Room>{};

  @override
  ChatChannel watch(
    String chatRoomId, {
    required String meId,
    required void Function(String messageId) onMessage,
    required void Function([DateTime? changedAt]) onRoomChange,
    required void Function(String userId, bool typing) onTyping,
  }) {
    final watcher = _Watcher(onMessage, onRoomChange, onTyping);
    final room = _rooms[chatRoomId] ??= _Room(_open(chatRoomId));
    room.watchers.add(watcher);
    return _SupabaseChatChannel(this, chatRoomId, watcher, meId);
  }

  /// Calls [call] for each screen watching [chatRoomId].
  void _each(String chatRoomId, void Function(_Watcher w) call) {
    for (final w in [...?_rooms[chatRoomId]?.watchers]) {
      call(w);
    }
  }

  /// Removes [watcher]; the last one out removes the channel.
  void _leave(String chatRoomId, _Watcher watcher) {
    final room = _rooms[chatRoomId];
    if (room == null || !room.watchers.remove(watcher)) return;
    if (room.watchers.isEmpty) {
      _rooms.remove(chatRoomId);
      unawaited(_client.removeChannel(room.channel));
    }
  }

  RealtimeChannel _open(String chatRoomId) {
    void onRoomChange([DateTime? changedAt]) =>
        _each(chatRoomId, (w) => w.onRoomChange(changedAt));
    final inRoom = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'chat_room_id',
      value: chatRoomId,
    );
    // One private channel for everything: a second channel on the same
    // topic would collide with this one on the socket (realtime.md
    // § Subscribing from the app). Private, so Realtime checks the
    // `realtime.messages` policies before joining and before each send.
    return _client
        .channel(
          'chat:$chatRoomId',
          opts: const RealtimeChannelConfig(private: true),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'messages',
          filter: inRoom,
          callback: (change) {
            final row = change.newRecord;
            if (change.eventType == PostgresChangeEvent.insert &&
                row['kind'] == 'text') {
              final id = row['id'] as String;
              _each(chatRoomId, (w) => w.onMessage(id));
            } else {
              onRoomChange();
            }
          },
        )
        // Reactions, pins and reads (realtime.md § Reactions and reads).
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'chat_room_changes',
          filter: inRoom,
          callback: (change) => onRoomChange(
            DateTime.tryParse('${change.newRecord['changed_at']}'),
          ),
        )
        .onBroadcast(
          event: 'typing',
          callback: (raw) {
            // realtime_client hands over the whole broadcast message, with
            // the sender's fields under `payload`. Anything that doesn't
            // look like a typing event is ignored, since Broadcast passes
            // on whatever a member sends.
            if (raw['payload'] case {
              'user_id': final String userId,
              'typing': final bool typing,
            }) {
              _each(chatRoomId, (w) => w.onTyping(userId, typing));
            }
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) onRoomChange();
        });
  }
}

/// One room's shared channel and the screens watching it.
class _Room {
  _Room(this.channel);

  final RealtimeChannel channel;
  final watchers = <_Watcher>[];
}

/// One [ChatLive.watch] call's callbacks.
class _Watcher {
  _Watcher(this.onMessage, this.onRoomChange, this.onTyping);

  final void Function(String messageId) onMessage;
  final void Function([DateTime? changedAt]) onRoomChange;
  final void Function(String userId, bool typing) onTyping;
}

class _SupabaseChatChannel implements ChatChannel {
  _SupabaseChatChannel(this._live, this._roomId, this._watcher, this._meId);

  final SupabaseChatLive _live;
  final String _roomId;
  final _Watcher _watcher;
  final String _meId;

  @override
  void sendTyping(bool typing) {
    // A new map each time: send() adds `type` and `event` to the map it
    // gets. Fire and forget: Realtime drops a refused send silently
    // (realtime.md § Authorization).
    final channel = _live._rooms[_roomId]?.channel;
    if (channel == null) return;
    unawaited(
      channel.sendBroadcastMessage(
        event: 'typing',
        payload: {'user_id': _meId, 'typing': typing},
      ),
    );
  }

  @override
  void close() => _live._leave(_roomId, _watcher);
}
