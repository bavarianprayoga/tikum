import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferencesWithCache;

import 'api/tikum_api.dart';
import 'clock.dart' show jakartaIso;
import 'format.dart' show dateParam, textScaleFor;
import 'models/models.dart';

export 'api/sample_backend.dart'
    show
        maxAttachmentsPerMessage,
        maxVideoSeconds,
        pastTimeMessage,
        reportTargetError,
        tooManyAttachmentsMessage,
        usernameTakenError,
        weakPasswordError,
        wrongCurrentPasswordError;
export 'api/tikum_api.dart'
    show
        TikumApi,
        TikumApiException,
        apiProvider,
        connectionErrorMessage,
        tikumRetry;

/// Ticks every minute so time-based states (ongoing, past the confirmation
/// deadline, ended) move on while a screen stays open. Watch it in build.
final minuteTickProvider = StreamProvider.autoDispose<int>(
  (ref) => Stream.periodic(const Duration(minutes: 1), (i) => i),
);

// ---------------------------------------------------------------- me

class MeNotifier extends AsyncNotifier<Me> {
  @override
  Future<Me> build() async {
    final json = await ref.watch(apiProvider).get('/me');
    return Me.fromJson(asJson(json));
  }

  /// PATCH /me {interest_slugs}; refreshes Home (recommended vs popular).
  Future<void> setInterests(List<String> slugs) async {
    final json = await ref
        .read(apiProvider)
        .patch('/me', body: {'interest_slugs': slugs});
    state = AsyncData(Me.fromJson(asJson(json)));
    ref.invalidate(homeFeedProvider);
  }

  /// PATCH /me with any profile fields (see [SettingsActions.updateProfile]);
  /// the answer replaces the state. Throws [TikumApiException] (422) for
  /// invalid input, e.g. [usernameTakenError].
  Future<Me> patch(Map<String, Object?> body) async {
    final json = await ref.read(apiProvider).patch('/me', body: body);
    final me = Me.fromJson(asJson(json));
    state = AsyncData(me);
    return me;
  }
}

final meProvider = AsyncNotifierProvider<MeNotifier, Me>(MeNotifier.new);

// ---------------------------------------------------------------- lists

final categoriesProvider = FutureProvider<List<Category>>((ref) async {
  final json = await ref.watch(apiProvider).get('/categories');
  return asJsonList(json).map(Category.fromJson).toList();
});

final homeFeedProvider = FutureProvider<HomeFeed>((ref) async {
  final json = await ref.watch(apiProvider).get('/home');
  return HomeFeed.fromJson(asJson(json));
});

const Object _unset = Object();

/// Filters for GET /sessions. Immutable; usable as a family argument.
class SessionQuery {
  const SessionQuery({
    this.q,
    this.categorySlug,
    this.date,
    this.startTime,
    this.endTime,
    this.maxDistanceKm,
    this.areaId,
    this.minFee,
    this.maxFee,
    this.hasSlots = false,
  });

  /// Keyword.
  final String? q;
  final String? categorySlug;

  /// Day to show (only the Asia/Jakarta calendar date is used).
  final DateTime? date;

  /// "HH:mm" (Asia/Jakarta); sessions starting at or after it.
  final String? startTime;

  /// "HH:mm" (Asia/Jakarta); sessions starting at or before it.
  final String? endTime;
  final double? maxDistanceKm;
  final int? areaId;

  /// Rupiah per person.
  final int? minFee;
  final int? maxFee;

  /// Only sessions with open slots.
  final bool hasSlots;

  /// Number of filters set besides [q] and [categorySlug].
  int get activeFilterCount =>
      [
        date,
        startTime,
        endTime,
        maxDistanceKm,
        areaId,
        minFee,
        maxFee,
      ].where((v) => v != null).length +
      (hasSlots ? 1 : 0);

  /// Pass a value to set it, or null to clear it; omit to keep it.
  SessionQuery copyWith({
    Object? q = _unset,
    Object? categorySlug = _unset,
    Object? date = _unset,
    Object? startTime = _unset,
    Object? endTime = _unset,
    Object? maxDistanceKm = _unset,
    Object? areaId = _unset,
    Object? minFee = _unset,
    Object? maxFee = _unset,
    bool? hasSlots,
  }) => SessionQuery(
    q: identical(q, _unset) ? this.q : q as String?,
    categorySlug: identical(categorySlug, _unset)
        ? this.categorySlug
        : categorySlug as String?,
    date: identical(date, _unset) ? this.date : date as DateTime?,
    startTime: identical(startTime, _unset)
        ? this.startTime
        : startTime as String?,
    endTime: identical(endTime, _unset) ? this.endTime : endTime as String?,
    maxDistanceKm: identical(maxDistanceKm, _unset)
        ? this.maxDistanceKm
        : (maxDistanceKm as num?)?.toDouble(),
    areaId: identical(areaId, _unset) ? this.areaId : areaId as int?,
    minFee: identical(minFee, _unset) ? this.minFee : minFee as int?,
    maxFee: identical(maxFee, _unset) ? this.maxFee : maxFee as int?,
    hasSlots: hasSlots ?? this.hasSlots,
  );

