import 'dart:async' show FutureOr, Zone, unawaited;
import 'dart:math' show max;
import 'dart:typed_data' show Uint8List;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:material_ui/material_ui.dart'
    show
        ChangeNotifier,
        TextEditingController,
        TextEditingValue,
        TextSelection,
        ThemeMode;
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferencesWithCache;

import 'api/media_uploader.dart'
    show
        MediaUploader,
        PickedImage,
        PickedMedia,
        PickedVideo,
        ProgressMediaUploader,
        maxChatMediaBytes,
        maxVideoSeconds,
        mediaUploaderProvider;
import 'api/tikum_api.dart';
import 'clock.dart' show jakartaIso, tikumNow;
import 'format.dart' show dateParam, textScaleFor;
import 'local_store.dart';
import 'location.dart';
import 'mentions.dart';
import 'models/models.dart';
import 'theme.dart' show TikumAccent;

export 'api/sample_backend.dart'
    show
        activityTooLongMessage,
        deadlinePassedMessage,
        endBeforeStartMessage,
        maxAttachmentsPerMessage,
        maxRequiredMessage,
        maxTooHighMessage,
        minAboveMaxMessage,
        minTooLowMessage,
        isStartTooSoon,
        priceTooLowMessage,
        reportTargetError,
        reservedRequiredMessage,
        sessionNameTooLongMessage,
        startTooSoonMessage,
        tooManyAttachmentsMessage,
        usernameTakenError;
export 'api/tikum_api.dart'
    show
        TikumApi,
        TikumApiException,
        apiProvider,
        connectionErrorMessage,
        genericErrorMessage,
        tikumRetry;
export 'location.dart' show currentLocationProvider;

/// Ticks every minute so time-based states (ongoing, past the confirmation
/// deadline, ended) move on while a screen stays open. Watch it in build.
final minuteTickProvider = StreamProvider.autoDispose<int>(
  (ref) => Stream.periodic(const Duration(minutes: 1), (i) => i),
);

/// Waits for [answer], a provider's `.future`, listening to it meanwhile.
/// Riverpod retries a failed load ([tikumRetry]) only while something
/// listens, so offline a plain `ref.read(provider.future)` waits forever.
/// The app listens, not the widget of [ref]: leaving its page would end that
/// and leave the caller waiting.
Future<T> readAnswer<T>(
  WidgetRef ref,
  ProviderListenable<Future<T>> answer,
) async {
  final sub = ProviderScope.containerOf(
    ref.context,
    listen: false,
  ).listen(answer, (_, _) {});
  try {
    return await sub.read();
  } finally {
    sub.close();
  }
}

// ---------------------------------------------------------------- device copy

/// The signed-in user's [LocalStore]. Overridden in `main()` on Android
/// when the app runs against the API; null in tests, on sample data, on the
/// web and while signed out, so everything loads from the API only.
final localStoreProvider = Provider<LocalStore?>((ref) => null);

/// The signed-in user's store of what they wrote and haven't sent: the
/// chats' outboxes and drafts. Apart from [localStoreProvider], whose folder
/// Android may empty and whose copies get too old. Overridden and null as
/// that one is.
final unsentStoreProvider = Provider<LocalStore?>((ref) => null);

/// The signed-in user's store of the session covers and profile photos the
/// app downloaded (`TikumNetworkImage.store`). In a folder of its own: a store
/// looks at every file it has before its first read, and the photos would hold
/// up the answers of [localStoreProvider]. Overridden and null as that one is.
final photoStoreProvider = Provider<LocalStore?>((ref) => null);

/// An [AsyncNotifier] whose API answer is kept on the device
/// ([localStoreProvider]): the app opens on the last answer while it loads
/// the current one (architecture.md § Data freshness).
mixin KeepsCopy<T> on AsyncNotifier<T> {
  /// The store the state's value was read from; null once it's an answer.
  LocalStore? _copyFrom;

  /// Whether the state's value is the signed-in user's device copy, not an
  /// API answer: from [showCopy] until a build answers, also when that
  /// build fails (offline). Forms wait for the answer.
  bool get showsCopy => _copyFrom != null;

  /// Starts a build. On the provider's first build in an app run it shows
  /// the device copy of [key] while the build goes on to load the API's
  /// answer: the state is loading with the copy as its value, as Riverpod's
  /// own offline persistence restores one, so `ref.listen` sees the copy
  /// only as loading and `.future` waits for the answer. Returns what the
  /// build calls with the answer's JSON to keep it as the copy; a build
  /// another one replaced keeps nothing.
  Future<void Function(Object? json)> showCopy(
    String key,
    FutureOr<T> Function(Object? json, LocalStore store) decode,
  ) async {
    // This build's ref and store: the ref unmounts when another build
    // replaces this one, and the store closes when the user signs out.
    final r = ref;
    final store = r.watch(localStoreProvider);
    if (!identical(store, _copyFrom)) _copyFrom = null;
    void keep(Object? json) {
      if (!r.mounted) return;
      _copyFrom = null;
      if (store != null) unawaited(store.write(key, json));
    }

    if (store == null || !r.isFirstBuild) return keep;
    final json = await store.read(key);
    if (json == null || !r.mounted) return keep;
    final T copy;
    try {
      copy = await decode(json, store);
    } on Object catch (_) {
      // An older version of the app wrote it: the API's answer replaces it.
      return keep;
    }
    if (!r.mounted) return keep;
    _copyFrom = store;
    // Loading with a value in one step: Riverpod has no public way to make
    // it, and a value first would complete `.future` with the copy.
    // ignore: invalid_use_of_internal_member
    state = AsyncLoading<T>().copyWithPrevious(
      AsyncData(copy),
      isRefresh: false,
    );
    return keep;
  }

  /// Sets [value], an action's answer, and keeps its [json] as the copy of
  /// [key] in [store], the store open when the action started. A load under
  /// way starts again: it was asked before the action and would undo it.
  void answer(T value, LocalStore? store, String key, Object? json) {
    final loading = state.isLoading;
    state = AsyncData(value);
    _copyFrom = null;
    unawaited(store?.write(key, json));
    if (loading) ref.invalidateSelf();
  }
}

/// One API answer, kept on the device as [_key] ([KeepsCopy]). [_fetch]
/// loads it as JSON, and [_decode] makes the value from it. With [_mine],
/// [_decode] also gets my id, which a chat needs to tell mine from the
/// others': Me's for an answer, the store's user for the device copy (the
/// same id).
class Kept<T> extends AsyncNotifier<T> with KeepsCopy<T> {
  Kept(this._key, this._fetch, this._decode, {this._mine = false});

  final String _key;
  final Future<Object?> Function(Ref ref) _fetch;
  final T Function(Object? json, String? meId) _decode;
  final bool _mine;

  @override
  Future<T> build() async {
    final keep = await showCopy(
      _key,
      (json, store) => _decode(json, _mine ? store.userId : null),
    );
    final meId = _mine ? await _myId(ref) : null;
    final json = await _fetch(ref);
    final value = _decode(json, meId);
    keep(json);
    return value;
  }
}

/// A provider of one [Kept] answer.
AsyncNotifierProvider<Kept<T>, T> _kept<T>(
  String key,
  Future<Object?> Function(Ref ref) fetch,
  T Function(Object? json, String? meId) decode, {
  bool mine = false,
}) => AsyncNotifierProvider(() => Kept(key, fetch, decode, mine: mine));

/// My id from [meProvider]. Me loading again with the same id doesn't
/// rebuild the caller, so a chat's lists don't reload with it.
Future<String> _myId(Ref ref) =>
    ref.watch(meProvider.selectAsync((me) => me.id));

// ---------------------------------------------------------------- me

/// GET /me, kept on the device.
class MeNotifier extends AsyncNotifier<Me> with KeepsCopy<Me> {
  @override
  Future<Me> build() async {
    final keep = await showCopy('me', (json, _) => Me.fromJson(asJson(json)));
    final json = await ref.watch(apiProvider).get('/me');
    final me = Me.fromJson(asJson(json));
    keep(json);
    return me;
  }

  /// PATCH /me {interest_category_ids}; refreshes Home (recommended vs
  /// popular).
  Future<void> setInterests(List<int> categoryIds) async {
    final store = ref.read(localStoreProvider);
    final json = await ref
        .read(apiProvider)
        .patch('/me', body: {'interest_category_ids': categoryIds});
    answer(Me.fromJson(asJson(json)), store, 'me', json);
    ref.invalidate(homeFeedProvider);
  }

  /// POST /me: creates the profile on onboarding's first step (me.md §
  /// POST /me). Throws [TikumApiException] (`409 USERNAME_TAKEN`).
  Future<Me> create({
    required String username,
    required String name,
    List<int> interestCategoryIds = const [],
  }) async {
    final Object? json;
    try {
      json = await ref
          .read(apiProvider)
          .post(
            '/me',
            body: createProfileBody(
              username: username,
              name: name,
              interestCategoryIds: interestCategoryIds,
            ),
          );
    } on TikumApiException catch (e) {
      if (e.code != 'PROFILE_EXISTS') rethrow;
      // An earlier try got through and only its answer was lost: that
      // profile takes what the fields say now.
      ref.invalidate(homeFeedProvider);
      return patch({'username': username, 'name': name});
    }
    final me = Me.fromJson(asJson(json));
    ref.invalidate(homeFeedProvider);
    // GET /me now answers: reload it (last, as it rebuilds this notifier).
    ref.invalidateSelf();
    return me;
  }

  /// PATCH /me with any profile fields (see [SettingsActions.updateProfile]);
  /// the answer replaces the state. Throws [TikumApiException] (422) for
  /// invalid input, e.g. [usernameTakenError].
  Future<Me> patch(Map<String, Object?> body) async {
    final store = ref.read(localStoreProvider);
    final json = await ref.read(apiProvider).patch('/me', body: body);
    final me = Me.fromJson(asJson(json));
    answer(me, store, 'me', json);
    return me;
  }
}

final meProvider = AsyncNotifierProvider<MeNotifier, Me>(MeNotifier.new);

/// The POST /me body: `{username, name, interest_category_ids}`.
Map<String, Object?> createProfileBody({
  required String username,
  required String name,
  List<int> interestCategoryIds = const [],
}) => {
  'username': username,
  'name': name,
  'interest_category_ids': interestCategoryIds,
};

// ---------------------------------------------------------------- lists

/// GET /categories: `{items: Category[]}`, kept on the device.
final categoriesProvider = _kept<List<Category>>(
  'categories',
  (ref) => ref.watch(apiProvider).get('/categories'),
  (json, _) => asItems(json).map(Category.fromJson).toList(),
);

/// GET /areas/districts: `{items: District[]}`, by name then city. For the
/// Discover Area filter and the Home area picker. The app's largest answer,
/// and only a migration changes it, so for a day its device copy is used
/// without asking the API.
final districtsProvider = FutureProvider<List<District>>((ref) async {
  final api = ref.watch(apiProvider);
  final store = ref.watch(localStoreProvider);
  if (store != null) {
    final kept = _keptDistricts(await store.read('districts'));
    if (kept != null) return kept;
  }
  final json = await api.get('/areas/districts');
  final districts = asItems(json).map(District.fromJson).toList();
  unawaited(
    store?.write('districts', {
      'kept_at': tikumNow().toIso8601String(),
      'items': asJson(json)['items'],
    }),
  );
  return districts;
});

/// The districts of the device [copy] `{kept_at, items}`, or null when it is
/// a day old, from the future (the clock was changed) or can't be read.
List<District>? _keptDistricts(Object? copy) {
  if (copy == null) return null;
  try {
    final json = asJson(copy);
    final age = tikumNow().difference(parseTime(json['kept_at']));
    if (age.isNegative || age >= const Duration(days: 1)) return null;
    final districts = asItems(json).map(District.fromJson).toList();
    return districts.isEmpty ? null : districts;
  } on Object catch (_) {
    return null;
  }
}

/// `lat` and `lng` of the current location, or neither while it isn't
/// known (the API then measures from the Home area's centre). Watching it
/// reloads the caller once the location arrives.
Map<String, String> _locationQuery(Ref ref) =>
    switch (ref.watch(currentLocationProvider)) {
      final point? => geoPointQuery(point),
      null => const {},
    };

/// GET /home, kept on the device. Waits for the last known position, a quick
/// lookup, so opening the app doesn't load it without and then with it.
final homeFeedProvider = _kept<HomeFeed>('home', (ref) async {
  await ref.read(currentLocationProvider.notifier).lastKnown;
  return ref.watch(apiProvider).get('/home', query: _locationQuery(ref));
}, (json, _) => HomeFeed.fromJson(asJson(json)));

const Object _unset = Object();

/// Filters for GET /sessions (sessions.md § GET /sessions). Immutable;
/// usable as a family argument.
class SessionQuery {
  const SessionQuery({
    this.q,
    this.categoryId,
    this.date,
    this.timeFrom,
    this.timeTo,
    this.maxDistanceKm,
    this.districtCode,
    this.feeMin,
    this.feeMax,
    this.hasSlots = false,
  });

