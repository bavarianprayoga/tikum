import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// New and changed messages of an open chat (docs/backend/realtime.md):
/// Supabase Realtime Postgres Changes on `public.messages`, and on
/// `public.chat_room_changes` for reactions and reads. The payload is the
/// raw row, so it's only a signal: the screen reloads the messages through
/// the API. The same channel carries the typing Broadcast
/// (realtime.md § Typing).
abstract interface class ChatLive {
  /// Calls [onMessage] on every INSERT or UPDATE of a message of
  /// [chatRoomId], and each time the channel (re)subscribes, since missed
  /// events aren't replayed. Calls [onRoomChange] on every change signal
  /// (a reaction, a pin or someone's read), which brings no new message.
  /// Calls [onTyping] for every typing event another member broadcasts;
  /// [meId] goes into the ones this device sends. Returns the channel.
  ChatChannel watch(
    String chatRoomId, {
    required String meId,
    required void Function() onMessage,
    required void Function() onRoomChange,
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
  SupabaseChatLive(this._client);

  final SupabaseClient _client;

  @override
  ChatChannel watch(
    String chatRoomId, {
    required String meId,
    required void Function() onMessage,
    required void Function() onRoomChange,
    required void Function(String userId, bool typing) onTyping,
  }) {
    final inRoom = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'chat_room_id',
      value: chatRoomId,
    );
    // One private channel for everything: a second channel on the same
    // topic would collide with this one on the socket (realtime.md
    // § Subscribing from the app). Private, so Realtime checks the
    // `realtime.messages` policies before joining and before each send.
    final channel = _client
        .channel(
          'chat:$chatRoomId',
          opts: const RealtimeChannelConfig(private: true),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'messages',
          filter: inRoom,
          callback: (_) => onMessage(),
        )
        // Reactions, pins and reads (realtime.md § Reactions and reads).
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'chat_room_changes',
          filter: inRoom,
          callback: (_) => onRoomChange(),
        )
        .onBroadcast(
          event: 'typing',
          callback: (raw) {
            // realtime_client hands over the whole broadcast message, whose
            // user fields sit under `payload` or, depending on the server
            // and client version, at the top level. Anything else that
            // doesn't look like a typing event is ignored, since Broadcast
            // passes on whatever a member sends.
            final data = raw['payload'] is Map
                ? Map<String, dynamic>.from(raw['payload'] as Map)
                : raw;
            final userId = data['user_id'];
            final typing = data['typing'];
            if (userId is String && typing is bool) onTyping(userId, typing);
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) onMessage();
        });
    return _SupabaseChatChannel(_client, channel, meId);
  }
}

class _SupabaseChatChannel implements ChatChannel {
  _SupabaseChatChannel(this._client, this._channel, this._meId);

  final SupabaseClient _client;
  final RealtimeChannel _channel;
  final String _meId;

  @override
  void sendTyping(bool typing) {
    // A new map each time: send() adds `type` and `event` to the map it
    // gets. Fire and forget: Realtime drops a refused send silently
    // (realtime.md § Authorization).
    unawaited(
      _channel.sendBroadcastMessage(
        event: 'typing',
        payload: {'user_id': _meId, 'typing': typing},
      ),
    );
  }

  @override
  void close() {
    unawaited(_client.removeChannel(_channel));
  }
}