  /// Query parameters for GET /sessions.
  Map<String, String> toQueryParameters() {
    String fmtKm(double v) =>
        v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    return {
      if (q != null && q!.trim().isNotEmpty) 'q': q!.trim(),
      'category': ?categorySlug,
      if (date != null) 'date': dateParam(date!),
      'start_time': ?startTime,
      'end_time': ?endTime,
      if (maxDistanceKm != null) 'max_distance_km': fmtKm(maxDistanceKm!),
      if (areaId != null) 'area_id': '$areaId',
      if (minFee != null) 'min_fee': '$minFee',
      if (maxFee != null) 'max_fee': '$maxFee',
      if (hasSlots) 'has_slots': 'true',
    };
  }

  String? get _dateKey => date == null ? null : dateParam(date!);

  @override
  bool operator ==(Object other) =>
      other is SessionQuery &&
      other.q == q &&
      other.categorySlug == categorySlug &&
      other._dateKey == _dateKey &&
      other.startTime == startTime &&
      other.endTime == endTime &&
      other.maxDistanceKm == maxDistanceKm &&
      other.areaId == areaId &&
      other.minFee == minFee &&
      other.maxFee == maxFee &&
      other.hasSlots == hasSlots;

  @override
  int get hashCode => Object.hash(
    q,
    categorySlug,
    _dateKey,
    startTime,
    endTime,
    maxDistanceKm,
    areaId,
    minFee,
    maxFee,
    hasSlots,
  );

  @override
  String toString() => 'SessionQuery(${toQueryParameters()})';
}

final sessionSearchProvider =
    FutureProvider.family<SessionSearchResult, SessionQuery>((
      ref,
      query,
    ) async {
      final json = await ref
          .watch(apiProvider)
          .get('/sessions', query: query.toQueryParameters());
      return SessionSearchResult.fromJson(asJson(json));
    });

final sessionProvider = FutureProvider.family<Session, String>((ref, id) async {
  final json = await ref.watch(apiProvider).get('/sessions/$id');
  return Session.fromJson(asJson(json));
});

/// GET /me/sessions: sessions I joined or host (also ended, cancelled and
/// rescheduled ones), sorted by start time.
final mySessionsProvider = FutureProvider<List<Session>>((ref) async {
  final json = await ref.watch(apiProvider).get('/me/sessions');
  return asJsonList(json).map(Session.fromJson).toList();
});

// ---------------------------------------------------------------- actions

/// Join / leave / invitation answers. Each call goes through [TikumApi] and
/// then refreshes the providers that show session state. Errors are thrown
/// as [TikumApiException] (e.g. 409 when full or after the deadline).
class SessionActions {
  SessionActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  Future<Session> join(String id) async {
    final json = await _api.post('/sessions/$id/join');
    _refresh(id);
    return Session.fromJson(asJson(json));
  }

  /// Joined -> left; pending request -> cancelled.
  Future<Session> leave(String id) async {
    final json = await _api.post('/sessions/$id/leave');
    _refresh(id);
    return Session.fromJson(asJson(json));
  }

  /// [status]: `accepted` (also joins), `declined`, or `pending` (undo a
  /// decline).
  Future<Session> respondToInvitation(
    String invitationId,
    String status,
    String sessionId,
  ) async {
    final json = await _api.patch(
      '/invitations/$invitationId',
      body: {'status': status},
    );
    _refresh(sessionId);
    return Session.fromJson(asJson(json));
  }

  void _refresh(String sessionId) {
    _ref.invalidate(sessionProvider(sessionId));
    _ref.invalidate(homeFeedProvider);
    _ref.invalidate(mySessionsProvider);
    _ref.invalidate(sessionSearchProvider);
    // "Needs your action" lists pending invitations.
    _ref.invalidate(notificationsProvider);
  }
}

final sessionActionsProvider = Provider<SessionActions>(
  (ref) => SessionActions(ref),
);

// ---------------------------------------------------------------- host