  /// Keyword.
  final String? q;

  /// `categories.id`.
  final int? categoryId;

  /// Day to show (only the Asia/Jakarta calendar date is used).
  final DateTime? date;

  /// "HH:mm" (Asia/Jakarta); sessions starting at or after it.
  final String? timeFrom;

  /// "HH:mm" (Asia/Jakarta); sessions ending at or before it, on their
  /// start date.
  final String? timeTo;
  final double? maxDistanceKm;

  /// Kecamatan code ([District.code]).
  final String? districtCode;

  /// Rupiah per person: the session's `fee_per_person` range overlaps
  /// [feeMin]..[feeMax].
  final int? feeMin;
  final int? feeMax;

  /// Only sessions with open spots.
  final bool hasSlots;

  /// Pass a value to set it, or null to clear it; omit to keep it.
  SessionQuery copyWith({
    Object? q = _unset,
    Object? categoryId = _unset,
    Object? date = _unset,
    Object? timeFrom = _unset,
    Object? timeTo = _unset,
    Object? maxDistanceKm = _unset,
    Object? districtCode = _unset,
    Object? feeMin = _unset,
    Object? feeMax = _unset,
    bool? hasSlots,
  }) => SessionQuery(
    q: identical(q, _unset) ? this.q : q as String?,
    categoryId: identical(categoryId, _unset)
        ? this.categoryId
        : categoryId as int?,
    date: identical(date, _unset) ? this.date : date as DateTime?,
    timeFrom: identical(timeFrom, _unset) ? this.timeFrom : timeFrom as String?,
    timeTo: identical(timeTo, _unset) ? this.timeTo : timeTo as String?,
    maxDistanceKm: identical(maxDistanceKm, _unset)
        ? this.maxDistanceKm
        : (maxDistanceKm as num?)?.toDouble(),
    districtCode: identical(districtCode, _unset)
        ? this.districtCode
        : districtCode as String?,
    feeMin: identical(feeMin, _unset) ? this.feeMin : feeMin as int?,
    feeMax: identical(feeMax, _unset) ? this.feeMax : feeMax as int?,
    hasSlots: hasSlots ?? this.hasSlots,
  );

  /// Query parameters for GET /sessions, named as the API names them.
  Map<String, String> toQueryParameters() {
    String fmtKm(double v) =>
        v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    return {
      if (q != null && q!.trim().isNotEmpty) 'q': q!.trim(),
      if (categoryId != null) 'category_id': '$categoryId',
      if (date != null) 'date': dateParam(date!),
      'time_from': ?timeFrom,
      'time_to': ?timeTo,
      if (maxDistanceKm != null) 'max_distance_km': fmtKm(maxDistanceKm!),
      'district_code': ?districtCode,
      if (feeMin != null) 'fee_min': '$feeMin',
      if (feeMax != null) 'fee_max': '$feeMax',
      if (hasSlots) 'has_slots': 'true',
    };
  }

  String? get _dateKey => date == null ? null : dateParam(date!);

  @override
  bool operator ==(Object other) =>
      other is SessionQuery &&
      other.q == q &&
      other.categoryId == categoryId &&
      other._dateKey == _dateKey &&
      other.timeFrom == timeFrom &&
      other.timeTo == timeTo &&
      other.maxDistanceKm == maxDistanceKm &&
      other.districtCode == districtCode &&
      other.feeMin == feeMin &&
      other.feeMax == feeMax &&
      other.hasSlots == hasSlots;

  @override
  int get hashCode => Object.hash(
    q,
    categoryId,
    _dateKey,
    timeFrom,
    timeTo,
    maxDistanceKm,
    districtCode,
    feeMin,
    feeMax,
    hasSlots,
  );

  @override
  String toString() => 'SessionQuery(${toQueryParameters()})';
}

/// GET /sessions: `{items, total}`, followed through `offset` until every
/// match is loaded (conventions.md § Offset pagination), so the lists show
/// as many sessions as the count they show. Dropped when no screen shows it,
/// so reopening a category or a search loads it again.
// ponytail: loads every page up front (50 a page); load on scroll if
// searches grow to hundreds of matches.
final sessionSearchProvider = FutureProvider.autoDispose
    .family<SessionSearchResult, SessionQuery>((ref, query) async {
      final api = ref.watch(apiProvider);
      final location = _locationQuery(ref);
      final sessions = <Session>[];
      int total;
      do {
        final page = SessionSearchResult.fromJson(
          asJson(
            await api.get(
              '/sessions',
              query: {
                ...query.toQueryParameters(),
                ...location,
                if (sessions.isNotEmpty) 'offset': '${sessions.length}',
                'limit': '50',
              },
            ),
          ),
        );
        total = page.total;
        if (page.sessions.isEmpty) break;
        sessions.addAll(page.sessions);
      } while (sessions.length < total);
      return SessionSearchResult(total: total, sessions: sessions);
    });

/// GET /sessions/{id}, kept on the device.
final sessionProvider =
    AsyncNotifierProvider.family<Kept<Session>, Session, String>(
      (id) => Kept(
        'session/$id',
        (ref) => ref
            .watch(apiProvider)
            .get('/sessions/$id', query: _locationQuery(ref)),
        (json, _) => Session.fromJson(asJson(json)),
      ),
    );

/// GET /me/sessions with `scope=upcoming` and `scope=past` at the same time,
/// each followed through `next_cursor`: sessions I joined, requested or host
/// (also ended, cancelled and rescheduled ones), in one list sorted by start
/// time. Kept on the device.
final mySessionsProvider = _kept<List<Session>>(
  'my_sessions',
  (ref) async {
    final api = ref.watch(apiProvider);
    final [upcoming, past] = await Future.wait([
      _allPages(api, '/me/sessions', {'scope': 'upcoming'}),
      _allPages(api, '/me/sessions', {'scope': 'past'}),
    ]);
    return [...past, ...upcoming];
  },
  (json, _) =>
      asJsonList(json).map(Session.fromJson).toList()
        ..sort((a, b) => a.startTime.compareTo(b.startTime)),
);

/// Home's Your tickets: GET /me/sessions?scope=upcoming, a page at a time
/// until 2 sessions that haven't ended turn up. Today's ended and cancelled
/// sessions come first in that scope, so a page can hold fewer. Kept on the
/// device; the copy leaves out the sessions that have ended since.
final yourTicketsProvider = _kept<List<Session>>(
  'your_tickets',
  (ref) async {
    final api = ref.watch(apiProvider);
    final tickets = <Json>[];
    String? cursor;
    do {
      final json = await api.get(
        '/me/sessions',
        query: {'scope': 'upcoming', 'limit': '10', 'cursor': ?cursor},
      );
      tickets.addAll(
        asItems(json).where((j) => _isTicket(Session.fromJson(j))),
      );
      cursor = nextCursorOf(json);
    } while (tickets.length < 2 && cursor != null);
    return tickets.take(2).toList();
  },
  (json, _) => asJsonList(json).map(Session.fromJson).where(_isTicket).toList(),
);

bool _isTicket(Session s) => s.isUpcoming || s.isOngoing;

// ---------------------------------------------------------------- actions

/// Join / leave / invitation answers. Each call goes through [TikumApi]. The
/// API's answer is the updated session, so [sessionProvider] takes it; the
/// lists that show session state load again. When the API refuses, the
/// session loads again too, so the screen shows what changed meanwhile.
/// Errors are thrown as [TikumApiException] (e.g. 409 when full or after the
/// deadline).
class SessionActions {
  SessionActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  Future<Session> join(String id) =>
      _answered(id, _api.post('/sessions/$id/join'));

  /// Joined -> left, with a [reason] for the host (required by the API);
  /// pending request -> cancelled, without one.
  Future<Session> leave(String id, {String? reason}) => _answered(
    id,
    _api.post(
      '/sessions/$id/leave',
      body: reason == null ? null : {'reason': reason},
    ),
  );

  /// [status]: `accepted` (also joins), `declined`, or `pending` (undo a
  /// decline).
  Future<Session> respondToInvitation(
    String invitationId,
    String status,
    String sessionId,
  ) => _answered(
    sessionId,
    _api.patch('/invitations/$invitationId', body: {'status': status}),
  );

  /// Puts the answer to [request] into the session's provider, if one has
  /// it loaded. The request sent no location, so the answer's distance is
  /// from the Home area: the session keeps the one it shows.
  Future<Session> _answered(String id, Future<Object?> request) async {
    final provider = sessionProvider(id);
    final store = _ref.read(localStoreProvider);
    try {
      final json = asJson(await request);
      final shown = _ref.read(provider.exists)
          ? _ref.read(provider).value
          : null;
      if (shown == null) {
        _ref.invalidate(provider);
        return Session.fromJson(json);
      }
      final kept = {...json, 'distance_km': ?shown.distanceKm};
      final session = Session.fromJson(kept);
      _ref.read(provider.notifier).answer(session, store, 'session/$id', kept);
      return session;
    } on Object {
      _ref.invalidate(provider);
      rethrow;
    } finally {
      _refreshLists();
    }
  }

  void _refreshLists() {
    _ref.invalidate(homeFeedProvider);
    _ref.invalidate(mySessionsProvider);
    _ref.invalidate(yourTicketsProvider);
    _ref.invalidate(sessionSearchProvider);
    // An answered invitation moves to Earlier.
    _ref.invalidate(notificationsProvider);
    // Joining and leaving add me to the session chat or take me out
    // (chats.md § Room types and membership): the Social list and its dot
    // (Me's unread_chat_count).
    _ref.invalidate(chatsProvider);
    _ref.invalidate(meProvider);
  }
}

final sessionActionsProvider = Provider<SessionActions>(
  (ref) => SessionActions(ref),
);

// ---------------------------------------------------------------- host

/// GET /sessions/{id}/participants: requests, joined (host first), invited
/// and reserved spots. Dropped when no screen shows it; the host's session
/// page shows it too, and loads it again when it opens Participants or Mark
/// attendance.
final participantsProvider = FutureProvider.autoDispose
    .family<SessionParticipants, String>((ref, id) async {
      final json = await ref
          .watch(apiProvider)
          .get('/sessions/$id/participants');
      return SessionParticipants.fromJson(asJson(json), sessionId: id);
    });

/// GET /me/sessions?scope=drafts: my drafts, last edited first (every page).
final draftsProvider = FutureProvider<List<Session>>((ref) async {
  final drafts = await _allPages(ref.watch(apiProvider), '/me/sessions', {
    'scope': 'drafts',
  });
  return drafts.map(Session.fromJson).toList();
});

/// My friends for the Invite friends screen (social.md § GET /friends has no
/// session filter): every friend from [friendsListProvider], and with a
/// [sessionId] only those not in the session (joined, host included, or
/// requested), each with `invited` for a pending friend invitation, both
/// from GET /sessions/{id}/participants. An empty [sessionId] lists all
/// friends (New message). The friends kept on the device show while the
/// current ones load; the participants are always the API's answer, since
/// they say who is invited. Dropped with its screen, so it doesn't keep
/// [participantsProvider] alive.
final friendsProvider = FutureProvider.autoDispose
    .family<List<FriendEntry>, String>((ref, sessionId) async {
      // Watched before any wait, so both load at the same time.
      final answer = sessionId.isEmpty
          ? null
          : ref.watch(participantsProvider(sessionId).future);
      // What the list shows without a current answer: null once it has one,
      // so a first load without a copy doesn't build this twice.
      final kept = ref.watch(
        friendsListProvider.select(
          (list) => list.isLoading || list.hasError ? list.value : null,
        ),
      );
      // An empty copy may be out of date, so "No friends yet" waits.
      final friends = kept == null || kept.isEmpty
          ? await ref.watch(friendsListProvider.future)
          : kept;
      if (answer == null) {
        return [for (final f in friends) FriendEntry.fromFriendship(f)];
      }
      final people = await answer;
      final inSession = {
        for (final p in people.joined) p.id,
        for (final p in people.requests) p.id,
      };
      final invited = {
        for (final p in people.invited)
          if (p.invitation.isPending && p.invitation.isFromFriend) p.user.id,
      };
      return [
        for (final f in friends)
          if (!inSession.contains(f.user.id))
            FriendEntry.fromFriendship(f, invited: invited.contains(f.user.id)),
      ];
    });

/// One place search (screen 6f): the text and the session token shared by
/// its autocomplete calls and the details call that ends it
/// (reference-data.md § GET /places/autocomplete).
typedef PlaceSearch = ({String q, String sessionToken});

/// GET /places/autocomplete, biased to the current location when it's
/// known. Under 3 characters there is no call (the API answers 400 then).
final placeSuggestionsProvider =
    FutureProvider.family<List<PlaceSuggestion>, PlaceSearch>((
      ref,
      search,
    ) async {
      final q = search.q.trim();
      if (q.length < 3) return const [];
      final json = await ref
          .watch(apiProvider)
          .get(
            '/places/autocomplete',
            query: {
              'q': q,
              'session_token': search.sessionToken,
              ..._locationQuery(ref),
            },
          );
      return asItems(json).map(PlaceSuggestion.fromJson).toList();
    });

