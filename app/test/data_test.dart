import 'dart:async' show Completer, unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/format.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/pending.dart';
import 'package:tikum/core/providers.dart';
import 'package:tikum/features/sessions/my_sessions_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TikumApi api;

  setUp(() => api = TikumApi());

  Future<Session> getSession(String id) async =>
      Session.fromJson(asJson(await api.get('/sessions/$id')));

  group('format', () {
    test('feeLine for the three fee types', () async {
      expect(feeLine(await getSession('s1')), 'Free');
      expect(feeLine(await getSession('s13')), 'Rp40k / person');
      expect(feeLine(await getSession('s11')), 'Rp50k–100k / person');
    });

    test('sentAgoLabel', () {
      final now = DateTime.utc(2025, 11, 14, 12);
      expect(sentAgoLabel(now, now: now), 'Sent just now');
      expect(
        sentAgoLabel(now.subtract(const Duration(minutes: 12)), now: now),
        'Sent 12m ago',
      );
      expect(
        sentAgoLabel(now.subtract(const Duration(days: 2)), now: now),
        'Sent 2d ago',
      );
      expect(
        sentAgoLabel(now.subtract(const Duration(days: 15)), now: now),
        'Sent 2w ago',
      );
    });

    test('formatRupiahShort', () {
      expect(formatRupiahShort(50000), 'Rp50k');
      expect(formatRupiahShort(62500), 'Rp62.5k');
      expect(formatRupiahShort(1500000), 'Rp1.5jt');
      expect(formatRupiahShort(0), 'Rp0');
      expect(formatRupiahShort(500), 'Rp500');
      // Rounded up as the API writes notifications, so a share never shows
      // less than it is.
      expect(formatRupiahShort(33334), 'Rp33.4k');
      expect(formatRupiahShort(999900), 'Rp999.9k');
      expect(formatRupiahShort(999901), 'Rp1jt');
      expect(formatRupiahShort(1250000), 'Rp1.3jt');
    });

    test('currentSplitShare', () async {
      final s = await getSession('s11');
      expect(s.feeAmount, 500000);
      expect(s.joinedCount, 8);
      expect(currentSplitShare(s), 62500);
      expect(currentSplitShare(s, joinedCount: 7), closeTo(71428, 1));
      expect(
        formatRupiahShort(currentSplitShare(s, joinedCount: 7)),
        'Rp71.5k',
      );
    });

    test('a session ending on another day shows both days', () {
      // 23:00–01:00 in Jakarta (UTC+7).
      final start = DateTime.utc(2025, 11, 15, 16);
      final end = start.add(const Duration(hours: 2));
      expect(
        dateRangeLabel(start, end),
        'Sat 15 Nov, 23:00 – Sun 16 Nov, 01:00',
      );
    });

    test('date labels and greeting use the sample clock', () async {
      final s = await getSession('s11');
      expect(dayLabel(s.startTime), 'Sat 15 Nov');
      expect(ticketWhenLabel(s.startTime), 'Sat 15 Nov · 19:00');
      expect(cardWhenLabel(s.startTime), '15 Nov, 19:00');
      expect(sessionRangeLabel(s), 'Sat 15 Nov, 19:00–21:00');
      expect(timeLabel(s.confirmationDeadline), '18:00');
      expect(relativeDayTitle(s.startTime), 'Tomorrow');
      expect(relativeDayTitle((await getSession('s1')).startTime), 'Today');
      expect(
        relativeDayTitle((await getSession('s21')).startTime),
        'Yesterday',
      );
      expect(
        relativeDayTitle((await getSession('s13')).startTime),
        'Sun 16 Nov',
      );
      expect(greeting('Alvin'), 'Good evening, Alvin');
      // Jakarta is UTC+7; afternoon starts at 11:00, as "siang" does.
      for (final (hour, minute, part) in [
        (4, 59, 'evening'),
        (5, 0, 'morning'),
        (10, 59, 'morning'),
        (11, 0, 'afternoon'),
        (11, 54, 'afternoon'),
        (17, 59, 'afternoon'),
        (18, 0, 'evening'),
      ]) {
        final now = DateTime.utc(2026, 12, 15, hour - 7, minute);
        expect(greeting('Alvin', now: now), 'Good $part, Alvin');
      }
      expect(hostedByLabel(s), 'Hosted by Raka');
      expect(hostStatsLabel(s), 'Attended 18 of 18, hosted 6');
    });

    test('host record parses the API shapes (objects.md)', () {
      // Session.host and Participant nest the record; Profile sends it flat.
      final host = SessionHost.fromJson({
        'id': 'u-raka',
        'name': 'Raka Pratama',
        'username': 'raka',
        'photo_path': null,
        'relationship': 'friends',
        'attendance': {'attended_count': 18, 'recorded_count': 18},
        'hosted_count': 6,
      });
      expect([host.attendance.label, host.hostedCount], ['18 of 18', 6]);
      final profile = UserProfile.fromJson({
        'id': 'u-lina',
        'name': 'Lina',
        'username': 'lina',
        'attended_count': 12,
        'attendance_recorded_count': 13,
        'hosted_count': 4,
      });
      expect([profile.attendance.label, profile.hostedCount], ['12 of 13', 4]);
      expect(SessionHost.fromJson(host.toJson()).attendance.recorded, 18);
    });

    test('cancel reason maps the reserved values', () async {
      final json = asJson(await api.get('/sessions/s20'));
      Session withReason(String? reason) =>
          Session.fromJson({...json, 'cancel_reason': reason});
      expect(
        cancelReasonLabel(withReason('under_minimum')),
        'Too few people joined',
      );
      expect(
        listNoteOf(withReason('under_minimum')),
        'Cancelled, too few people joined',
      );
      expect(
        cancelReasonLabel(withReason('account_deleted')),
        'The host deleted their account',
      );
      expect(cancelReasonLabel(withReason('removed')), 'Removed by Tikum');
      // Tikum keeps its capital in the list line.
      expect(listNoteOf(withReason('removed')), 'Cancelled, removed by Tikum');
      expect(cancelReasonLabel(withReason('Court flooded.')), 'Court flooded.');
      expect(listNoteOf(withReason(null)), 'Cancelled');
      // BB-02-08: the host's own text stays as written.
      expect(
        listNoteOf(withReason('Lapangan tutup')),
        'Cancelled, Lapangan tutup',
      );
    });
  });

  group('API contract shapes', () {
    // The Session example of docs/backend/api/objects.md § Session, with a
    // cover.
    final sessionJson = <String, Object?>{
      'id': '5d0b7a6e-62a9-4b0e-9a0f-0c2b8f1e9d11',
      'status': 'open',
      'name': 'Badminton Doubles',
      'description': 'Friendly doubles, all levels welcome.',
      'category': {'id': 1, 'name': 'Sports', 'slug': 'sports'},
      'custom_category': null,
      'cover_photo_path': '5d0b7a6e/cover.jpg',
      'cover_photo_url': 'https://example.supabase.co/storage/v1/object/public/session-covers/5d0b7a6e/cover.jpg',
      'start_time': '2026-11-15T12:00:00.000Z',
      'end_time': '2026-11-15T14:00:00.000Z',
      'confirmation_deadline': '2026-11-15T11:00:00.000Z',
      'place_id': 'ChIJ123',
      'place_name': 'GOR Bintaro',
      'address':
          'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan',
      'location': {'lat': -6.2722, 'lng': 106.7183},
      'location_note': 'Court 3',
      'area': {
        'id': 1520,
        'name': 'Pondok Karya',
        'district': 'Pondok Aren',
        'district_code': '36.74.03',
        'city_label': 'South Tangerang',
      },
      'fee_type': 'split_total',
      'fee_amount': 500000,
      'min_participants': 5,
      'max_participants': 10,
      'reserved_slots': 0,
      'privacy': 'request',
      'auto_cancel': false,
      'cancel_reason': null,
      'rescheduled_from_id': null,
      'created_at': '2026-11-10T08:00:00.000Z',
      'updated_at': '2026-11-12T09:30:00.000Z',
      'host': {
        'id': 'u-raka',
        'username': 'raka',
        'name': 'Raka Pratama',
        'photo_path': null,
        'photo_url': null,
        'relationship': 'friends',
        'attendance': {'attended_count': 18, 'recorded_count': 18},
        'hosted_count': 6,
      },
      'joined_count': 8,
      'available_slots': 2,
      'fee_per_person': {'min': 50000, 'max': 100000, 'current': 62500},
      'distance_km': 3.2,
      'is_host': false,
      'my_participation_status': 'joined',
      'my_invitation': null,
      'friends_going': [
        {
          'id': 'u-dimas',
          'username': 'dimas',
          'name': 'Dimas',
          'photo_path': null,
          'photo_url': null,
          'relationship': 'friends',
        },
      ],
      'friends_going_count': 1,
      'participants_preview': <Object?>[],
      'chat_room_id': 'e4a2',
      'rescheduled_to': null,
      'rescheduled_from': null,
      'replacement_changes': null,
    };

    test('Session.fromJson reads the objects.md example', () {
      final s = Session.fromJson(sessionJson);
      expect(s.friendsGoing.single.firstName, 'Dimas');
      expect(s.coverPhotoUrl, sessionJson['cover_photo_url']);
      expect(s.coverImage, sessionJson['cover_photo_url']);
      expect(s.feePerPerson?.current, 62500);
      expect(s.availableSlots, 2);
      expect(feeLine(s), 'Rp50k–100k / person');
      expect(feeSummaryAmount(s), 'Rp62.5k / person');
      expect(s.area.city, 'South Tangerang');
      expect(s.area.districtCode, '36.74.03');
      expect(s.updatedAt, DateTime.utc(2026, 11, 12, 9, 30));
      expect(s.hasTime, isTrue);
      expect(hostStatsLabel(s), 'Attended 18 of 18, hosted 6');
      expect(
        Session.fromJson({...sessionJson, 'cover_photo_url': null}).coverImage,
        'assets/images/categories/sports.jpg',
      );
    });

    test('a draft with null times reads with hasTime false', () {
      final draft = Session.fromJson({
        ...sessionJson,
        'status': 'draft',
        'name': null,
        'category': null,
        'area': null,
        'start_time': null,
        'end_time': null,
        'confirmation_deadline': null,
        'max_participants': null,
        'available_slots': null,
        'fee_per_person': null,
        'updated_at': '2025-11-13T14:00:00.000Z',
      });
      expect(draft.hasTime, isFalse);
      expect(draft.displayName, 'Untitled session');
      expect(draftMetaFacts(draft).join(' · '), 'Edited Thu 13 Nov');
      final body = draft.toBody();
      expect(body['start_time'], isNull);
      expect(body['end_time'], isNull);
      expect(body['confirmation_deadline'], isNull);
    });

    test('SessionQuery.toQueryParameters uses the API names', () async {
      final params = SessionQuery(
        q: ' padel ',
        categoryId: 1,
        date: DateTime.utc(2025, 11, 15, 5),
        timeFrom: '18:00',
        timeTo: '22:00',
        maxDistanceKm: 8,
        districtCode: '36.74.03',
        feeMin: 0,
        feeMax: 100000,
        hasSlots: true,
      ).toQueryParameters();
      expect(params, {
        'q': 'padel',
        'category_id': '1',
        'date': '2025-11-15',
        'time_from': '18:00',
        'time_to': '22:00',
        'max_distance_km': '8',
        'district_code': '36.74.03',
        'fee_min': '0',
        'fee_max': '100000',
        'has_slots': 'true',
      });
      // The sample route takes exactly these and rejects the old names.
      await api.get('/sessions', query: params);
      await expectLater(
        api.get('/sessions', query: const {'category': 'sports'}),
        throwsA(
          isA<TikumApiException>().having(
            (e) => e.code,
            'code',
            'VALIDATION_FAILED',
          ),
        ),
      );
    });

    test('HomeFeed.fromJson reads {happening_now, sections}', () async {
      final feed = HomeFeed.fromJson({
        'happening_now': null,
        'sections': [
          {
            'key': 'recommended',
            'items': [sessionJson],
          },
          {'key': 'friends', 'items': <Object?>[]},
          {'key': 'hosts_joined', 'items': <Object?>[]},
        ],
      });
      expect(feed.happeningNow, isNull);
      expect(feed.sections.map((s) => s.title).toList(), [
        'Recommended for you',
        "Friends' sessions",
        "From hosts of sessions you've joined",
      ]);
      expect(
        feed.section('recommended')?.sessions.single.name,
        'Badminton Doubles',
      );
      final sample = asJson(await api.get('/home'));
      for (final section in asJsonList(sample['sections'])) {
        expect(section.keys.toSet(), {'key', 'items'});
      }
    });

    test('participants parse without session_id', () async {
      final p = SessionParticipants.fromJson({
        'joined': [
          {
            'user': {
              'id': 'u-raka',
              'username': 'raka',
              'name': 'Raka Pratama',
              'photo_path': null,
              'photo_url': null,
              'relationship': 'friends',
            },
            'status': 'joined',
            'joined_at': '2026-11-10T08:00:00.000Z',
            'attended': null,
            'is_host': true,
            'attendance': {'attended_count': 18, 'recorded_count': 18},
            'mutual_friends_count': 0,
          },
        ],
        'requests': [
          {
            'user': {
              'id': 'u-dita',
              'username': 'dita.w',
              'name': 'Dita',
              'photo_path': null,
              'photo_url': null,
              'relationship': 'none',
            },
            'status': 'pending',
            'joined_at': null,
            'attended': null,
            'is_host': false,
            'attendance': {'attended_count': 9, 'recorded_count': 9},
            'mutual_friends_count': 2,
          },
        ],
        'invited': [
          {
            'invitation': {
              'id': 'inv-1',
              'session_id': 's-api',
              'source': 'friend',
              'status': 'pending',
              'sent_at': '2026-11-13T09:00:00.000Z',
              'valid_until': '2026-11-15T11:00:00.000Z',
              'invited_by': null,
            },
            'user': {
              'id': 'u-tika',
              'username': 'tika',
              'name': 'Tika',
              'photo_path': null,
              'photo_url': null,
              'relationship': 'friends',
            },
          },
        ],
        'reserved_slots': 1,
        'max_participants': 6,
        'joined_count': 1,
      }, sessionId: 's-api');
      expect(p.sessionId, 's-api');
      expect(p.joined.single.isHost, isTrue);
      expect(p.joined.single.subtitle, 'Attended 18 of 18');
      expect(p.requests.single.subtitle, 'Attended 9 of 9 · 2 mutual friends');
      expect(p.invited.single.user.id, 'u-tika');
      expect(p.invited.single.invitation.isFromFriend, isTrue);
      expect(p.invited.single.invitation.isPending, isTrue);
      expect(p.takenCount, 2);

      final sample = asJson(await api.get('/sessions/s19/participants'));
      expect(sample.containsKey('session_id'), isFalse);
      expect(sample['joined_count'], 3);
    });

    test('onboarding creates the profile with POST /me', () async {
      expect(
        createProfileBody(
          username: 'dita.w',
          name: 'Dita',
          interestCategoryIds: const [1, 2],
        ),
        {
          'username': 'dita.w',
          'name': 'Dita',
          'interest_category_ids': [1, 2],
        },
      );
      expect(createProfileBody(username: 'dita.w', name: 'Dita'), {
        'username': 'dita.w',
        'name': 'Dita',
        'interest_category_ids': <int>[],
      });

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(meProvider.notifier);
      await expectLater(
        notifier.create(username: 'raka', name: 'Alvin Wijaya'),
        throwsA(
          isA<TikumApiException>()
              .having((e) => e.statusCode, 'statusCode', 409)
              .having((e) => e.code, 'code', 'USERNAME_TAKEN'),
        ),
      );
      final me = await notifier.create(
        username: 'alvin',
        name: 'Alvin Wijaya',
        interestCategoryIds: const [3],
      );
      expect(me.interests.map((c) => c.slug).toList(), ['automotive']);
      expect((await container.read(meProvider.future)).username, 'alvin');
    });
  });

  group('sample backend', () {
    // As the API, which sends no distance for a session nobody can go to.
    for (final id in const ['s20', 's5', 's21']) {
      test('$id is over, so it has no distance', () async {
        expect((await getSession(id)).distanceKm, isNull);
      });
    }

    test('full and deadline rules', () async {
      await expectLater(
        api.post('/sessions/s4-full/join'),
        throwsA(
          isA<TikumApiException>().having(
            (e) => e.statusCode,
            'statusCode',
            409,
          ),
        ),
      );
      final afterDeadline = await getSession('s13-after-deadline');
      expect(afterDeadline.isPastDeadline, isTrue);
      expect(afterDeadline.rescheduledFrom?.id, 's12');
      expect((await getSession('s12')).rescheduledTo?.id, 's13');
      // Leaving stays open after the deadline, until the start, and needs
      // a reason.
      expect(afterDeadline.canLeave, isTrue);
      await expectLater(
        api.post('/sessions/s13-after-deadline/leave', body: {'reason': ' '}),
        throwsA(
          isA<TikumApiException>().having(
            (e) => e.code,
            'code',
            'VALIDATION_FAILED',
          ),
        ),
      );
      final left = Session.fromJson(
        asJson(
          await api.post(
            '/sessions/s13-after-deadline/leave',
            body: {'reason': 'Got sick'},
          ),
        ),
      );
      expect(left.myParticipationStatus, 'left');
    });
  });

  group('providers', () {
    test('SessionActions.join refreshes sessionProvider', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(sessionProvider('s2'), (_, _) {});
      addTearDown(sub.close);
      final before = await container.read(sessionProvider('s2').future);
      expect(before.isJoined, isFalse);
      await container.read(sessionActionsProvider).join('s2');
      final after = await container.read(sessionProvider('s2').future);
      expect(after.isJoined, isTrue);
    });

    test('meProvider.setInterests switches Home to popular near you', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final me = await container.read(meProvider.future);
      expect(me.interests.map((c) => c.slug).toList(), ['sports', 'games']);
      await container.read(meProvider.notifier).setInterests(const []);
      final feed = await container.read(homeFeedProvider.future);
      expect(feed.sections.first.key, 'popular_nearby');
      expect(feed.sections.first.title, 'Popular near you');
      expect(
        feed.sections.first.subtitle(feed.nearDistrict),
        'Sessions near Pondok Aren',
      );
    });

    test('HostActions.deleteDraft refreshes drafts', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(draftsProvider, (_, _) {});
      addTearDown(sub.close);
      final before = await container.read(draftsProvider.future);
      expect(before.map((d) => d.displayName).toList(), [
        'Untitled session',
        'Futsal Night',
      ]);
      final actions = container.read(hostActionsProvider);
      final futsal = before.firstWhere((d) => d.id == 'd-futsal-night');
      // DELETE answers 204 (Undo only delays it, drafts_sheet.dart).
      await actions.deleteDraft(futsal.id);
      final afterDelete = await container.read(draftsProvider.future);
      expect(afterDelete.map((d) => d.displayName).toList(), [
        'Untitled session',
      ]);
    });

    test('HostActions.reschedule sends Jakarta times', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final actions = container.read(hostActionsProvider);
      final created = await actions.reschedule(
        's17',
        start: DateTime.utc(2025, 11, 22, 7),
        end: DateTime.utc(2025, 11, 22, 9),
      );
      expect(sessionRangeLabel(created), 'Sat 22 Nov, 14:00–16:00');
      expect(dayTimeLabel(created.confirmationDeadline), 'Sat 22 Nov, 13:00');
      final old = await container.read(sessionProvider('s17').future);
      expect(old.isRescheduled, isTrue);
    });
  });

  // architecture.md § Changes before the API answers.
  group('changes before the API answers', () {
    late ProviderContainer container;

    /// The loads of [answer], an API answer no page listens to.
    late List<Completer<bool>> loads;
    late FutureProvider<bool> answer;

    setUp(() {
      loads = [];
      answer = FutureProvider((ref) {
        final load = Completer<bool>();
        loads.add(load);
        return load.future;
      });
      container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [apiProvider.overrideWith((ref) => TikumApi())],
      );
      addTearDown(container.dispose);
    });

    Map<String, bool> shown() => container.read(pendingPushSettingsProvider);

    /// Changes 'x' to [value]; [sent] is when the API stores it.
    Future<void> change(bool value, {Future<void>? sent}) => container
        .read(pendingPushSettingsProvider.notifier)
        .hold('x', value, () async {
          await sent;
          container.invalidate(answer);
        }, shownBy: [answer]);

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('a value stays until its answer has loaded again, also when a load '
        'fails', () async {
      container.read(answer);
      loads.single.complete(false);
      await settle();

      await change(true);
      await settle();
      expect(shown(), {'x': true});
      loads.last.completeError(const TikumApiException(500, 'No'));
      await settle();
      expect(shown(), {'x': true});

      container.invalidate(answer);
      await settle();
      expect(loads, hasLength(3));
      loads.last.complete(true);
      await settle();
      expect(shown(), isEmpty);
    });

    test('an answer that never loaded has nothing to load again', () async {
      await change(true);
      await settle();
      expect(shown(), isEmpty);
      expect(loads, isEmpty);
    });

    test('an earlier change that ends leaves a later one alone', () async {
      container.read(answer);
      loads.single.complete(false);
      await settle();

      final later = Completer<void>();
      await change(true);
      unawaited(change(false, sent: later.future));
      await settle();
      loads.last.complete(true);
      await settle();
      expect(shown(), {'x': false});

      later.complete();
      await settle();
      loads.last.complete(false);
      await settle();
      expect(shown(), isEmpty);
    });

    test('a removed item stays hidden, and another account starts without '
        'any', () async {
      final sent = Completer<void>();
      final removed = container.read(removedProvider.notifier);
      expect(await removed.remove('f1', () async => true), isTrue);
      unawaited(change(true, sent: sent.future));
      expect(container.read(removedProvider), {'f1'});
      expect(shown(), {'x': true});

      container.invalidate(apiProvider);
      expect(container.read(removedProvider), isEmpty);
      expect(shown(), isEmpty);
      sent.complete();
      await settle();
      expect(shown(), isEmpty);
    });
  });

  group('host routes', () {
    Matcher apiError(int code, [String? message]) => throwsA(
      isA<TikumApiException>()
          .having((e) => e.statusCode, 'statusCode', code)
          .having((e) => e.message, 'message', message ?? anything),
    );

    test('friends to invite to Board Game Night', () async {
      // GET /friends has no session filter: friendsProvider drops the
      // people already in the session (from its participants).
      Future<List<FriendEntry>> friends() async {
        final container = ProviderContainer(
          overrides: [apiProvider.overrideWithValue(api)],
        );
        addTearDown(container.dispose);
        return container.read(friendsProvider('s1').future);
      }

      final list = await friends();
      expect(list.map((f) => f.user.firstName).toList(), [
        'Dimas',
        'Kevin',
        'Sari',
        'Tika',
      ]);
      expect(list.any((f) => f.invited), isFalse);
      await api.post(
        '/sessions/s1/invitations',
        body: {
          'user_ids': ['u-tika'],
        },
      );
      final after = await friends();
      expect(after.firstWhere((f) => f.id == 'u-tika').invited, isTrue);
      await expectLater(
        api.post(
          '/sessions/s1/invitations',
          body: {
            'user_ids': ['u-yoga'],
          },
        ),
        apiError(403),
      );
    });

    test('a publish body carries the place and its pin', () async {
      final s1 = Session.fromJson(asJson(await api.get('/sessions/s1')));
      final s = Session.fromJson({
        ...s1.toJson(),
        'place_id': 'ChIJ-abc',
        'location': {'lat': -6.2722, 'lng': 106.7183},
      });
      final body = s.toBody();
      expect(body['place_id'], 'ChIJ-abc');
      expect(body['location'], {'lat': -6.2722, 'lng': 106.7183});
    });
  });

  test("a deleted account's first name is the whole Deleted user", () {
    const gone = ProfileSummary(
      id: 'u-gone',
      name: 'Deleted user',
      username: 'deleted-0123456789ab',
    );
    expect(gone.firstName, 'Deleted user');
  });

  group('chat', () {
    const me = 'u-alvin';

    // The API makes a deleted account's username from its id (me.md §
    // DELETE /me).
    test('a chat with a deleted account has no username under its name', () {
      String? subtitle(String username) => ChatRoom(
        id: 'c-test',
        type: 'direct',
        otherUser: ProfileSummary(
          id: 'u-test',
          name: 'Deleted user',
          username: username,
        ),
        createdAt: DateTime.utc(2025, 11, 14),
      ).subtitle;

      expect(subtitle('deleted-0a1b2c3d4e5f'), isNull);
      expect(subtitle('deleted.bima'), '@deleted.bima');
    });

    // My own system events say "You", others' name the sender's first name,
    // and the chat says the same as its row in Messages.
    test('a system event has one sentence, in Messages and in the chat', () {
      ProfileSummary person(String id, String? name) =>
          ProfileSummary(id: id, name: name ?? '', username: id);
      String preview(
        String senderId,
        String event, {
        String? sender,
        String? subject,
      }) {
        final at = DateTime.utc(2025, 11, 14);
        final line = ChatRoom(
          id: 'c-test',
          type: 'session',
          createdAt: at,
          meId: me,
          lastMessage: MessagePreview(
            id: 'm-test',
            senderId: senderId,
            senderName: sender,
            subjectName: subject,
            sentAt: at,
            event: event,
          ),
        ).preview;
        if (senderId == me || sender != null) {
          final message = ChatMessage(
            id: 'm-test',
            chatRoomId: 'c-test',
            sender: person(senderId, sender),
            subject: subject == null ? null : person('u-added', subject),
            sentAt: at,
            kind: 'system',
            event: event,
          );
          expect(message.systemLine(me), line);
        }
        return line;
      }

      expect(preview(me, 'joined_session'), 'You joined the session');
      expect(preview(me, 'left_session'), 'You left the session');
      expect(preview(me, 'group_created'), 'You created the group');
      expect(
        preview(me, 'member_added', subject: 'Sari Wulandari'),
        'You added Sari to the group',
      );
      expect(preview(me, 'rescheduled'), 'You moved this to a new session');
      expect(preview(me, 'cancelled'), 'You cancelled the session');
      const raka = 'Raka Pratama';
      expect(
        preview('u-raka', 'joined_session', sender: raka),
        'Raka joined the session',
      );
      expect(
        preview('u-raka', 'left_session', sender: raka),
        'Raka left the session',
      );
      expect(
        preview('u-raka', 'member_added', sender: raka, subject: 'Sari W'),
        'Raka added Sari to the group',
      );
      expect(
        preview('u-raka', 'left_group', sender: raka),
        'Raka left the group',
      );
      expect(
        preview('u-raka', 'cancelled', sender: raka),
        'Raka cancelled the session',
      );
      const deleted = 'Deleted user';
      expect(
        preview('u-gone', 'left_session', sender: deleted),
        'Deleted user left the session',
      );
      expect(
        preview('u-raka', 'member_added', sender: raka, subject: deleted),
        'Raka added Deleted user to the group',
      );
      // A deleted profile has no name.
      expect(preview('u-gone', 'joined_session'), 'Someone joined the session');
    });
  });

  group('chat providers', () {
    test('ChatActions refresh the chat providers', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final subs = [
        container.listen(chatsProvider, (_, _) {}),
        container.listen(chatMessagesProvider('c-dm-tika'), (_, _) {}),
        container.listen(meProvider, (_, _) {}),
      ];
      addTearDown(() {
        for (final s in subs) {
          s.close();
        }
      });
      final before = (await container.read(meProvider.future)).unreadChatCount;
      expect(before, greaterThan(0));
      final actions = container.read(chatActionsProvider);
      await actions.markRead('c-dm-tika', counted: true);
      final tika = (await container.read(chatsProvider.future))
          .firstWhere((c) => c.id == 'c-dm-tika');
      expect(tika.unreadCount, 0);
      // Reading reloads Me, whose count drives the Social tab dot.
      expect(
        (await container.read(meProvider.future)).unreadChatCount,
        before - 1,
      );
      // Me never counted a message that came while its chat was open.
      await actions.markRead('c-dm-tika', counted: false);
      expect(container.read(meProvider).isLoading, isFalse);

      // send doesn't refresh: the chat's outbox does (chat_attach_test.dart).
      final sent = await actions.send('c-dm-tika', 'Yes, see you there!');
      await actions.unsend('c-dm-tika', sent.id);
      // It stays in the chat as "Message unsent".
      expect(
        (await container.read(chatMessagesProvider('c-dm-tika').future))
            .firstWhere((m) => m.id == sent.id)
            .isUnsent,
        isTrue,
      );

      expect(await actions.openDirect('u-sari'), 'c-dm-sari');
      await actions.mute('c-dm-sari', true);
      final sari = (await container.read(chatsProvider.future))
          .firstWhere((c) => c.id == 'c-dm-sari');
      expect(sari.isMuted, isTrue);
    });
  });

  group('notifications, profiles, friends and settings', () {
    Matcher apiError(int code, [String? message]) => throwsA(
      isA<TikumApiException>()
          .having((e) => e.statusCode, 'statusCode', code)
          .having((e) => e.message, 'message', message ?? anything),
    );

    Future<UserProfile> profile(String id) async =>
        UserProfile.fromJson(asJson(await api.get('/users/$id')));

    Future<List<Friendship>> friendships([
      Map<String, String> query = const {},
    ]) async =>
        asItems(await api.get('/friends', query: query))
            .map(Friendship.fromJson)
            .toList();

    test('other profiles: stats, interests, hosting and friendship', () async {
      final raka = await profile('u-raka');
      expect(raka.name, 'Raka Pratama');
      // Mutual friends by name replace the count after the username.
      expect(raka.handleLine, '@raka');
      expect(raka.mutualFriendsCount, 2);
      expect(raka.mutualFriendsLine, 'Friends with Dimas and Tika');
      expect(raka.attendance.label, '18 of 18');
      expect(raka.hostedCount, 6);
      expect(raka.friendsCount, 21);
      expect(raka.user.relationship, Relationship.friends);
      expect(raka.interests.map((c) => c.name).toList(), ['Sports', 'Games']);
      expect(raka.hostingSoon.map((s) => s.name), contains('Futsal 5v5'));
      expect(raka.friendship?.id, 'f-1');

      final lina = await profile('u-lina');
      expect(lina.handleLine, '@lina');
      expect(lina.mutualFriendsLine, 'Friends with Raka');
      // Two names and the rest as a count once there are more than 3.
      final named = [...raka.mutualFriends, ...lina.mutualFriends];
      expect(
        UserProfile(
          user: lina.user,
          attendance: lina.attendance,
          hostedCount: lina.hostedCount,
          mutualFriendsCount: 3,
          mutualFriends: named,
        ).mutualFriendsLine,
        'Friends with Dimas, Tika and Raka',
      );
      expect(
        UserProfile(
          user: lina.user,
          attendance: lina.attendance,
          hostedCount: lina.hostedCount,
          mutualFriendsCount: 5,
          mutualFriends: named,
        ).mutualFriendsLine,
        'Friends with Dimas, Tika and 3 others',
      );
      expect(lina.attendance.label, '9 of 9');
      expect(lina.hostedCount, 4);
      expect(lina.friendsCount, 18);
      expect(lina.user.relationship, Relationship.requestSent);
      expect(lina.interests.map((c) => c.name).toList(), [
        'Sports',
        'Creative & Learning',
      ]);
      expect(lina.hostingSoon.map((s) => s.name).toList(), [
        'Padel for Beginners',
      ]);

      final dita = await profile('u-dita');
      expect(dita.handleLine, '@dita.w');
      expect(dita.friendship, isNull);
      expect(dita.user.relationship, Relationship.none);

      final me = await profile('u-alvin');
      expect(me.id, 'u-alvin');
      expect(me.friendsCount, 38);
      expect(me.attendance.label, '24 of 24');
      expect(me.hostingSoon.map((s) => s.name).toList(), [
        'Car Meetup',
        'Coffee Cupping',
      ]);
      expect(dayLabel(me.hostingSoon.first.startTime), 'Sat 15 Nov');
      expect(Me.fromJson(asJson(await api.get('/me'))).friendsCount, 38);

      await expectLater(api.get('/users/u-nobody'), apiError(404));
    });

    test('friends list, suggestions and search', () async {
      final friends = await friendships();
      expect(friends.map((f) => f.user.firstName).toList(), [
        'Bima',
        'Dimas',
        'Kevin',
        'Raka',
        'Sari',
        'Tika',
      ]);
      expect(friends.every((f) => f.isAccepted), isTrue);
      expect(friends.map((f) => f.nextSessionLabel).toList(), [
        'Car Meetup · Sat',
        'Morning Run 5K · Sun',
        'Karaoke Night · 21 Nov',
        'Badminton Doubles · Sat',
        'Ramen Hunting · 21 Nov',
        'Morning Run 5K · Sun',
      ]);
      expect(
        (await friendships(const {'status': 'outgoing'})).single.user.name,
        'Lina',
      );

      final suggestions = asItems(await api.get('/users/suggestions'))
          .map(UserListEntry.fromSuggestionJson)
          .toList();
      expect(suggestions.map((s) => s.user.username).toList(), [
        'andre.padel',
        'dita.w',
      ]);
      expect(suggestions.map((s) => s.subtitle).toList(), [
        'Met at Coffee Cupping · 2 sessions together',
        'Met at Coffee Cupping',
      ]);

      Future<List<UserListEntry>> search(String q) async =>
          asItems(await api.get('/users', query: userSearchQuery(q)))
              .map(UserListEntry.fromJson)
              .toList();
      expect(
        (await search('raka')).single.subtitle,
        '@raka · 2 mutual friends',
      );
      expect((await search('@andre')).single.user.name, 'Andre Putra');
      expect(await search('rizky'), isEmpty);
      expect(userSearchQuery('  '), isNull);

      await api.post('/friends', body: {'user_id': 'u-andre'});
      final andre = await profile('u-andre');
      expect(andre.user.relationship, Relationship.requestSent);
      await api.delete('/friends/${andre.friendship!.id}');
      expect((await profile('u-andre')).friendship, isNull);
    });

    // Nadia cancelled it on her phone, which tells this one nothing.
    test('SocialActions: a request that is gone leaves the list', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(friendRequestsProvider, (_, _) {});
      addTearDown(sub.close);
      final request = (await container.read(friendRequestsProvider.future))
          .single;
      await container.read(apiProvider).delete('/friends/${request.id}');
      final actions = container.read(socialActionsProvider);
      for (final answer in [actions.acceptFriend, actions.endFriendRequest]) {
        await expectLater(
          answer(request.id),
          throwsA(
            isA<TikumApiException>().having((e) => e.code, 'code', 'NOT_FOUND'),
          ),
        );
        expect(await container.read(friendRequestsProvider.future), isEmpty);
      }
    });

    test('SocialActions: accept and decline refresh the lists', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final subs = [
        container.listen(friendRequestsProvider, (_, _) {}),
        container.listen(friendsListProvider, (_, _) {}),
        container.listen(unreadNotificationsCountProvider, (_, _) {}),
      ];
      addTearDown(() {
        for (final s in subs) {
          s.close();
        }
      });
      expect((await container.read(friendRequestsProvider.future)).length, 1);
      expect(await container.read(unreadNotificationsCountProvider.future), 3);
      final actions = container.read(socialActionsProvider);
      expect(
        (await container.read(friendRequestsProvider.future)).single.id,
        'f-5',
      );
      await actions.acceptFriend('f-5');
      expect(await container.read(friendRequestsProvider.future), isEmpty);
      expect(
        (await container.read(friendsListProvider.future))
            .map((f) => f.user.name),
        contains('Nadia'),
      );
      // A decline that comes after the request was accepted.
      await expectLater(
        actions.endFriendRequest('f-5'),
        throwsA(
          isA<TikumApiException>().having(
            (e) => e.code,
            'code',
            'REQUEST_NOT_PENDING',
          ),
        ),
      );
      expect(
        (await container.read(friendsListProvider.future))
            .map((f) => f.user.name),
        contains('Nadia'),
      );
      // DELETE /friends/{id} unfriends; there is no undo.
      await actions.unfriend('f-5');
      expect(
        (await container.read(friendsListProvider.future))
            .map((f) => f.user.name),
        isNot(contains('Nadia')),
      );
      await container
          .read(notificationActionsProvider)
          .markRead('n-report-reviewed');
      expect(await container.read(unreadNotificationsCountProvider.future), 2);
    });
  });
}