/// GET /sessions/{id}/participants: requests, joined (host first), invited
/// and reserved spots.
final participantsProvider = FutureProvider.family<SessionParticipants, String>(
  (ref, id) async {
    final json = await ref.watch(apiProvider).get('/sessions/$id/participants');
    return SessionParticipants.fromJson(asJson(json));
  },
);

/// GET /me/sessions?status=draft: my drafts, last edited first.
final draftsProvider = FutureProvider<List<Session>>((ref) async {
  final json = await ref
      .watch(apiProvider)
      .get('/me/sessions', query: const {'status': 'draft'});
  return asJsonList(json).map(Session.fromJson).toList();
});

/// GET /friends?session_id=: my friends who are not in the session, with
/// their next session and whether they were invited to it.
final friendsProvider = FutureProvider.family<List<FriendEntry>, String>((
  ref,
  sessionId,
) async {
  final json = await ref
      .watch(apiProvider)
      .get('/friends', query: {'session_id': sessionId});
  return asJsonList(json).map(FriendEntry.fromJson).toList();
});

/// GET /places?q= (sample-only; the real app searches Google Places on the
/// device). An empty query lists every sample venue.
final placesProvider = FutureProvider.family<List<Place>, String>((
  ref,
  query,
) async {
  final json = await ref.watch(apiProvider).get('/places', query: {'q': query});
  return asJsonList(json).map(Place.fromJson).toList();
});

/// GET /areas?near=: the areas around one area (the "Area for this pin"
/// sheet), or all areas for null.
final areasNearProvider = FutureProvider.family<List<Area>, int?>((
  ref,
  near,
) async {
  final json = await ref
      .watch(apiProvider)
      .get('/areas', query: near == null ? null : {'near': '$near'});
  return asJsonList(json).map(Area.fromJson).toList();
});

/// Host actions: create, drafts, edit, reschedule, cancel, requests,
/// attendance and invitations. Each call goes through [TikumApi] and then
/// refreshes the providers that show the session. Errors are thrown as
/// [TikumApiException] (422 with a message to show for invalid input, 409
/// for a state conflict such as a full session).
///
/// Bodies use the `sessions` column names: category_id, custom_category,
/// area_id, name, description, cover_photo_path, start_time, end_time,
/// place_name, address, location_note, fee_type, fee_amount,
/// min_participants, max_participants, reserved_slots, privacy,
/// auto_cancel, confirmation_deadline. Times may be [DateTime]s or ISO 8601
/// strings.
class HostActions {
  HostActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  /// POST /sessions (status open). With [draftId], publishes that draft
  /// instead (PATCH /sessions/{draftId}).
  Future<Session> create(Map<String, Object?> body, {String? draftId}) async {
    final payload = _encode({...body, 'status': 'open'});
    final json = draftId == null
        ? await _api.post('/sessions', body: payload)
        : await _api.patch('/sessions/$draftId', body: payload);
    final session = Session.fromJson(asJson(json));
    _refresh(session.id);
    return session;
  }

  /// POST /sessions with status draft, or updates the draft [draftId].
  Future<Session> saveDraft(
    Map<String, Object?> body, {
    String? draftId,
  }) async {
    final payload = _encode({...body, 'status': 'draft'});
    final json = draftId == null
        ? await _api.post('/sessions', body: payload)
        : await _api.patch('/sessions/$draftId', body: payload);
    final session = Session.fromJson(asJson(json));
    _refresh(session.id);
    return session;
  }

  /// DELETE /sessions/{id} (drafts only). Returns the body that
  /// [restoreDraft] needs for Undo.
  Future<Map<String, Object?>> deleteDraft(String id) async {
    final json = await _api.delete('/sessions/$id');
    _refresh(id);
    return Map<String, Object?>.from(asJson(json));
  }

  /// Undo of [deleteDraft]: POST the same body again (a new id).
  Future<Session> restoreDraft(Map<String, Object?> body) async {
    final json = await _api.post(
      '/sessions',
      body: _encode({...body, 'status': 'draft'}),
    );
    final session = Session.fromJson(asJson(json));
    _refresh(session.id);
    return session;
  }

  /// PATCH /sessions/{id} with the in-place edits (price and minimum only
  /// decrease, maximum and reserved spots only increase).
  Future<Session> update(String id, Map<String, Object?> changes) async {
    final json = await _api.patch('/sessions/$id', body: _encode(changes));
    _refresh(id);
    return Session.fromJson(asJson(json));
  }