/// GET /places/{place_id}: details and area of a picked suggestion;
/// [sessionToken] ends the search's billing session.
Future<PlaceDetails> fetchPlaceDetails(
  TikumApi api,
  String placeId, {
  String? sessionToken,
}) async {
  final json = await api.get(
    '/places/$placeId',
    query: {'session_token': ?sessionToken},
  );
  return PlaceDetails.fromJson(asJson(json));
}

/// GET /places/reverse-geocode: address and area for a dropped pin.
final pinLookupProvider = FutureProvider.family<PinLookup, GeoPoint>((
  ref,
  point,
) async {
  final json = await ref
      .watch(apiProvider)
      .get('/places/reverse-geocode', query: geoPointQuery(point));
  return PinLookup.fromJson(asJson(json));
});

/// GET /areas/nearby: the 6 areas nearest a pin, nearest first (the "Area
/// for this pin" sheet, where a session's area must be one of them, and the
/// home area map). Auto-dispose: every spot the pin stops at is a new key.
final areasNearbyProvider = FutureProvider.autoDispose
    .family<List<Area>, GeoPoint>((ref, point) async {
      final json = await ref
          .watch(apiProvider)
          .get('/areas/nearby', query: geoPointQuery(point));
      return asItems(json).map(Area.fromJson).toList();
    });

/// An earlier create of this form went through though its answer was lost,
/// and the session [id] doesn't have what changed since.
class SessionAlreadyCreated implements Exception {
  const SessionAlreadyCreated(this.id);

  final String id;
}

/// Host actions: create, drafts, edit, reschedule, cancel, requests,
/// attendance and invitations. Each call goes through [TikumApi] and then
/// refreshes the providers that show the session; a call on an existing
/// session refreshes them also when the API refuses it, and an invitation
/// only then. Errors are thrown as [TikumApiException] (422 with a message
/// to show for invalid input, 409 for a state conflict such as a full
/// session).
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

  /// POST /sessions (status open) with the new session's [id]. With
  /// [draftId], publishes that draft instead (PATCH /sessions/{draftId}).
  Future<Session> create(
    Map<String, Object?> body, {
    required String id,
    String? draftId,
  }) => _save(body, 'open', id, draftId);

  /// POST /sessions with status draft and the new draft's [id], or updates
  /// the draft [draftId]. With [createTried], [create] was sent for this
  /// form before, so its session may be published already.
  Future<Session> saveDraft(
    Map<String, Object?> body, {
    required String id,
    String? draftId,
    bool createTried = false,
  }) => _save(body, 'draft', id, draftId, createTried: createTried);

  /// The app picks a new session's [id], so its cover can be uploaded first
  /// and a create sent again after a lost answer finds the stored session
  /// (sessions.md § Repeating a create). When the form changed in between,
  /// the API answers SESSION_ID_CONFLICT and the changes go to that session.
  ///
  /// Throws [SessionAlreadyCreated] when that session is published and
  /// can't take them: a draft's never go to it, and the API refuses others
  /// (IMPORTANT_CHANGE).
  Future<Session> _save(
    Map<String, Object?> body,
    String status,
    String id,
    String? draftId, {
    bool createTried = false,
  }) async {
    Future<Object?> patch(String id) async {
      if (status == 'draft') {
        if (createTried) await _checkNotCreated(id);
        return _api.patch('/sessions/$id', body: _encode(body));
      }
      try {
        return await _api.patch(
          '/sessions/$id',
          body: _encode({...body, 'status': status}),
        );
      } on TikumApiException catch (e) {
        if (e.statusCode == 409) await _checkNotCreated(id);
        rethrow;
      }
    }

    Object? json;
    if (draftId != null) {
      json = await patch(draftId);
    } else {
      try {
        json = await _api.post(
          '/sessions',
          body: _encode({...body, 'id': id, 'status': status}),
        );
      } on TikumApiException catch (e) {
        if (e.code != 'SESSION_ID_CONFLICT') rethrow;
        json = await patch(id);
      }
    }
    final session = Session.fromJson(asJson(json));
    _refresh(session.id);
    return session;
  }

  Future<void> _checkNotCreated(String id) async {
    final session = Session.fromJson(asJson(await _api.get('/sessions/$id')));
    if (session.status == 'draft') return;
    _refresh(id);
    throw SessionAlreadyCreated(id);
  }

  /// DELETE /sessions/{id} (drafts only; 204).
  Future<void> deleteDraft(String id) async {
    try {
      await _api.delete('/sessions/$id');
    } finally {
      _refresh(id);
    }
  }

  /// PATCH /sessions/{id}. Answers IMPORTANT_CHANGE, with nothing saved,
  /// when one of [changes] needs a new session ([reschedule]).
  Future<Session> update(String id, Map<String, Object?> changes) async {
    try {
      final json = await _api.patch('/sessions/$id', body: _encode(changes));
      _refresh(id);
      return Session.fromJson(asJson(json));
    } on TikumApiException catch (e) {
      if (e.code != 'IMPORTANT_CHANGE') _refresh(id);
      rethrow;
    }
  }

  /// POST /sessions/{id}/reschedule. Returns the new session; the old one
  /// becomes rescheduled and its participants are invited again. [changes]
  /// carries the other edits (location, category, fee type, privacy, ...).
  /// 422 with `startTooSoonMessage` when [start] is less than 1 hour from
  /// now.
  Future<Session> reschedule(
    String id, {
    required DateTime start,
    required DateTime end,
    int deadlineHours = 1,
    bool? autoCancel,
    Map<String, Object?> changes = const {},
  }) async {
    try {
      final json = await _api.post(
        '/sessions/$id/reschedule',
        body: _encode({
          ...changes,
          'start_time': start,
          'end_time': end,
          'confirmation_deadline': start.subtract(
            Duration(hours: deadlineHours),
          ),
          'auto_cancel': ?autoCancel,
        }),
      );
      final session = Session.fromJson(asJson(json));
      _refresh(session.id);
      return session;
    } finally {
      _refresh(id);
    }
  }

  /// POST /sessions/{id}/cancel; [reason] is required (422 when blank).
  Future<Session> cancel(String id, String reason) async {
    try {
      final json = await _api.post(
        '/sessions/$id/cancel',
        body: {'reason': reason},
      );
      return Session.fromJson(asJson(json));
    } finally {
      _refresh(id);
    }
  }

  /// PATCH /sessions/{id}/participants/{user_id} {status: joined|rejected}.
  /// Approving fails with 409 when the session is full. The participants
  /// list reloads. A rejection can't be undone (participation.md).
  Future<void> respondToRequest(
    String sessionId,
    String userId,
    bool approve,
  ) async {
    try {
      await _api.patch(
        '/sessions/$sessionId/participants/$userId',
        body: {'status': approve ? 'joined' : 'rejected'},
      );
    } finally {
      _refresh(sessionId);
    }
  }

  /// PUT /sessions/{id}/attendance {attendance: [{user_id, attended}]}
  /// (participation.md); allowed from the start until 48 hours after the
  /// end. The list reloads.
  Future<void> saveAttendance(
    String sessionId,
    Map<String, bool?> attended,
  ) async {
    try {
      await _api.put(
        '/sessions/$sessionId/attendance',
        body: {
          'attendance': [
            for (final e in attended.entries)
              {'user_id': e.key, 'attended': e.value},
          ],
        },
      );
    } finally {
      _refresh(sessionId);
    }
  }

  /// POST /sessions/{id}/invitations {user_ids} (source friend); people
  /// already in the session or invited are skipped. It changes nothing but
  /// the participants' `invited`, so only a failure refreshes: the caller
  /// ends its invitations with [reloadParticipants].
  Future<void> invite(String sessionId, String userId) async {
    try {
      await _api.post(
        '/sessions/$sessionId/invitations',
        body: {
          'user_ids': [userId],
        },
      );
    } catch (_) {
      _refresh(sessionId);
      rethrow;
    }
  }

  void reloadParticipants(String sessionId) =>
      _ref.invalidate(participantsProvider(sessionId));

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
    _ref.invalidate(yourTicketsProvider);
    _ref.invalidate(homeFeedProvider);
    _ref.invalidate(draftsProvider);
    _ref.invalidate(sessionSearchProvider);
    // An answered request or under-minimum session moves to Earlier.
    _ref.invalidate(notificationsProvider);
    // Publishing makes the session chat, approving adds to it, cancelling
    // and rescheduling archive it, and an edit renames it (chats.md § Room
    // types and membership): the Social list and its dot (Me's
    // unread_chat_count).
    _ref.invalidate(chatsProvider);
    _ref.invalidate(meProvider);
    _ref.invalidate(userProfileProvider);
  }
}

final hostActionsProvider = Provider<HostActions>((ref) => HostActions(ref));

// ---------------------------------------------------------------- chat

/// Every page of GET /chats?filter=[filter] (chats.md § GET /chats).
Future<List<Json>> _chatPages(Ref ref, String filter) =>
    _allPages(ref.watch(apiProvider), '/chats', {'filter': filter});

List<ChatRoom> _chatRooms(Object? json, String? meId) => [
  for (final j in asJsonList(json)) ChatRoom.fromJson(j, meId: meId),
];

/// GET /chats `active` and `archived` at the same time: my chats, last
/// message first, with the archived session chats after them. Message
/// requests to me are in [chatRequestsProvider]. Kept on the device.
final chatsProvider = _kept<List<ChatRoom>>(
  'chats',
  (ref) async {
    final [active, archived] = await Future.wait([
      _chatPages(ref, 'active'),
      _chatPages(ref, 'archived'),
    ]);
    return [...active, ...archived];
  },
  _chatRooms,
  mine: true,
);

/// GET /chats?filter=requests: pending message requests to me. Kept on the
/// device.
final chatRequestsProvider = _kept<List<ChatRoom>>(
  'chat_requests',
  (ref) => _chatPages(ref, 'requests'),
  _chatRooms,
  mine: true,
);

/// GET /chats/{id}: one chat with its members, for the ChatHeader and the
/// read receipts. Kept on the device.
final chatProvider =
    AsyncNotifierProvider.family<Kept<ChatRoom>, ChatRoom, String>(
      (id) => Kept(
        'chat/$id',
        (ref) => ref.watch(apiProvider).get('/chats/$id'),
        (json, meId) => ChatRoom.fromJson(asJson(json), meId: meId),
        mine: true,
      ),
    );

/// When the other person of an open direct chat was last in the app, for its
/// header (me.md § Last seen): what [chatProvider] last loaded, or a newer
/// [LastSeenNotifier.refresh]. Null when they hide it.
final chatLastSeenProvider = NotifierProvider.autoDispose
    .family<LastSeenNotifier, DateTime?, String>(LastSeenNotifier.new);

class LastSeenNotifier extends Notifier<DateTime?> {
  LastSeenNotifier(this.chatId);

  final String chatId;

  @override
  DateTime? build() => ref
      .watch(chatProvider(chatId).select((room) => room.value))
      ?.otherLastSeenAt;

  /// GET /chats/{id} for this alone: reloading [chatProvider] sets every
  /// message's status again. Without an answer it keeps what it has, and so
  /// does an answer older than the room loaded meanwhile.
  Future<void> refresh() async {
    final r = ref;
    try {
      final json = await r.read(apiProvider).get('/chats/$chatId');
      if (!r.mounted) return;
      state = parseTimeOrNull(asJson(json)['other_last_seen_at']);
    } on TikumApiException catch (_) {}
  }
}

/// GET /chats/{id}/messages, oldest first, with statuses from [chatProvider]
/// ([_withStatuses]): the latest page and the older ones asked for since
/// ([ChatMessagesNotifier.loadOlder]). Kept on the device; the copy takes
/// its statuses from the room's own copy.
final chatMessagesProvider =
    AsyncNotifierProvider.family<
      ChatMessagesNotifier,
      List<ChatMessage>,
      String
    >(ChatMessagesNotifier.new);

