import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api/tikum_api.dart';
import 'format.dart' show dateParam;
import 'models/models.dart';

export 'api/tikum_api.dart' show TikumApi, TikumApiException, apiProvider;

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
  }
}

final sessionActionsProvider = Provider<SessionActions>(
  (ref) => SessionActions(ref),
);