  /// POST /sessions/{id}/reschedule. Returns the new session; the old one
  /// becomes rescheduled and its participants are invited again. [changes]
  /// carries other "NEW SESSION" edits (location, category, fee type,
  /// privacy, ...). 422 with `pastTimeMessage` when [start] is not after
  /// now.
  Future<Session> reschedule(
    String id, {
    required DateTime start,
    required DateTime end,
    int deadlineHours = 1,
    bool? autoCancel,
    Map<String, Object?> changes = const {},
  }) async {
    final json = await _api.post(
      '/sessions/$id/reschedule',
      body: _encode({
        ...changes,
        'start_time': start,
        'end_time': end,
        'confirmation_deadline': start.subtract(Duration(hours: deadlineHours)),
        'auto_cancel': ?autoCancel,
      }),
    );
    final session = Session.fromJson(asJson(json));
    _refresh(id);
    _refresh(session.id);
    return session;
  }

  /// POST /sessions/{id}/cancel; [reason] is required (422 when blank).
  Future<Session> cancel(String id, String reason) async {
    final json = await _api.post(
      '/sessions/$id/cancel',
      body: {'reason': reason},
    );
    _refresh(id);
    return Session.fromJson(asJson(json));
  }

  /// PATCH /sessions/{id}/participants/{user_id} {status: joined|rejected}.
  /// Approving fails with 409 when the session is full.
  Future<SessionParticipants> respondToRequest(
    String sessionId,
    String userId,
    bool approve,
  ) => _setRequestStatus(sessionId, userId, approve ? 'joined' : 'rejected');

  /// Undo of a rejection: the request is pending again.
  Future<SessionParticipants> restoreRequest(String sessionId, String userId) =>
      _setRequestStatus(sessionId, userId, 'pending');

  Future<SessionParticipants> _setRequestStatus(
    String sessionId,
    String userId,
    String status,
  ) async {
    final json = await _api.patch(
      '/sessions/$sessionId/participants/$userId',
      body: {'status': status},
    );
    _refresh(sessionId);
    return SessionParticipants.fromJson(asJson(json));
  }

  /// PUT /sessions/{id}/attendance {attended: {user_id: bool}}; allowed
  /// until 48 hours after the end.
  Future<SessionParticipants> saveAttendance(
    String sessionId,
    Map<String, bool> attended,
  ) async {
    final json = await _api.put(
      '/sessions/$sessionId/attendance',
      body: {'attended': attended},
    );
    _refresh(sessionId);
    return SessionParticipants.fromJson(asJson(json));
  }

  /// POST /sessions/{id}/invitations {user_id} (source friend).
  Future<void> invite(String sessionId, String userId) async {
    await _api.post(
      '/sessions/$sessionId/invitations',
      body: {'user_id': userId},
    );
    _refresh(sessionId);
  }

  /// [DateTime] values become ISO 8601 strings with +07:00.
  Map<String, Object?> _encode(Map<String, Object?> body) => {
    for (final e in body.entries)
      e.key: e.value is DateTime ? jakartaIso(e.value as DateTime) : e.value,
  };

  void _refresh(String sessionId) {
    _ref.invalidate(sessionProvider(sessionId));
    _ref.invalidate(participantsProvider(sessionId));
    _ref.invalidate(friendsProvider(sessionId));
    _ref.invalidate(mySessionsProvider);
    _ref.invalidate(homeFeedProvider);
    _ref.invalidate(draftsProvider);
    _ref.invalidate(sessionSearchProvider);
    // "Needs your action" lists my under-minimum sessions.
    _ref.invalidate(notificationsProvider);
    _ref.invalidate(userProfileProvider);
  }
}

final hostActionsProvider = Provider<HostActions>((ref) => HostActions(ref));

// ---------------------------------------------------------------- chat

/// GET /chats: my chats (session, direct, group) with at least one message,
/// last message first. Archived chats are included (`isArchived`); message
/// requests to me are not (see [chatRequestsProvider]).
final chatsProvider = FutureProvider<List<ChatRoom>>((ref) async {
  final json = await ref.watch(apiProvider).get('/chats');
  return asJsonList(json).map(ChatRoom.fromJson).toList();
});

/// GET /chats?requests=true: pending message requests to me, each with
/// [ChatRoom.request].
final chatRequestsProvider = FutureProvider<List<ChatRoom>>((ref) async {
  final json = await ref
      .watch(apiProvider)
      .get('/chats', query: const {'requests': 'true'});
  return asJsonList(json).map(ChatRoom.fromJson).toList();
});

