import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// New and changed messages of an open chat (docs/backend/realtime.md):
/// Supabase Realtime Postgres Changes on `public.messages`, and on
/// `public.chat_room_changes` for reactions and reads. The payload is the
/// raw row, so it's only a signal: the screen reloads the messages through
/// the API.
abstract interface class ChatLive {
  /// Calls [onChange] on every INSERT or UPDATE of a message or of the
  /// change signal of [chatRoomId], and each time the channel
  /// (re)subscribes, since missed events aren't replayed. Returns a
  /// function that removes the channel.
  void Function() watch(String chatRoomId, void Function() onChange);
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
  void Function() watch(String chatRoomId, void Function() onChange) {
    final inRoom = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'chat_room_id',
      value: chatRoomId,
    );
    final channel = _client
        .channel('chat:$chatRoomId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'messages',
          filter: inRoom,
          callback: (_) => onChange(),
        )
        // Reactions and reads (realtime.md § Reactions and reads).
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'chat_room_changes',
          filter: inRoom,
          callback: (_) => onChange(),
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) onChange();
        });
    return () => _client.removeChannel(channel);
  }
}