class ChatMessagesNotifier extends AsyncNotifier<List<ChatMessage>>
    with KeepsCopy<List<ChatMessage>> {
  ChatMessagesNotifier(this.chatId);

  final String chatId;

  /// A page as the chat opens and scrolls (the API's default), and the most
  /// one request gives.
  static const _page = 30, _maxPage = 100;

  /// The loaded messages as the API sent them, newest first, without gaps.
  List<Json> _items = const [];

  /// `before` for the next older page; null once the first message is here.
  String? _older;

  /// When [_items] were asked for; null while they load, or couldn't.
  DateTime? _loadedAt;

  /// Whether the messages are here, with signed URLs that still work: those
  /// last an hour (storage.md § Reading files).
  bool get isFresh {
    final at = _loadedAt;
    return at != null &&
        tikumNow().difference(at) < const Duration(minutes: 50);
  }

  /// Keeps the latest page on the device ([KeepsCopy.showCopy]).
  late void Function(Object? json) _keep;

  late TikumApi _api;
  late String _meId;

  bool get hasOlder => _older != null;

  /// Loads the latest messages; again, as many as were loaded.
  @override
  Future<List<ChatMessage>> build() async {
    final r = ref;
    final askedAt = tikumNow();
    _loadedAt = null;
    _api = r.watch(apiProvider);
    // A room that loaded again brings others' reads: only the statuses
    // change. While the messages load too, they take the room at the end.
    r.listen(chatProvider(chatId), (_, room) {
      if (room is AsyncData &&
          !room.isLoading &&
          state is AsyncData &&
          !state.isLoading) {
        _show();
      }
    });
    final keep = await showCopy('chat_messages/$chatId', (json, store) async {
      final room = await store.read('chat/$chatId');
      return _withStatuses(
        asJsonList(json),
        ChatRoom.fromJson(asJson(room), meId: store.userId),
        store.userId,
      );
    });
    final meId = await _myId(ref);
    final oldest = _items.lastOrNull;
    final items = <Json>[];
    String? older;
    do {
      final json = await _get({
        'limit': '${_items.length.clamp(_page, _maxPage)}',
        'before': ?older,
      });
      items.addAll(asItems(json));
      older = nextCursorOf(json);
    } while (older != null &&
        oldest != null &&
        _sentAt(items.last).isAfter(_sentAt(oldest)));
    if (!r.mounted) return const [];
    final room = await r.read(chatProvider(chatId).future);
    if (!r.mounted) return const [];
    _items = items;
    _loadedAt = askedAt;
    _older = older;
    _meId = meId;
    _keep = keep;
    _keepLatest();
    return _withStatuses(items, room, meId);
  }

  Future<Object?> _get(Map<String, String> query) =>
      _api.get('/chats/$chatId/messages', query: query);

  static DateTime _sentAt(Json message) => parseTime(message['sent_at']);

  bool _has(String id) => _items.any((m) => m['id'] == id);

  void _keepLatest() => _keep(_items.take(_page).toList());

  /// Shows [_items] with the statuses the room gives them now.
  void _show() {
    final room = ref.read(chatProvider(chatId)).value;
    if (room == null) return;
    state = AsyncData(_withStatuses(_items, room, _meId));
  }

  /// The [loadNewer] on its way for each message: my own comes back over
  /// Realtime while its POST is still being answered.
  final _coming = <String, Future<void>>{};

  /// Loads the messages after the newest loaded one, unless [id], known to
  /// have come, is here already.
  Future<void> loadNewer(String id) =>
      _coming[id] ??= _loadNewer(id).whenComplete(() => _coming.remove(id));

  Future<void> _loadNewer(String id) async {
    // A load on its way may bring it.
    await future.then((_) {}, onError: (Object _) {});
    if (!ref.mounted || _has(id)) return;
    final r = ref;
    // Nothing to load after (an empty chat, a failed load): from the start.
    if (_items.isEmpty) {
      r.invalidateSelf();
      return;
    }
    final newer = <Json>[];
    try {
      String? after = _items.first['id'] as String;
      do {
        final json = await _get({'limit': '$_maxPage', 'after': after!});
        newer.addAll(asItems(json));
        after = nextCursorOf(json);
      } while (after != null);
    } on TikumApiException catch (_) {
      // Loading again retries ([tikumRetry]) and shows the error.
      if (r.mounted) r.invalidateSelf();
      return;
    }
    if (!r.mounted) return;
    // Another message's load may have brought some of these.
    _items = [
      for (final m in newer.reversed)
        if (!_has(m['id'] as String)) m,
      ..._items,
    ];
    _keepLatest();
    _show();
  }

  /// Loads the next older page. Throws [TikumApiException].
  Future<void> loadOlder({int limit = _page}) async {
    // A reload on its way ends where the list did as it started: it would
    // take this page out again.
    await future.then((_) {}, onError: (Object _) {});
    if (!ref.mounted) return;
    final r = ref;
    final before = _older;
    if (before == null) return;
    final json = await _get({'limit': '$limit', 'before': before});
    // Loaded again meanwhile, or this page came from another call.
    if (!r.mounted || _older != before) return;
    _items = [..._items, ...asItems(json)];
    _older = nextCursorOf(json);
    _show();
  }

  /// Loads older pages up to the first message after [since] (null: up to
  /// the first message of all). Throws [TikumApiException].
  Future<void> loadBackTo(DateTime? since) async {
    while (_older != null &&
        (since == null || _sentAt(_items.last).isAfter(since))) {
      await loadOlder(limit: _maxPage);
    }
  }

  /// Loads older pages up to message [id]; false when I can't see it (it
  /// was deleted for me). Throws [TikumApiException].
  // ponytail: loads everything between; page around the message (`around`)
  // if jumps across thousands of messages get slow.
  Future<bool> loadTo(String id) async {
    if (_has(id)) return true;
    final message = await loadOne(id);
    if (message == null) return false;
    await loadBackTo(message.sentAt.subtract(const Duration(milliseconds: 1)));
    return _has(id);
  }

  /// Message [id] with fresh signed URLs, which it also gets here if it's
  /// loaded; null when I can't see it. Throws [TikumApiException].
  Future<ChatMessage?> loadOne(String id) async {
    final r = ref;
    final json = await _get({'around': id, 'limit': '1'});
    final message = asItems(json).firstOrNull;
    if (message == null) return null;
    // Not while a reload is on its way: it brings the message itself.
    if (r.mounted && !state.isLoading && _has(id)) {
      _items = [for (final m in _items) m['id'] == id ? message : m];
      _show();
    }
    // [r] is gone when the chat loaded again meanwhile.
    return ChatMessage.fromJson(message, meId: await _myId(ref));
  }

  /// Lets go of the older pages, so the next load gets one page again.
  void dropOlder() {
    if (_items.length <= _page) return;
    _items = _items.take(_page).toList();
    _older = _items.last['id'] as String;
  }
}

/// One message of a chat, loaded on its own: the media viewer opens items
/// whose message the chat may not have loaded, and plays and saves files,
/// whose signed URLs last an hour (storage.md § Reading files).
final chatMessageProvider = FutureProvider.autoDispose
    .family<ChatMessage?, ({String chatId, String id})>(
      (ref, m) =>
          ref.read(chatMessagesProvider(m.chatId).notifier).loadOne(m.id),
    );

/// A room's message [items] as the API pages them, oldest first. Unsent
/// messages stay, without a status. My other messages are `read` once every
/// other member's `last_read_at` reaches them, else `sent`; in group and
/// session chats they also get how many have.
List<ChatMessage> _withStatuses(List<Json> items, ChatRoom room, String meId) {
  // Pages come newest first in the API's (sent_at, id) order: reversed,
  // oldest first with ties kept.
  final messages = [
    for (final j in items.reversed) ChatMessage.fromJson(j, meId: meId),
  ];
  final others = room.othersThan(meId).length;
  ChatMessage withStatus(ChatMessage m) {
    final readers = room.readersOf(m.sentAt, meId).length;
    return m.withStatus(
      readers > 0 && readers == others ? 'read' : 'sent',
      readers: room.isDirect ? null : readers,
    );
  }

  // Ended messages stay, as "Message unsent" or "Message removed by Tikum".
  return [
    for (final m in messages) m.isMine && !m.isUnsent ? withStatus(m) : m,
  ];
}

/// Chat actions. Each call goes through [TikumApi] and then refreshes the
/// chat providers, except [send], whose [ChatOutbox] refreshes once for
/// all the messages it sent. Errors are thrown as [TikumApiException]
/// (e.g. `409 CHAT_ARCHIVED`, `403 MESSAGE_NOT_ALLOWED`).
class ChatActions {
  ChatActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  /// A new message id (UUID v4). It names the message's Storage folder, so
  /// attachments are uploaded under it before [send].
  static String newMessageId() => const Uuid().v4();

  /// POST /chats/{id}/messages {id, content, attachments, reply_to_id,
  /// is_forwarded, mentions, mention_ranges, location}. [text] is the message
  /// or the caption. A retry with the same [messageId] returns the stored
  /// message instead of a duplicate, so the body leaves out `is_forwarded` and
  /// the mentions when they're the defaults, the same on every try.
  /// Doesn't refresh: see [ChatOutbox].
  Future<ChatMessage> send(
    String chatId,
    String text, [
    List<NewAttachment> attachments = const [],
    String? messageId,
    String? replyToId,
    bool isForwarded = false,
    List<String> mentions = const [],
    List<MentionRange> mentionRanges = const [],
    ChatLocation? location,
  ]) async {
    final content = text.trim();
    final json = await _api.post(
      '/chats/$chatId/messages',
      body: {
        'id': messageId ?? newMessageId(),
        if (content.isNotEmpty) 'content': content,
        if (attachments.isNotEmpty)
          'attachments': [for (final a in attachments) a.toJson()],
        'reply_to_id': ?replyToId,
        if (isForwarded) 'is_forwarded': true,
        if (mentions.isNotEmpty) 'mentions': mentions,
        if (mentionRanges.isNotEmpty)
          'mention_ranges': [for (final r in mentionRanges) r.toJson()],
        'location': ?location?.toJson(),
      },
    );
    final meId = _ref.read(meProvider).value?.id;
    return ChatMessage.fromJson(asJson(json), meId: meId);
  }

  /// PATCH /chats/{id}/messages/{message_id} {content, mention_ranges}: my
  /// text message, within 15 minutes of sending it (`409 EDIT_WINDOW_CLOSED`
  /// after, `404 NOT_FOUND` once unsent). [mentionRanges] are the places of
  /// its mentions in the new text.
  Future<ChatMessage> edit(
    String chatId,
    String messageId,
    String content, [
    List<MentionRange> mentionRanges = const [],
  ]) async {
    final json = await _api.patch(
      '/chats/$chatId/messages/$messageId',
      body: {
        'content': content.trim(),
        if (mentionRanges.isNotEmpty)
          'mention_ranges': [for (final r in mentionRanges) r.toJson()],
      },
    );
    _refresh(chatId);
    final meId = _ref.read(meProvider).value?.id;
    return ChatMessage.fromJson(asJson(json), meId: meId);
  }

  /// PUT /chats/{id}/pinned-message {message_id}: pins a text message,
  /// replacing the room's earlier pin (`403 NOT_HOST` for a session chat
  /// member who isn't the host). `204`: the room is reloaded.
  Future<void> pin(String chatId, String messageId) async {
    await _api.put(
      '/chats/$chatId/pinned-message',
      body: {'message_id': messageId},
    );
    _refresh(chatId);
  }

  /// DELETE /chats/{id}/pinned-message. `204`: the room is reloaded.
  Future<void> unpin(String chatId) async {
    await _api.delete('/chats/$chatId/pinned-message');
    _refresh(chatId);
  }

  /// POST /chats/{id}/read, for messages the user has seen. [counted]: Me's
  /// unread_chat_count (the Social tab's dot) may include them, so Me loads
  /// again; not for one that came while the chat was open. The chat itself
  /// doesn't: my read changes nothing in it.
  Future<void> markRead(String chatId, {required bool counted}) async {
    await _api.post('/chats/$chatId/read');
    refreshLists();
    if (counted) _ref.invalidate(meProvider);
  }

  /// Loads the room and its loaded messages again, without marking it read
  /// (realtime.md § Handling events). Done once both are in, or failed. The
  /// lists are left to the chat screen, which knows when ([refreshLists]).
  Future<void> reload(String chatId) async {
    _ref.invalidate(chatProvider(chatId));
    _ref.invalidate(chatMessagesProvider(chatId));
    void failed(Object _) {}
    await _ref.read(chatProvider(chatId).future).then((_) {}, onError: failed);
    await _ref
        .read(chatMessagesProvider(chatId).future)
        .then((_) {}, onError: failed);
  }

  /// [reload] for change signals, by their times [changedAt]: when all were
  /// reads, the room alone, which has all a read changes. The API stores a
  /// read's time as the reader's `last_read_at` too, in one transaction, and
  /// answers it to the millisecond. A time no member has (a reaction, a pin,
  /// a read that a newer one replaced) loads the messages as well. The lists
  /// are left to the chat screen.
  Future<void> reloadChanged(
    String chatId,
    Iterable<DateTime> changedAt,
  ) async {
    final messages = chatMessagesProvider(chatId);
    _ref.invalidate(chatProvider(chatId));
    try {
      final room = await _ref.read(chatProvider(chatId).future);
      final reads = {
        for (final m in room.memberRows) m.lastReadAt?.millisecondsSinceEpoch,
      };
      if (changedAt.every((t) => reads.contains(t.millisecondsSinceEpoch)) &&
          _ref.read(messages.notifier).isFresh) {
        return;
      }
    } on Object catch (_) {
      // Without the room, nobody knows what changed.
    }
    if (!_ref.mounted) return; // signed out meanwhile
    _ref.invalidate(messages);
    await _ref.read(messages.future).then((_) {}, onError: (Object _) {});
  }