/// GET /chats/{id}: one chat for the ChatHeader (also a new empty one).
final chatProvider = FutureProvider.family<ChatRoom, String>((ref, id) async {
  final json = await ref.watch(apiProvider).get('/chats/$id');
  return ChatRoom.fromJson(asJson(json));
});

/// GET /chats/{id}/messages: oldest first; unsent messages are left out.
final chatMessagesProvider = FutureProvider.family<List<ChatMessage>, String>((
  ref,
  id,
) async {
  final json = await ref.watch(apiProvider).get('/chats/$id/messages');
  return asJsonList(json).map(ChatMessage.fromJson).toList();
});

/// The chat room id of a session (GET /chats/for-session/{session_id}).
/// 403 when I neither host nor joined the session.
final sessionChatIdProvider = FutureProvider.family<String, String>((
  ref,
  sessionId,
) async {
  final json = await ref
      .watch(apiProvider)
      .get('/chats/for-session/$sessionId');
  return asJson(json)['id'] as String;
});

/// For the Inbox tab dot: chats with unread messages (muted ones left out)
/// plus pending message requests.
final unreadChatsCountProvider = FutureProvider<int>((ref) async {
  final chats = await ref.watch(chatsProvider.future);
  final requests = await ref.watch(chatRequestsProvider.future);
  return chats.where((c) => c.hasUnread && !c.isMuted).length + requests.length;
});

/// Chat actions. Each call goes through [TikumApi] and then refreshes the
/// chat providers. Errors are thrown as [TikumApiException]: 422 with
/// [tooManyAttachmentsMessage] for more than ten attachments, 409 for an
/// archived (read-only) chat, 403 when unsending someone else's message.
class ChatActions {
  ChatActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  /// POST /chats/{id}/messages {content, attachments}. [text] is the
  /// message or the caption.
  Future<ChatMessage> send(
    String chatId,
    String text, [
    List<NewAttachment> attachments = const [],
  ]) async {
    final json = await _api.post(
      '/chats/$chatId/messages',
      body: {
        'content': text,
        'attachments': [for (final a in attachments) a.toJson()],
      },
    );
    _refresh(chatId);
    return ChatMessage.fromJson(asJson(json));
  }

  /// POST /chats/{id}/read (call when the chat is opened).
  Future<void> markRead(String chatId) async {
    await _api.post('/chats/$chatId/read');
    _refresh(chatId);
  }

  /// DELETE /chats/{id}/messages/{message_id} (own messages only).
  Future<void> unsend(String chatId, String messageId) async {
    await _api.delete('/chats/$chatId/messages/$messageId');
    _refresh(chatId);
  }

  /// Undo of [unsend] (sample-only PATCH {unsent_at: null}).
  Future<void> undoUnsend(String chatId, String messageId) async {
    await _api.patch(
      '/chats/$chatId/messages/$messageId',
      body: const {'unsent_at': null},
    );
    _refresh(chatId);
  }

  /// POST /chats {type: direct, user_id}: the existing direct chat or a new
  /// one (a message request when we are not friends). Returns its id.
  Future<String> openDirect(String userId) async {
    final json = await _api.post(
      '/chats',
      body: {'type': 'direct', 'user_id': userId},
    );
    final id = asJson(json)['id'] as String;
    _refresh(id);
    return id;
  }

  /// POST /chats {type: group, name, member_ids} (friends only). Returns
  /// the new chat id.
  Future<String> createGroup(String name, List<String> memberIds) async {
    final json = await _api.post(
      '/chats',
      body: {'type': 'group', 'name': name, 'member_ids': memberIds},
    );
    final id = asJson(json)['id'] as String;
    _refresh(id);
    return id;
  }

  /// PATCH /chats/{id} {request_status: accepted|declined}. Accepting
  /// moves the chat to the Messages list; declining is "Delete".
  Future<ChatRoom> respondToRequest(String chatId, bool accept) =>
      _patch(chatId, {'request_status': accept ? 'accepted' : 'declined'});

  /// Undo of a deleted (declined) request: pending again.
  Future<ChatRoom> restoreRequest(String chatId) =>
      _patch(chatId, const {'request_status': 'pending'});

  /// PATCH /chats/{id} {is_muted}.
  Future<ChatRoom> mute(String chatId, bool muted) =>
      _patch(chatId, {'is_muted': muted});

  Future<ChatRoom> _patch(String chatId, Map<String, Object?> body) async {
    final json = await _api.patch('/chats/$chatId', body: body);
    _refresh(chatId);
    return ChatRoom.fromJson(asJson(json));
  }

  void _refresh(String chatId) {
    _ref.invalidate(chatsProvider);
    _ref.invalidate(chatRequestsProvider);
    _ref.invalidate(chatProvider(chatId));
    _ref.invalidate(chatMessagesProvider(chatId));
  }
}

final chatActionsProvider = Provider<ChatActions>((ref) => ChatActions(ref));

// ---------------------------------------------------------------- notifications

/// GET /notifications?tab=sessions|friends|system. The Sessions tab carries
/// the computed "Needs your action" cards; Friends and System are split into
/// New and Earlier. Every tab has the unread counts of all three tabs.
final notificationsProvider = FutureProvider.family<NotificationsTab, String>((
  ref,
  tab,
) async {
  final json = await ref
      .watch(apiProvider)
      .get('/notifications', query: {'tab': tab});
  return NotificationsTab.fromJson(asJson(json));
});

/// Unread notifications in all tabs (the bell dot).
final unreadNotificationsCountProvider = FutureProvider<int>((ref) async {
  final tab = await ref.watch(notificationsProvider('sessions').future);
  return tab.unreadTotal;
});

/// Marking notifications read.
class NotificationActions {
  NotificationActions(this._ref);

  final Ref _ref;

  /// PATCH /notifications/{id} {is_read}.
  Future<TikumNotification> markRead(String id, {bool isRead = true}) async {
    final json = await _ref
        .read(apiProvider)
        .patch('/notifications/$id', body: {'is_read': isRead});
    _ref.invalidate(notificationsProvider);
    _ref.invalidate(meProvider);
    return TikumNotification.fromJson(asJson(json));
  }

  /// Marks every unread notification in [ids] read (e.g. a tab on opening).
  Future<void> markAllRead(Iterable<String> ids) async {
    final api = _ref.read(apiProvider);
    for (final id in ids) {
      await api.patch('/notifications/$id', body: const {'is_read': true});
    }
    _ref.invalidate(notificationsProvider);
    _ref.invalidate(meProvider);
  }
}

final notificationActionsProvider = Provider<NotificationActions>(
  (ref) => NotificationActions(ref),
);

// ---------------------------------------------------------------- people

/// GET /users/{id}: profile, stats, interests, hosting soon and our
/// friendship (also works for my own id).
final userProfileProvider = FutureProvider.family<UserProfile, String>((
  ref,
  id,
) async {
  final json = await ref.watch(apiProvider).get('/users/$id');
  return UserProfile.fromJson(asJson(json));
});

/// GET /friends: my friends (oldest friendship first) with
/// `next_session_label` ("Hosting Futsal 5v5 · Sun").
final friendsListProvider = FutureProvider<List<FriendEntry>>((ref) async {
  final json = await ref.watch(apiProvider).get('/friends');
  return asJsonList(json).map(FriendEntry.fromJson).toList();
});

/// GET /friends?requests=true: pending friend requests to me.
final friendRequestsProvider = FutureProvider<List<FriendRequest>>((ref) async {
  final json = await ref
      .watch(apiProvider)
      .get('/friends', query: const {'requests': 'true'});
  return asJsonList(json).map(FriendRequest.fromJson).toList();
});

/// GET /users?q=: people by name or username. Empty for a blank query.
final userSearchProvider = FutureProvider.family<List<UserListEntry>, String>((
  ref,
  query,
) async {
  if (query.trim().isEmpty) return const <UserListEntry>[];
  final json = await ref
      .watch(apiProvider)
      .get('/users', query: {'q': query.trim()});
  return asJsonList(json).map(UserListEntry.fromJson).toList();
});

/// GET /users/suggestions: "People from your sessions".
final friendSuggestionsProvider = FutureProvider<List<UserListEntry>>((
  ref,
) async {
  final json = await ref.watch(apiProvider).get('/users/suggestions');
  return asJsonList(json).map(UserListEntry.fromJson).toList();
});

/// GET /blocks: people I blocked, last blocked first.
final blockedUsersProvider = FutureProvider<List<BlockedUser>>((ref) async {
  final json = await ref.watch(apiProvider).get('/blocks');
  return asJsonList(json).map(BlockedUser.fromJson).toList();
});

/// Friend requests, blocks and reports. Each call goes through [TikumApi]
/// and then refreshes the providers that show people. Errors are thrown as
/// [TikumApiException] (422 with [reportTargetError] for a report without
/// exactly one target, 409 for a request to someone I blocked).
class SocialActions {
  SocialActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  /// POST /friends {user_id}. When they already asked me, this accepts.
  Future<void> sendFriendRequest(String userId) async {
    await _api.post('/friends', body: {'user_id': userId});
    _refreshPeople();
  }