  /// DELETE /chats/{id}/messages/{message_id} (own text messages; final).
  /// The screen's Undo delays this call instead of reverting it.
  Future<void> unsend(String chatId, String messageId) async {
    await _api.delete('/chats/$chatId/messages/$messageId');
    _refresh(chatId);
  }

  /// PUT /chats/{id}/messages/{message_id}/reaction {emoji}: my one
  /// reaction, replacing another emoji.
  Future<void> react(String chatId, String messageId, String emoji) async {
    await _api.put(
      '/chats/$chatId/messages/$messageId/reaction',
      body: {'emoji': emoji},
    );
    _refresh(chatId);
  }

  /// DELETE /chats/{id}/messages/{message_id}/reaction.
  Future<void> unreact(String chatId, String messageId) async {
    await _api.delete('/chats/$chatId/messages/$messageId/reaction');
    _refresh(chatId);
  }

  /// POST /chats/{id}/messages/{message_id}/hide: Delete for me (final).
  /// The screen's Undo delays this call, as for [unsend].
  Future<void> hide(String chatId, String messageId) async {
    await _api.post('/chats/$chatId/messages/$messageId/hide');
    _refresh(chatId);
  }

  /// The id of the direct chat with [userId]: a friend's from the loaded
  /// chats, else from POST /chats {type: direct, user_id}, which finds it or
  /// makes a new one (a message request when we are not friends).
  Future<String> openDirect(String userId) async {
    final known = _friendChat(userId);
    if (known != null) return known;
    final json = await _api.post(
      '/chats',
      body: {'type': 'direct', 'user_id': userId},
    );
    refreshLists();
    return asJson(json)['id'] as String;
  }

  /// The direct chat with [userId] in the loaded chats, never loading them
  /// for it. Only a friend's: the API refuses a chat once either of us
  /// blocked the other, which ends the friendship. The device copy may be
  /// from before that.
  String? _friendChat(String userId) {
    if (!_ref.read(chatsProvider.exists)) return null;
    final chats = _ref.read(chatsProvider).value;
    if (chats == null || _ref.read(chatsProvider.notifier).showsCopy) {
      return null;
    }
    for (final ChatRoom(:id, :otherUser) in chats) {
      if (otherUser?.id == userId && otherUser!.isFriend) return id;
    }
    return null;
  }

  /// POST /chats {type: group, name, member_ids} (friends only). Returns
  /// the new chat id.
  Future<String> createGroup(String name, List<String> memberIds) async {
    final json = await _api.post(
      '/chats',
      body: {'type': 'group', 'name': name, 'member_ids': memberIds},
    );
    refreshLists();
    return asJson(json)['id'] as String;
  }

  /// POST /chats/{id}/members {user_ids}: adds friends to a group.
  Future<void> addMembers(String chatId, List<String> userIds) async {
    await _api.post('/chats/$chatId/members', body: {'user_ids': userIds});
    _refresh(chatId);
  }

  /// POST /chats/{id}/leave: out of a group. The chat itself isn't loaded
  /// again: from now on the API answers it with `404`. Me is, whose
  /// unread_chat_count may have included it.
  Future<void> leaveGroup(String chatId) async {
    await _api.post('/chats/$chatId/leave');
    refreshLists();
    _ref.invalidate(meProvider);
  }

  /// PATCH /chats/{id} {request_status: accepted|declined}. Accepting
  /// moves the chat to the Messages list; declining is "Delete" (final).
  Future<ChatRoom> respondToRequest(String chatId, bool accept) =>
      _patch(chatId, {'request_status': accept ? 'accepted' : 'declined'});

  /// PATCH /chats/{id} {is_muted}.
  Future<ChatRoom> mute(String chatId, bool muted) =>
      _patch(chatId, {'is_muted': muted});

  /// PATCH /chats/{id} {is_pinned}: on top of my Messages, at most 3
  /// (`409 PIN_LIMIT`). Pinning an archived chat unarchives it.
  Future<ChatRoom> setPinned(String chatId, bool pinned) =>
      _patch(chatId, {'is_pinned': pinned});

  /// PATCH /chats/{id} {is_archived_for_me}: into my Archived section and
  /// out of the unread badge, still writable. Archiving unpins.
  Future<ChatRoom> setArchivedForMe(String chatId, bool archived) =>
      _patch(chatId, {'is_archived_for_me': archived});

  /// GET /chats/{id}/messages?q=: one page of the text messages containing
  /// [q], newest first; [before] is the previous page's cursor (chats.md §
  /// Search in a chat).
  Future<(List<ChatMessage>, String?)> search(
    String chatId,
    String q, {
    String? before,
  }) async {
    final json = await _api.get(
      '/chats/$chatId/messages',
      query: {'q': q, 'limit': '20', 'before': ?before},
    );
    final meId = _ref.read(meProvider).value?.id;
    return (
      [for (final j in asItems(json)) ChatMessage.fromJson(j, meId: meId)],
      nextCursorOf(json),
    );
  }

  /// GET /chats/{id}/media: one page of the room's photos and videos,
  /// newest first; [cursor] is the previous page's `next_cursor`.
  Future<(List<ChatMediaItem>, String?)> media(
    String chatId, {
    String? cursor,
  }) async {
    final json = await _api.get(
      '/chats/$chatId/media',
      query: {'limit': '30', 'cursor': ?cursor},
    );
    return (
      asItems(json).map(ChatMediaItem.fromJson).toList(),
      nextCursorOf(json),
    );
  }

  Future<ChatRoom> _patch(String chatId, Map<String, Object?> body) async {
    final json = await _api.patch('/chats/$chatId', body: body);
    final room = ChatRoom.fromJson(
      asJson(json),
      meId: _ref.read(meProvider).value?.id,
    );
    refreshLists();
    _ref.invalidate(chatProvider(chatId));
    // Answering a request, archiving and pinning (which unarchives) change
    // Me's unread_chat_count and message_request_count: the Social tab dot.
    _ref.invalidate(meProvider);
    return room;
  }

  /// The lists load again once they're on screen.
  void refreshLists() {
    if (!_ref.mounted) return; // signed out meanwhile
    _ref.invalidate(chatsProvider);
    _ref.invalidate(chatRequestsProvider);
  }

  void _refresh(String chatId) {
    if (!_ref.mounted) return;
    refreshLists();
    _ref.invalidate(chatProvider(chatId));
    _ref.invalidate(chatMessagesProvider(chatId));
  }

  /// After the [ChatOutbox]'s sends: message [sent], the last one stored,
  /// and those before it load. The whole chat does when [changed]: a refused
  /// send shows the room has, and a reply accepts a message request.
  void _afterSends(String chatId, {String? sent, required bool changed}) {
    if (changed) return _refresh(chatId);
    refreshLists();
    // Not for a chat that isn't loaded (a forward).
    if (sent != null && _ref.read(chatMessagesProvider(chatId).exists)) {
      unawaited(
        _ref.read(chatMessagesProvider(chatId).notifier).loadNewer(sent),
      );
    }
  }
}

final chatActionsProvider = Provider<ChatActions>((ref) => ChatActions(ref));

/// Where an [OutgoingMessage] is.
enum OutgoingStatus { sending, sent, failed }

/// A message written on this device that the chat's messages don't have
/// yet. It shows after them, with a clock, a ✓ or an alert.
class OutgoingMessage {
  OutgoingMessage({
    required this.id,
    required this.text,
    required this.attachments,
    required this.device,
    required this.writtenAt,
    this.replyTo,
    this.isForwarded = false,
    this.mentions = const [],
    this.mentionRanges = const [],
    this.location,
    this.status = OutgoingStatus.sending,
    this.sentAt,
    this.error,
    this.restored = false,
    String? folder,
    Map<PickedMedia, String>? uploaded,
  }) : folder = folder ?? id,
       uploaded = uploaded ?? {};

  /// One the last run of the app couldn't send, from [toStore]'s [json]. A
  /// photo whose file is gone comes back empty.
  static Future<OutgoingMessage> fromStore(Json json, LocalStore store) async {
    final folder = json['folder'] as String;
    final writtenAt = parseTime(json['written_at']);
    final device = <PickedMedia>[];
    final uploaded = <PickedMedia, String>{};
    for (final (i, m) in asJsonList(json['media']).indexed) {
      Future<PickedImage> image(String key, String type) async =>
          PickedImage(await store.readFile(key) ?? Uint8List(0), type);
      final key = _fileKey(folder, i);
      final media = switch (m['content_type']) {
        final String type => await image(key, type),
        _ => PickedVideo(
          path: store.file(key).path,
          thumbnail: await image(_posterKey(folder, i), 'image/jpeg'),
          durationMs: m['duration_ms'] as int,
          width: m['width'] as int,
          height: m['height'] as int,
          sizeBytes: m['size_bytes'] as int,
        ),
      };
      device.add(media);
      // Kept however old: the API may have the message with these files,
      // although its answer was lost, and refuses the id with others.
      if (m['uploaded'] case final String path) uploaded[media] = path;
      if ((media, m['poster_uploaded']) case (
        PickedVideo(:final thumbnail),
        final String path,
      )) {
        uploaded[thumbnail] = path;
      }
    }
    final quote = json['reply_to'];
    return OutgoingMessage(
      id: json['id'] as String,
      text: json['text'] as String,
      attachments: const [],
      device: device,
      writtenAt: writtenAt,
      replyTo: quote == null ? null : MessageQuote.fromJson(asJson(quote)),
      isForwarded: json['is_forwarded'] as bool,
      mentions: [for (final id in json['mentions'] as List) id as String],
      // None from an earlier build. The API may have the message without
      // them, although its answer was lost, so they aren't added.
      mentionRanges: asJsonList(json['mention_ranges'])
          .map(MentionRange.fromJson)
          .toList(),
      location: ChatLocation.fromJsonOrNull(json['location']),
      status: OutgoingStatus.failed,
      restored: true,
      folder: folder,
      uploaded: uploaded,
    );
  }

  /// The message id, made before anything is uploaded: it's part of the
  /// upload path (chats.md, uploads.md), and a retry with it can't
  /// duplicate the message.
  final String id;
  final String text;

  /// The message this one replies to.
  final MessageQuote? replyTo;

  /// Sent with the "Forwarded" label (chats.md § Forwarding).
  final bool isForwarded;

  /// The user ids "@Name" in [text] stands for (chats.md § Mentions).
  final List<String> mentions;

  /// Where [text] has them.
  final List<MentionRange> mentionRanges;

  /// A shared location (chats.md § Share a location); [text] is its
  /// caption.
  final ChatLocation? location;

  /// Sample-mode picks, sent as they are.
  final List<NewAttachment> attachments;

  /// Device photos and compressed videos, uploaded before the POST.
  final List<PickedMedia> device;
  final DateTime writtenAt;
  final OutgoingStatus status;

  /// When the API stored it, once it's [OutgoingStatus.sent].
  final DateTime? sentAt;

  /// It comes from an earlier run of the app: its files may be gone.
  final bool restored;

  /// Names its files on the device: its first [id].
  final String folder;

  /// The API's reason for the last failure.
  final String? error;

  /// The stored path of each file already uploaded under [id] (a video's
  /// poster has its own entry). Send again reuses them, so a retry neither
  /// duplicates the message nor uploads a file twice (architecture.md §
  /// Uploads).
  final Map<PickedMedia, String> uploaded;

  bool get isFailed => status == OutgoingStatus.failed;

  /// What its status icon announces.
  String get statusLabel => switch (status) {
    OutgoingStatus.sending => 'Sending',
    OutgoingStatus.sent => 'Sent',
    OutgoingStatus.failed => 'Not sent',
  };

  /// What the device keeps of it until it's sent. Its photos and videos are
  /// files of their own ([_fileKey]). Sample-mode picks aren't kept: sample
  /// data has no store.
  Json toStore() => {
    'id': id,
    'folder': folder,
    'text': text,
    'written_at': timeToJson(writtenAt),
    'reply_to': replyTo?.toJson(),
    'is_forwarded': isForwarded,
    'mentions': mentions,
    'mention_ranges': [for (final r in mentionRanges) r.toJson()],
    'location': location?.toJson(),
    'media': [
      for (final m in device)
        {
          'uploaded': uploaded[m],
          ...switch (m) {
            PickedImage() => {'content_type': m.contentType},
            PickedVideo() => {
              'duration_ms': m.durationMs,
              'width': m.width,
              'height': m.height,
              'size_bytes': m.sizeBytes,
              'poster_uploaded': uploaded[m.thumbnail],
            },
          },
        },
    ],
  };

  static String _fileKey(String folder, int index) =>
      'chat_media/$folder/$index';
  static String _posterKey(String folder, int index) =>
      '${_fileKey(folder, index)}-poster';