  /// PATCH /friends/{id} {status: accepted}. [id] is the friendship id or
  /// the other person's user id.
  Future<void> acceptFriend(String id) async {
    await _api.patch('/friends/$id', body: const {'status': 'accepted'});
    _refreshPeople();
  }

  /// DELETE /friends/{id}: decline a request to me, cancel mine, or
  /// unfriend. [id] is the friendship id or the other person's user id.
  /// Returns the deleted row for [restoreFriendship] (Undo).
  Future<Map<String, Object?>> declineOrRemoveFriend(String id) async {
    final json = await _api.delete('/friends/$id');
    _refreshPeople();
    return Map<String, Object?>.from(asJson(json));
  }

  /// Undo of [declineOrRemoveFriend] (sample-only POST /friends {restore}).
  Future<void> restoreFriendship(Map<String, Object?> row) async {
    await _api.post('/friends', body: {'restore': row});
    _refreshPeople();
  }

  /// POST /blocks {user_id}. Also removes our friendship or request.
  Future<BlockedUser> block(String userId) async {
    final json = await _api.post('/blocks', body: {'user_id': userId});
    _refreshPeople();
    return BlockedUser.fromJson(asJson(json));
  }

  /// DELETE /blocks/{user_id}. Returns the removed block for
  /// [restoreBlock] (Undo).
  Future<BlockedUser> unblock(String userId) async {
    final json = await _api.delete('/blocks/$userId');
    _refreshPeople();
    return BlockedUser.fromJson(asJson(json));
  }

  /// Undo of [unblock]: blocks again with the original date.
  Future<void> restoreBlock(BlockedUser block) async {
    await _api.post(
      '/blocks',
      body: {
        'user_id': block.userId,
        'created_at': timeToJson(block.createdAt),
      },
    );
    _refreshPeople();
  }

  /// POST /reports. Pass exactly one of [messageId], [sessionId] and
  /// [userId]. [alsoBlock] blocks the reported user, the session's host or
  /// the message's sender; [hideSession] (session reports) hides the
  /// session from Home and search.
  Future<void> report({
    required String reason,
    String? details,
    String? messageId,
    String? sessionId,
    String? userId,
    bool alsoBlock = false,
    bool hideSession = false,
  }) async {
    await _api.post(
      '/reports',
      body: {
        'reason': reason,
        'details': ?details,
        'message_id': ?messageId,
        'session_id': ?sessionId,
        'user_id': ?userId,
        'also_block': alsoBlock,
        'hide_session': hideSession,
      },
    );
    if (alsoBlock) _refreshPeople();
    if (hideSession) {
      _ref.invalidate(homeFeedProvider);
      _ref.invalidate(sessionSearchProvider);
      _ref.invalidate(userProfileProvider);
    }
  }

  void _refreshPeople() {
    _ref.invalidate(meProvider);
    _ref.invalidate(userProfileProvider);
    _ref.invalidate(friendsListProvider);
    _ref.invalidate(friendRequestsProvider);
    _ref.invalidate(friendsProvider);
    _ref.invalidate(userSearchProvider);
    _ref.invalidate(friendSuggestionsProvider);
    _ref.invalidate(blockedUsersProvider);
    _ref.invalidate(notificationsProvider);
    _ref.invalidate(homeFeedProvider);
    _ref.invalidate(sessionProvider);
    _ref.invalidate(participantsProvider);
    _ref.invalidate(chatsProvider);
    _ref.invalidate(chatRequestsProvider);
    _ref.invalidate(chatProvider);
  }
}

final socialActionsProvider = Provider<SocialActions>(
  (ref) => SocialActions(ref),
);

// ---------------------------------------------------------------- settings

/// GET /me/notification-settings: one push toggle per type.
final notificationSettingsProvider = FutureProvider<List<NotificationSetting>>((
  ref,
) async {
  final json = await ref.watch(apiProvider).get('/me/notification-settings');
  return asJsonList(json).map(NotificationSetting.fromJson).toList();
});

/// The keys kept in [displayPrefsProvider] (its allowList; reading any
/// other key throws).
const displayPrefsKeys = {'theme', 'text_size'};

/// The device's own settings store ([displayPrefsKeys]). Overridden in
/// `main()` with the device store; null in tests, so defaults apply and
/// nothing is saved.
final displayPrefsProvider = Provider<SharedPreferencesWithCache?>(
  (ref) => null,
);

const _textSizes = {'small', 'default', 'large', 'extra_large'};