  /// A [newId] starts over: its files go to the new id's folder, so they're
  /// uploaded again.
  OutgoingMessage _as(
    OutgoingStatus status, {
    DateTime? sentAt,
    String? error,
    String? newId,
  }) => OutgoingMessage(
    id: newId ?? id,
    text: text,
    attachments: attachments,
    device: device,
    writtenAt: writtenAt,
    replyTo: replyTo,
    isForwarded: isForwarded,
    mentions: mentions,
    mentionRanges: mentionRanges,
    location: location,
    status: status,
    sentAt: sentAt,
    error: error,
    restored: restored,
    folder: folder,
    uploaded: newId == null ? uploaded : null,
  );
}

/// One chat's [OutgoingMessage]s. [send] shows a message at once, so the
/// next one can be written while it goes out. Messages are uploaded and
/// posted one at a time in the order written, since the API sets
/// `sent_at` when it stores one, and they keep going after the chat is
/// left. They load once the queue is empty, not after each message.
///
/// Until it's sent, a message is also kept on the device
/// ([unsentStoreProvider]), under the same id: one that the app closed on
/// comes back as not sent, and goes out only when the user sends it again.
/// Signing out (a new [apiProvider]) drops the queue and what is kept.
class ChatOutbox extends Notifier<List<OutgoingMessage>> {
  ChatOutbox(this.chatId);

  final String chatId;

  late TikumApi _api;
  LocalStore? _store;
  bool _draining = false;

  /// Done once the messages kept on the device are in the queue again:
  /// writing the queue before that would lose them.
  late Future<void> _restored;

  String get _key => 'chat_outbox/$chatId';

  @override
  List<OutgoingMessage> build() {
    _api = ref.watch(apiProvider);
    _store = ref.watch(unsentStoreProvider);
    _restored = _restore();
    return [];
  }

  Future<void> _restore() async {
    final store = _store;
    final json = await store?.read(_key);
    if (store == null || json is! List) return;
    final kept = <OutgoingMessage>[];
    for (final m in json) {
      try {
        kept.add(await OutgoingMessage.fromStore(asJson(m), store));
      } on Object catch (_) {
        // Another version of the app wrote it.
      }
    }
    if (kept.isEmpty || !_current || !identical(store, _store)) return;
    state = [...kept, ...state];
  }

  /// Keeps what isn't sent yet on the device.
  Future<void> _save() async {
    final store = _store;
    if (store == null) return;
    await _restored;
    if (!_current || !identical(store, _store)) return;
    final waiting = [
      for (final o in state)
        if (o.status != OutgoingStatus.sent) o.toStore(),
    ];
    await (waiting.isEmpty ? store.delete(_key) : store.write(_key, waiting));
  }

  /// Keeps [o]'s photos and videos: a photo is only in memory, and the
  /// uploader deletes a compressed video's file when the app next starts.
  void _keepFiles(OutgoingMessage o) {
    final store = _store;
    if (store == null) return;
    for (final (i, m) in o.device.indexed) {
      final key = OutgoingMessage._fileKey(o.folder, i);
      switch (m) {
        case PickedImage():
          unawaited(store.keepFile(key, bytes: m.bytes));
        case PickedVideo():
          unawaited(store.keepFile(key, path: m.path));
          unawaited(
            store.keepFile(
              OutgoingMessage._posterKey(o.folder, i),
              bytes: m.thumbnail.bytes,
            ),
          );
      }
    }
  }

  /// [o] is sent or deleted: deletes the files it had on the device, the
  /// compressed videos and the kept ones (architecture.md § Uploads).
  void _dropFiles(OutgoingMessage o, MediaUploader? uploader) {
    for (final (i, m) in o.device.indexed) {
      unawaited(_store?.deleteFile(OutgoingMessage._fileKey(o.folder, i)));
      if (m is! PickedVideo) continue;
      unawaited(_store?.deleteFile(OutgoingMessage._posterKey(o.folder, i)));
      uploader?.discard(m);
    }
  }

  /// Fails a message from an earlier run whose files are gone, before
  /// anything is uploaded.
  Future<void> _checkFiles(OutgoingMessage o) async {
    if (!o.restored) return;
    for (final (i, m) in o.device.indexed) {
      final there = switch (m) {
        PickedImage() => o.uploaded.containsKey(m) || m.bytes.isNotEmpty,
        PickedVideo(:final thumbnail) =>
          (o.uploaded.containsKey(thumbnail) || thumbnail.bytes.isNotEmpty) &&
              (o.uploaded.containsKey(m) ||
                  (await _store?.hasFile(
                        OutgoingMessage._fileKey(o.folder, i),
                      ) ??
                      false)),
      };
      if (!there) {
        throw const TikumApiException(
          0,
          "This photo or video isn't on your phone anymore",
        );
      }
    }
  }

  /// Still the account the messages were written in, whose client is [api]
  /// for a send that may outlive it.
  bool _isCurrent(TikumApi api) =>
      ref.mounted && identical(ref.read(apiProvider), api);
  bool get _current => _isCurrent(_api);

  /// [attachments] are sample-mode picks; [device] media are uploaded
  /// first, and each compressed video's file is deleted once it's sent.
  /// [replyTo] makes it a reply, [isForwarded] a forwarded copy,
  /// [mentions] are its "@Name"s, and [location]
  /// makes it a shared location with [text] as the caption.
  void send(
    String text, {
    List<NewAttachment> attachments = const [],
    List<PickedMedia> device = const [],
    MessageQuote? replyTo,
    bool isForwarded = false,
    List<MentionRange> mentions = const [],
    ChatLocation? location,
  }) {
    final message = OutgoingMessage(
      id: ChatActions.newMessageId(),
      text: text.trim(),
      attachments: attachments,
      device: device,
      writtenAt: tikumNow(),
      replyTo: replyTo,
      isForwarded: isForwarded,
      mentions: {for (final m in mentions) m.userId}.toList(),
      mentionRanges: mentions,
      location: location,
    );
    state = [...state, message];
    _keepFiles(message);
    unawaited(_save());
    unawaited(_drain());
  }

  /// Send again: a message that wasn't sent goes back in the queue.
  void retry(String id) {
    state = [
      for (final o in state)
        o.id == id && o.isFailed ? o._as(OutgoingStatus.sending) : o,
    ];
    unawaited(_drain());
  }

  /// Deletes a message that wasn't sent, with its compressed videos.
  void remove(String id) {
    final removed = state.where((o) => o.id == id && o.isFailed).firstOrNull;
    if (removed == null) return;
    _dropFiles(removed, ref.read(mediaUploaderProvider));
    state = [
      for (final o in state)
        if (!identical(o, removed)) o,
    ];
    unawaited(_save());
  }

  /// Drops the messages that the chat's [loaded] ones, oldest first, now
  /// have. One the API stored before the newest of them is further back
  /// than they go.
  void forget(List<ChatMessage> loaded) {
    if (state.isEmpty || loaded.isEmpty) return;
    final ids = {for (final m in loaded) m.id};
    final newest = loaded.last.sentAt;
    bool stored(OutgoingMessage o) =>
        ids.contains(o.id) || (o.sentAt?.isBefore(newest) ?? false);
    final gone = state.where(stored).toList();
    if (gone.isEmpty) return;
    state = [
      for (final o in state)
        if (!stored(o)) o,
    ];
    // The API had it although its answer never came.
    for (final o in gone.where((o) => o.isFailed)) {
      _dropFiles(o, ref.read(mediaUploaderProvider));
    }
    unawaited(_save());
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    final api = _api;
    // Not what an earlier send, or run of the app, left as not sent.
    var refused = false;
    int failed() => state.where((o) => o.isFailed).length;
    try {
      while (_isCurrent(api)) {
        final next = state
            .where((o) => o.status == OutgoingStatus.sending)
            .firstOrNull;
        if (next == null) break;
        final before = failed();
        await _deliver(next, api);
        if (_isCurrent(api) && failed() > before) refused = true;
      }
    } finally {
      _draining = false;
    }
    if (!_isCurrent(api)) {
      // Another account signed in meanwhile: its messages waited.
      if (ref.mounted) unawaited(_drain());
      return;
    }
    final room = ref.read(chatProvider(chatId).exists)
        ? ref.read(chatProvider(chatId)).value
        : null;
    ref
        .read(chatActionsProvider)
        ._afterSends(
          chatId,
          sent: state
              .where((o) => o.status == OutgoingStatus.sent)
              .lastOrNull
              ?.id,
          changed: (room?.isIncomingRequest ?? false) || refused,
        );
  }

  Future<void> _deliver(OutgoingMessage o, TikumApi api) async {
    final uploader = ref.read(mediaUploaderProvider);
    final uploadedBefore = o.uploaded.isNotEmpty;
    final progress = ref.read(chatUploadProvider(chatId).notifier);
    try {
      await _checkFiles(o);
      final items = [...o.attachments];
      if (uploader != null) {
        // Every file to upload, weighed by size; a video's poster is a file
        // of its own. Send again counts the files already uploaded as done.
        final files = [
          for (final m in o.device)
            ...switch (m) {
              PickedImage() => <PickedMedia>[m],
              PickedVideo() => <PickedMedia>[m, m.thumbnail],
            },
        ];
        int size(PickedMedia m) => max(1, switch (m) {
          PickedImage(:final bytes) => bytes.length,
          PickedVideo(:final sizeBytes) => sizeBytes,
        });
        final total = files.fold(0, (sum, m) => sum + size(m));
        var done = files
            .where(o.uploaded.containsKey)
            .fold(0, (sum, m) => sum + size(m));
        final showProgress = files.any((m) => !o.uploaded.containsKey(m));
        var label = '';
        void report([double sending = 0]) {
          if (showProgress) progress.report((done + sending) / total, label);
        }

        Future<String> upload(PickedMedia media) async {
          final stored = o.uploaded[media];
          if (stored != null) return stored;
          final fields = {'chat_room_id': chatId, 'message_id': o.id};
          final path = uploader is ProgressMediaUploader
              ? await uploader.uploadWithProgress(
                  media,
                  purpose: 'chat_media',
                  fields: fields,
                  onProgress: (sent, of) =>
                      report(of > 0 ? size(media) * sent / of : 0),
                )
              : await uploader.upload(
                  media,
                  purpose: 'chat_media',
                  fields: fields,
                );
          o.uploaded[media] = path;
          unawaited(_save());
          done += size(media);
          report();
          return path;
        }

        for (var i = 0; i < o.device.length; i++) {
          final media = o.device[i];
          label = 'Uploading ${i + 1} of ${o.device.length}…';
          report();
          items.add(switch (media) {
            PickedImage() => NewAttachment.photo(await upload(media)),
            // Each video's poster frame goes into the same message folder.
            PickedVideo() => NewAttachment.video(
              await upload(media),
              thumbnailPath: await upload(media.thumbnail),
              durationSeconds: media.durationSeconds,
              width: media.width,
              height: media.height,
            ),
          });
        }
        // Uploaded: the bar fades out while the message is posted.
        progress.done();
      }
      if (!_isCurrent(api)) return;
      final sent = await ref
          .read(chatActionsProvider)
          .send(
            chatId,
            o.text,
            items,
            o.id,
            o.replyTo?.id,
            o.isForwarded,
            o.mentions,
            o.mentionRanges,
            o.location,
          );
      _dropFiles(o, uploader);
      if (!_isCurrent(api)) return;
      _replace(o, o._as(OutgoingStatus.sent, sentAt: sent.sentAt));
      unawaited(_save());
    } on TikumApiException catch (e) {
      if (!_isCurrent(api)) return;
      // The chat has it already ([forget]): only this answer was lost.
      if (!state.any((x) => identical(x, o))) return _dropFiles(o, uploader);
      // Storage deletes a file that no message uses after a day (storage.md
      // § Retention and cleanup): what an earlier try uploaded goes up again.
      if (e.code == 'INVALID_FILE_PATH') {
        o.uploaded.clear();
        if (uploadedBefore) return await _deliver(o, api);
      }
      // A lost response hid a stored first try that this one doesn't match
      // (chats.md: 409 MESSAGE_ID_CONFLICT): Send again starts over.
      _replace(
        o,
        o._as(
          OutgoingStatus.failed,
          error: e.message,
          newId: e.code == 'MESSAGE_ID_CONFLICT'
              ? ChatActions.newMessageId()
              : null,
        ),
      );
      unawaited(_save());
    } on Object catch (e, stack) {
      // Not a failed request (e.g. a file that can't be read): the message
      // shows as not sent, the error is reported, and the queue goes on.
      if (_isCurrent(api)) _replace(o, o._as(OutgoingStatus.failed));
      Zone.current.handleUncaughtError(e, stack);
    } finally {
      progress.done();
    }
  }

  void _replace(OutgoingMessage old, OutgoingMessage next) {
    state = [for (final o in state) identical(o, old) ? next : o];
  }
}

final chatOutboxProvider =
    NotifierProvider.family<ChatOutbox, List<OutgoingMessage>, String>(
      ChatOutbox.new,
    );

/// What a chat's composer holds: one per chat, written by every page of it
/// that is open. The text, the reply and the mentions are kept on the device
/// too ([keep]), so they outlive the app; the tray's photos and videos stay
/// until the app closes. Signing out drops it.
class ChatDraft extends ChangeNotifier {
  ChatDraft(String chatId, this._store, this._uploader)
    : _key = 'chat_draft/$chatId' {
    unawaited(_restore());
  }

  final String _key;
  final LocalStore? _store;
  final MediaUploader? _uploader;

  final text = TextEditingController();

  /// The mentions picked in [text]: user id to the name after "@".
  final mentions = <String, String>{};

  final _samples = <NewAttachment>[];
  final _device = <PickedMedia>[];
  MessageQuote? _replyTo;

  /// What the device has is this draft's: it was read, or written over.
  bool _known = false;
  bool _closed = false;

  /// How many videos are being compressed: a second pick can start before the
  /// first one's.
  int _preparing = 0;

  /// The message it replies to.
  MessageQuote? get replyTo => _replyTo;
  set replyTo(MessageQuote? quote) {
    _replyTo = quote;
    notifyListeners();
  }

  /// The tray: sample-mode picks, then device photos and compressed videos.
  List<NewAttachment> get samples => List.unmodifiable(_samples);
  List<PickedMedia> get device => List.unmodifiable(_device);
  int get attachmentCount => _samples.length + _device.length;

  bool get _hasText => text.text.trim().isNotEmpty || _replyTo != null;
  bool get _isEmpty => !_hasText && attachmentCount == 0;

  void addSamples(List<NewAttachment> picked) {
    _samples.addAll(picked);
    notifyListeners();
  }

  /// A picked video is being compressed; Send waits for it.
  bool get preparing => _preparing > 0;

  /// Adds device [picked] to the tray in order, each video once it's
  /// compressed, also after the chat is closed. [onRefused] gets what to say
  /// about a video that can't be sent.
  Future<void> addDevice(
    Iterable<PickedMedia> picked, {
    required void Function(String message) onRefused,
  }) async {
    for (final media in picked) {
      final ready = switch (media) {
        PickedImage() => media,
        PickedVideo() => await _compress(media, onRefused),
      };
      if (_closed) return;
      if (ready == null) continue;
      _device.add(ready);
      notifyListeners();
    }
  }

  /// The video, compressed, for the tray; null when it's refused: longer
  /// than a minute (checked before anything is compressed or uploaded),
  /// or still over the bucket's 50 MB.
  Future<PickedVideo?> _compress(
    PickedVideo video,
    void Function(String message) onRefused,
  ) async {
    if (video.durationSeconds > maxVideoSeconds) {
      onRefused('Choose a video up to 1 minute long');
      return null;
    }
    _preparing++;
    notifyListeners();
    final PickedVideo? compressed;
    try {
      compressed = await _uploader!.compressVideo(video);
    } finally {
      _preparing--;
      notifyListeners();
    }
    if (compressed == null) {
      onRefused("Couldn't prepare this video. Try another one.");
      return null;
    }
    if (_closed) {
      _discard(compressed); // signed out meanwhile
      return null;
    }
    if (compressed.sizeBytes > maxChatMediaBytes) {
      _discard(compressed);
      onRefused('Choose a video under 50 MB');
      return null;
    }
    // Re-encoding can nudge the length (60.4 s measures 61 s): the checked
    // original's goes with it, so the API's 1–60 never refuses it.
    return PickedVideo(
      path: compressed.path,
      thumbnail: compressed.thumbnail,
      durationMs: video.durationMs,
      width: compressed.width,
      height: compressed.height,
      sizeBytes: compressed.sizeBytes,
    );
  }

  /// [index] counts the tray. A second tap can come before the tray has
  /// redrawn.
  void removeAttachment(int index) {
    if (index >= attachmentCount) return;
    if (index < _samples.length) {
      _samples.removeAt(index);
    } else {
      _discard(_device.removeAt(index - _samples.length));
    }
    notifyListeners();
  }

  /// It was sent: its attachments are the message's now.
  void sent() {
    text.clear();
    mentions.clear();
    _samples.clear();
    _device.clear();
    _replyTo = null;
    notifyListeners();
    keep();
  }

  /// Keeps the text, the reply and the mentions on the device.
  void keep() {
    if (_closed || (!_hasText && !_known)) return;
    _known = true;
    unawaited(
      _hasText
          ? _store?.write(_key, {
              'text': text.text,
              'reply_to': _replyTo?.toJson(),
              'mentions': {...mentions},
            })
          : _store?.delete(_key),
    );
  }

  /// The draft an earlier run of the app left, unless something is written
  /// already.
  Future<void> _restore() async {
    final json = await _store?.read(_key);
    if (_closed || _known) return;
    _known = true;
    if (json == null || !_isEmpty) return;
    try {
      final draft = asJson(json);
      final quote = draft['reply_to'];
      final written = draft['text'] as String;
      _replyTo = quote == null ? null : MessageQuote.fromJson(asJson(quote));
      mentions.addAll(asJson(draft['mentions']).cast<String, String>());
      text.value = TextEditingValue(
        text: written,
        selection: TextSelection.collapsed(offset: written.length),
      );
      notifyListeners();
    } on Object catch (_) {
      // Another version of the app wrote it.
    }
  }

  /// The user signed out.
  void _close() {
    _closed = true;
    _device.forEach(_discard);
  }

  /// A compressed video's file is only needed for its message
  /// (architecture.md § Uploads).
  void _discard(PickedMedia media) {
    if (media is PickedVideo) _uploader?.discard(media);
  }
}

final chatDraftProvider = Provider.family<ChatDraft, String>((ref, chatId) {
  ref.watch(apiProvider); // one per account
  final draft = ChatDraft(
    chatId,
    ref.watch(unsentStoreProvider),
    ref.watch(mediaUploaderProvider),
  );
  ref.onDispose(draft._close);
  return draft;
});

/// How far a chat's [ChatOutbox] is with uploading the device media of the
/// message going out: the uploaded fraction (0–1) and the composer's hint,
/// e.g. "Uploading 1 of 2…". Null while nothing uploads.
typedef ChatUpload = ({double progress, String label});

class ChatUploadNotifier extends Notifier<ChatUpload?> {
  @override
  ChatUpload? build() => null;

  /// Steps of less than 1% within one file are skipped, so the composer
  /// isn't rebuilt for every chunk sent.
  void report(double progress, String label) {
    if (!ref.mounted) return;
    final value = progress.clamp(0.0, 1.0);
    final shown = state;
    if (shown != null &&
        shown.label == label &&
        value < 1 &&
        (value - shown.progress).abs() < 0.01) {
      return;
    }
    state = (progress: value, label: label);
  }

  void done() {
    if (ref.mounted) state = null;
  }
}

final chatUploadProvider =
    NotifierProvider.family<ChatUploadNotifier, ChatUpload?, String>(
      (_) => ChatUploadNotifier(),
    );

// ---------------------------------------------------------------- notifications

/// The GET /notifications query for one group of [tab]
/// (notifications.md § GET /notifications).
Map<String, String> notificationsQuery(
  String tab, {
  required bool needsAction,
  String? cursor,
}) => {'tab': tab, 'needs_action': '$needsAction', 'cursor': ?cursor};

/// One tab of the Notifications screen, as the screen loads it with two
/// calls at the same time: `needs_action=true` (every page) for "Waiting for
/// you", and the first page of `needs_action=false`; [loadMore] appends the
/// next page. What the two calls load is kept on the device.
class NotificationsNotifier extends AsyncNotifier<NotificationsTab>
    with KeepsCopy<NotificationsTab> {
  NotificationsNotifier(this.tab);

  /// `sessions`, `friends` or `system`.
  final String tab;

  bool _loadingMore = false;

  /// A page that failed to load: scrolling doesn't ask for it again until
  /// the tab reloads (pull to refresh, the foreground, a push).
  String? _failedCursor;

  @override
  Future<NotificationsTab> build() async {
    _failedCursor = null;
    final key = 'notifications/$tab';
    final keep = await showCopy(key, (json, _) => _decode(json));
    final api = ref.watch(apiProvider);
    final [needsAction, rest] = await Future.wait([
      _allPages(
        api,
        '/notifications',
        notificationsQuery(tab, needsAction: true),
      ),
      _page(api),
    ]);
    final json = {'needs_action': needsAction, 'rest': rest};
    final value = _decode(json);
    keep(json);
    return value;
  }

  /// `{needs_action: Notification[], rest: the first other page}`.
  NotificationsTab _decode(Object? json) {
    final rest = NotificationsPage.fromJson(asJson(asJson(json)['rest']));
    return NotificationsTab(
      tab: tab,
      needsAction: asJsonList(asJson(json)['needs_action'])
          .map(TikumNotification.fromJson)
          .toList(),
      items: rest.items,
      nextCursor: rest.nextCursor,
      unreadCounts: rest.unreadCounts,
    );
  }

  /// One page of the other notifications, the first without a [cursor].
  Future<Object?> _page(TikumApi api, {String? cursor}) => api.get(
    '/notifications',
    query: notificationsQuery(tab, needsAction: false, cursor: cursor),
  );

  /// Appends the next page of the other notifications, if there is one.
  /// Not on the device copy: its pages make way for the API's.
  Future<void> loadMore() async {
    final current = state.value;
    final cursor = current?.nextCursor;
    if (current == null ||
        cursor == null ||
        cursor == _failedCursor ||
        _loadingMore ||
        showsCopy) {
      return;
    }
    _loadingMore = true;
    try {
      final page = NotificationsPage.fromJson(
        asJson(await _page(ref.read(apiProvider), cursor: cursor)),
      );
      // Loaded again meanwhile: the page belongs to the list before that.
      if (!ref.mounted || state.isLoading || !identical(state.value, current)) {
        return;
      }
      state = AsyncData(current.withPage(page));
    } on TikumApiException catch (_) {
      // The list keeps what it has; the scroll handler fires this without
      // waiting, so the error isn't thrown on.
      _failedCursor = cursor;
    } finally {
      _loadingMore = false;
    }
  }
}

/// GET /notifications?tab=sessions|friends|system, see
/// [NotificationsNotifier]. Every tab has the unread counts of all three.
final notificationsProvider =
    AsyncNotifierProvider.family<
      NotificationsNotifier,
      NotificationsTab,
      String
    >(NotificationsNotifier.new);

/// Unread notifications in all tabs (`unread_counts`).
final unreadNotificationsCountProvider = FutureProvider<int>((ref) async {
  final tab = await ref.watch(notificationsProvider('sessions').future);
  return tab.unreadTotal;
});

/// Marking notifications read.
class NotificationActions {
  NotificationActions(this._ref);

  final Ref _ref;

  /// PATCH /notifications/{id} {is_read}.
  Future<void> markRead(String id, {bool isRead = true}) async {
    await _ref
        .read(apiProvider)
        .patch('/notifications/$id', body: {'is_read': isRead});
    _ref.invalidate(notificationsProvider);
    _ref.invalidate(meProvider);
  }

  /// POST /notifications/read {tab}: marks every unread notification in
  /// [tab] read (when a tab is opened).
  Future<void> markTabRead(String tab) async {
    await _ref
        .read(apiProvider)
        .post('/notifications/read', body: {'tab': tab});
    _ref.invalidate(notificationsProvider);
    _ref.invalidate(meProvider);
  }
}

final notificationActionsProvider = Provider<NotificationActions>(
  (ref) => NotificationActions(ref),
);

// ---------------------------------------------------------------- people

/// GET /users/{id}: profile, stats, interests, hosting soon and our
/// friendship (also works for my own id). Kept on the device.
final userProfileProvider =
    AsyncNotifierProvider.family<Kept<UserProfile>, UserProfile, String>(
      (id) => Kept(
        'user/$id',
        (ref) => ref.watch(apiProvider).get('/users/$id'),
        (json, _) => UserProfile.fromJson(asJson(json)),
      ),
    );

/// Every page of the cursor-paginated GET [path] (conventions.md §
/// Collections and pagination): [query] plus `cursor` from `next_cursor`.
Future<List<Json>> _allPages(
  TikumApi api,
  String path, [
  Map<String, String> query = const {},
]) async {
  final items = <Json>[];
  String? cursor;
  do {
    final json = await api.get(path, query: {...query, 'cursor': ?cursor});
    items.addAll(asItems(json));
    cursor = nextCursorOf(json);
  } while (cursor != null);
  return items;
}

List<Friendship> _friendships(Object? json, String? _) =>
    asJsonList(json).map(Friendship.fromJson).toList();

/// GET /friends (`status=accepted`, every page): my friends by name, each
/// with `next_session`. Kept on the device.
final friendsListProvider = _kept<List<Friendship>>(
  'friends',
  (ref) => _allPages(ref.watch(apiProvider), '/friends'),
  _friendships,
);

/// GET /friends?status=incoming (every page): friend requests to me,
/// newest first. Kept on the device.
final friendRequestsProvider = _kept<List<Friendship>>(
  'friend_requests',
  (ref) => _allPages(ref.watch(apiProvider), '/friends', const {
    'status': 'incoming',
  }),
  _friendships,
);