/// The app text size (`small`, `default`, `large` or `extra_large`), kept
/// on the device in [displayPrefsProvider] under `text_size`. Default when
/// nothing (or something invalid) is stored.
class TextSizeNotifier extends Notifier<String> {
  @override
  String build() {
    final stored = ref.watch(displayPrefsProvider)?.getString('text_size');
    return stored != null && _textSizes.contains(stored) ? stored : 'default';
  }

  /// Applies [textSize] at once, then saves it on the device.
  Future<void> set(String textSize) async {
    state = textSize;
    try {
      await ref.read(displayPrefsProvider)?.setString('text_size', textSize);
    } on Object catch (_) {
      // The size still applies for this session; it just isn't saved.
    }
  }
}

final textSizeProvider = NotifierProvider<TextSizeNotifier, String>(
  TextSizeNotifier.new,
);

/// The app-wide text scale for [textSizeProvider]: small 0.9, default 1.0,
/// large 1.15, extra_large 1.3. Apply it with MediaQuery's textScaler.
final textScaleProvider = Provider<double>(
  (ref) => textScaleFor(ref.watch(textSizeProvider)),
);

const _themes = {'dark', 'light', 'system'};

/// MaterialApp's themeMode for a stored theme: `light`, `system` (follows
/// the device), anything else dark.
ThemeMode themeModeFor(String? theme) => switch (theme) {
  'light' => ThemeMode.light,
  'system' => ThemeMode.system,
  _ => ThemeMode.dark,
};

/// The app theme (`dark`, `light` or `system`), kept on the device in
/// [displayPrefsProvider] under `theme`. Dark when nothing (or something
/// invalid) is stored.
class ThemeNotifier extends Notifier<String> {
  @override
  String build() {
    final stored = ref.watch(displayPrefsProvider)?.getString('theme');
    return stored != null && _themes.contains(stored) ? stored : 'dark';
  }

  /// Applies [theme] at once, then saves it on the device.
  Future<void> set(String theme) async {
    state = theme;
    try {
      await ref.read(displayPrefsProvider)?.setString('theme', theme);
    } on Object catch (_) {
      // The theme still applies for this session; it just isn't saved.
    }
  }
}

final themeProvider = NotifierProvider<ThemeNotifier, String>(
  ThemeNotifier.new,
);

/// Profile, settings and account actions. Errors are thrown as
/// [TikumApiException] (422 with [usernameTakenError], [weakPasswordError]
/// or [wrongCurrentPasswordError]).
class SettingsActions {
  SettingsActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  /// POST /feedback {topic, message} from Help & feedback.
  Future<void> sendFeedback(String topic, String message) =>
      _api.post('/feedback', body: {'topic': topic, 'message': message});

  /// PATCH /me with the given fields only. [photoPath]: pass an asset path,
  /// or null to remove the photo; omit to keep it.
  Future<Me> updateProfile({
    String? name,
    String? username,
    Object? photoPath = _unset,
    List<String>? interestSlugs,
    int? homeAreaId,
    String? messagePermission,
  }) => _patchMe({
    'name': ?name,
    'username': ?username,
    if (!identical(photoPath, _unset)) 'photo_path': photoPath as String?,
    'interest_slugs': ?interestSlugs,
    'home_area_id': ?homeAreaId,
    'message_permission': ?messagePermission,
  });

  /// PUT /me/notification-settings with the changed rows.
  Future<List<NotificationSetting>> updateSettings(
    List<NotificationSetting> settings,
  ) async {
    final json = await _api.put(
      '/me/notification-settings',
      body: {
        'settings': [for (final s in settings) s.toJson()],
      },
    );
    _ref.invalidate(notificationSettingsProvider);
    return asJsonList(json).map(NotificationSetting.fromJson).toList();
  }

  /// POST /me/password {current, new}.
  Future<void> changePassword(String current, String next) async {
    await _api.post('/me/password', body: {'current': current, 'new': next});
  }

  /// DELETE /me (sample: returns ok; the caller signs out).
  Future<void> deleteAccount() async {
    await _api.delete('/me');
  }

  Future<Me> _patchMe(Map<String, Object?> body) async {
    final me = await _ref.read(meProvider.notifier).patch(body);
    _ref.invalidate(userProfileProvider);
    if (body.containsKey('interest_slugs') ||
        body.containsKey('home_area_id')) {
      _ref.invalidate(homeFeedProvider);
      _ref.invalidate(sessionSearchProvider);
    }
    return me;
  }
}

final settingsActionsProvider = Provider<SettingsActions>(
  (ref) => SettingsActions(ref),
);