/// GET /friends?status=outgoing (every page): requests I sent, newest
/// first. Kept on the device.
final outgoingFriendRequestsProvider = _kept<List<Friendship>>(
  'outgoing_friend_requests',
  (ref) => _allPages(ref.watch(apiProvider), '/friends', const {
    'status': 'outgoing',
  }),
  _friendships,
);

/// What has a friend button: friends, requests to me and requests I sent,
/// the people a search finds, Add friends' suggestions and profiles. They
/// load again together on pull-to-refresh, back in the foreground and on a
/// friend push (architecture.md § Data freshness), since the other person
/// answers from their own phone.
final friendListProviders = [
  friendsListProvider,
  friendRequestsProvider,
  outgoingFriendRequestsProvider,
  userSearchProvider,
  friendSuggestionsProvider,
  userProfileProvider,
];

/// The GET /users query for the search text [text]: `{q}`, or null when
/// it is shorter than 2 characters once trimmed and without one leading
/// `@` (the API answers `400 VALIDATION_FAILED` then; social.md §
/// GET /users).
Map<String, String>? userSearchQuery(String text) {
  final q = text.trim();
  final bare = q.startsWith('@') ? q.substring(1) : q;
  if (bare.length < 2) return null;
  return {'q': q};
}

/// GET /users?q= (every page): people by username prefix or name. Every
/// page, since Friends leaves out the people already listed above it and
/// says "No one else matches" otherwise (app-structure.md). Empty for a
/// query shorter than 2 characters ([userSearchQuery]).
final userSearchProvider = FutureProvider.family<List<UserListEntry>, String>((
  ref,
  text,
) async {
  final query = userSearchQuery(text);
  if (query == null) return const <UserListEntry>[];
  final items = await _allPages(ref.watch(apiProvider), '/users', query);
  return items.map(UserListEntry.fromJson).toList();
});

/// GET /users/{id}/friends (every page): their friends, me first, then my
/// friends, then the others, each by name. `403 FRIENDS_HIDDEN` when their
/// `friends_visibility` shuts me out.
final userFriendsProvider = FutureProvider.autoDispose
    .family<List<UserListEntry>, String>((ref, id) async {
      final items = await _allPages(
        ref.watch(apiProvider),
        '/users/$id/friends',
      );
      return items.map(UserListEntry.fromJson).toList();
    });

/// GET /users/{id}/sessions?role= (every page): the sessions behind their
/// `attended` or `hosted` count, newest first.
final userSessionsProvider = FutureProvider.autoDispose
    .family<List<Session>, ({String userId, String role})>((ref, key) async {
      final items = await _allPages(
        ref.watch(apiProvider),
        '/users/${key.userId}/sessions',
        {'role': key.role},
      );
      return items.map(Session.fromJson).toList();
    });

/// GET /users/suggestions: "People from your sessions".
final friendSuggestionsProvider = FutureProvider<List<UserListEntry>>((
  ref,
) async {
  final json = await ref.watch(apiProvider).get('/users/suggestions');
  return asItems(json).map(UserListEntry.fromSuggestionJson).toList();
});

/// GET /blocks (every page): people I blocked, last blocked first. Kept on
/// the device.
final blockedUsersProvider = _kept<List<BlockedUser>>(
  'blocks',
  (ref) => _allPages(ref.watch(apiProvider), '/blocks'),
  (json, _) => asJsonList(json).map(BlockedUser.fromJson).toList(),
);

/// The POST /reports body (social.md § POST /reports): one target,
/// `hide_session` and `block_user` only when set.
Map<String, Object?> reportBody({
  required String reason,
  String? details,
  String? messageId,
  String? sessionId,
  String? userId,
  bool blockUser = false,
  bool hideSession = false,
}) => {
  'reason': reason,
  'details': ?details,
  'message_id': ?messageId,
  'session_id': ?sessionId,
  'user_id': ?userId,
  if (hideSession) 'hide_session': true,
  if (blockUser) 'block_user': true,
};

/// A message report was sent, but the block after it failed.
const String blockAfterReportFailedMessage =
    "Report sent, but we couldn't block them. Try again.";

/// Friend requests, blocks and reports (social.md). Each call goes through
/// [TikumApi] and then refreshes the providers that show people. Errors are
/// thrown as [TikumApiException] (`409 ALREADY_FRIENDS`,
/// `409 REQUEST_NOT_PENDING`, `404 NOT_FOUND`, `400 VALIDATION_FAILED`).
class SocialActions {
  SocialActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  /// POST /friends {user_id}. When they already asked me, this accepts.
  Future<Friendship> sendFriendRequest(String userId) async {
    final json = await _api.post('/friends', body: {'user_id': userId});
    _refreshPeople();
    return Friendship.fromJson(asJson(json));
  }

  /// PATCH /friends/{id} {status: accepted}: accepts the request
  /// [friendshipId] sent to me.
  Future<Friendship> acceptFriend(String friendshipId) async {
    final json = await _answerRequest(
      () => _api.patch(
        '/friends/$friendshipId',
        body: const {'status': 'accepted'},
      ),
    );
    return Friendship.fromJson(asJson(json));
  }

  /// DELETE /friends/{id}?status=pending: declines a request to me or
  /// cancels mine. Nobody is notified and it can't be undone.
  Future<void> endFriendRequest(String friendshipId) => _answerRequest(
    () => _api.delete(
      '/friends/$friendshipId',
      query: const {'status': 'pending'},
    ),
  );

  /// Reloads people after [send], also when the other person was first:
  /// they accepted the request (`409 REQUEST_NOT_PENDING`: we stay friends)
  /// or ended it (`404`), and nothing told this phone.
  Future<Object?> _answerRequest(Future<Object?> Function() send) async {
    try {
      final json = await send();
      _refreshPeople();
      return json;
    } on TikumApiException catch (e) {
      if (const ['REQUEST_NOT_PENDING', 'NOT_FOUND'].contains(e.code)) {
        _refreshPeople();
      }
      rethrow;
    }
  }

  /// DELETE /friends/{id}: unfriends. Nobody is notified and it can't be
  /// undone.
  Future<void> unfriend(String friendshipId) async {
    await _api.delete('/friends/$friendshipId');
    _refreshPeople();
  }

  /// POST /blocks {user_id}. Also removes our friendship or request.
  Future<BlockedUser> block(String userId) async {
    final json = await _api.post('/blocks', body: {'user_id': userId});
    _refreshPeople();
    return BlockedUser.fromJson(asJson(json));
  }

  /// DELETE /blocks/{user_id}. Nothing the block removed comes back.
  Future<void> unblock(String userId) async {
    await _api.delete('/blocks/$userId');
    _refreshPeople();
  }

  /// POST /reports with [reason] (a code of social.md § POST /reports for
  /// the target type). Pass exactly one of [messageId], [sessionId] and
  /// [userId]. [hideSession] (session reports) hides the session from Home
  /// and search. [alsoBlock] blocks the reported user (`block_user`, user
  /// reports), or for a message report the sender [blockUserId] with
  /// POST /blocks afterwards (the API blocks only on user reports). When
  /// only that block fails, the error says the report went through; sending
  /// it again changes nothing and blocks.
  Future<void> report({
    required String reason,
    String? details,
    String? messageId,
    String? sessionId,
    String? userId,
    bool alsoBlock = false,
    String? blockUserId,
    bool hideSession = false,
  }) async {
    await _api.post(
      '/reports',
      body: reportBody(
        reason: reason,
        details: details,
        messageId: messageId,
        sessionId: sessionId,
        userId: userId,
        blockUser: alsoBlock && userId != null,
        hideSession: hideSession && sessionId != null,
      ),
    );
    final blockId = blockUserId;
    if (alsoBlock && userId == null && blockId != null) {
      try {
        await block(blockId);
      } on TikumApiException catch (e) {
        throw TikumApiException(
          e.statusCode,
          blockAfterReportFailedMessage,
          code: e.code,
        );
      }
    } else if (alsoBlock) {
      _refreshPeople();
    }
    if (hideSession) {
      _ref.invalidate(homeFeedProvider);
      _ref.invalidate(sessionSearchProvider);
      _ref.invalidate(userProfileProvider);
    }
  }

  void _refreshPeople() {
    // A block hides the other's sessions from search both ways, and an
    // unblock brings them back (social.md § Blocks apply everywhere). It
    // also withdraws my pending requests to their sessions (Sessions tab,
    // Home's tickets).
    _ref.invalidate(sessionSearchProvider);
    _ref.invalidate(mySessionsProvider);
    _ref.invalidate(yourTicketsProvider);
    _ref.invalidate(meProvider);
    _ref.invalidate(userProfileProvider);
    _ref.invalidate(userFriendsProvider);
    _ref.invalidate(friendsListProvider);
    _ref.invalidate(friendRequestsProvider);
    _ref.invalidate(outgoingFriendRequestsProvider);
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

/// GET /me/notification-settings: `{items}`, one push toggle per type.
final notificationSettingsProvider = FutureProvider<List<NotificationSetting>>((
  ref,
) async {
  final json = await ref.watch(apiProvider).get('/me/notification-settings');
  return asItems(json).map(NotificationSetting.fromJson).toList();
});

/// The PUT /me/notification-settings body: `{items: [{type, is_enabled}]}`.
Map<String, Object?> notificationSettingsBody(
  List<NotificationSetting> settings,
) => {
  'items': [for (final s in settings) s.toJson()],
};

/// Set while a sign-up's password isn't saved yet (`AuthNotifier`).
const passwordPendingKey = 'password_pending';

/// The keys kept in [displayPrefsProvider] (its allowList; reading any
/// other key throws).
const displayPrefsKeys = {'theme', 'text_size', 'accent', passwordPendingKey};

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

/// The accent preset ([TikumAccent]), kept on the device in
/// [displayPrefsProvider] under `accent` as the preset's name. Violet when
/// nothing (or something invalid) is stored.
class AccentNotifier extends Notifier<TikumAccent> {
  @override
  TikumAccent build() {
    final stored = ref.watch(displayPrefsProvider)?.getString('accent');
    return TikumAccent.values.asNameMap()[stored] ?? TikumAccent.violet;
  }

  /// Applies [accent] at once, then saves it on the device.
  Future<void> set(TikumAccent accent) async {
    state = accent;
    try {
      await ref.read(displayPrefsProvider)?.setString('accent', accent.name);
    } on Object catch (_) {
      // The accent still applies for this session; it just isn't saved.
    }
  }
}

final accentProvider = NotifierProvider<AccentNotifier, TikumAccent>(
  AccentNotifier.new,
);

/// Profile, settings and account actions. Errors are thrown as
/// [TikumApiException] (`409 USERNAME_TAKEN` with [usernameTakenError]).
/// The password is changed in Supabase Auth (`AuthNotifier.changePassword`).
class SettingsActions {
  SettingsActions(this._ref);

  final Ref _ref;

  TikumApi get _api => _ref.read(apiProvider);

  /// PATCH /me with the given fields only (me.md § PATCH /me). [photoPath]:
  /// pass an asset path, or null to remove the photo; omit to keep it.
  Future<Me> updateProfile({
    String? name,
    String? username,
    Object? photoPath = _unset,
    List<int>? interestCategoryIds,
    String? homeDistrictCode,
    String? messagePermission,
    String? friendsVisibility,
    String? lastSeenVisibility,
  }) => _patchMe({
    'name': ?name,
    'username': ?username,
    if (!identical(photoPath, _unset)) 'photo_path': photoPath as String?,
    'interest_category_ids': ?interestCategoryIds,
    'home_district_code': ?homeDistrictCode,
    'message_permission': ?messagePermission,
    'friends_visibility': ?friendsVisibility,
    'last_seen_visibility': ?lastSeenVisibility,
  });

  /// PUT /me/notification-settings {items} with the changed rows; the
  /// answer is the full list.
  Future<List<NotificationSetting>> updateSettings(
    List<NotificationSetting> settings,
  ) async {
    try {
      final json = await _api.put(
        '/me/notification-settings',
        body: notificationSettingsBody(settings),
      );
      return asItems(json).map(NotificationSetting.fromJson).toList();
    } finally {
      // Also after a lost answer: the change may be stored.
      _ref.invalidate(notificationSettingsProvider);
    }
  }

  /// DELETE /me (me.md § DELETE /me): `204`; the caller signs out after.
  Future<void> deleteAccount() async {
    await _api.delete('/me');
  }

  Future<Me> _patchMe(Map<String, Object?> body) async {
    final me = await _ref.read(meProvider.notifier).patch(body);
    _ref.invalidate(userProfileProvider);
    if (body.containsKey('last_seen_visibility')) {
      // Hiding mine hides everyone else's from me (me.md § Last seen).
      _ref.invalidate(chatProvider);
    }
    if (body.containsKey('interest_category_ids') ||
        body.containsKey('home_district_code')) {
      _ref.invalidate(homeFeedProvider);
      _ref.invalidate(sessionSearchProvider);
    }
    return me;
  }
}

final settingsActionsProvider = Provider<SettingsActions>(
  (ref) => SettingsActions(ref),
);
