import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/format.dart';
import 'package:tikum/core/models/models.dart';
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

    test('session places show the kecamatan, not the kelurahan', () async {
      final s = await getSession('s11');
      expect(s.area.nameWithCity, '${s.area.district}, ${s.area.city}');
      expect(sessionPlaceLabel(s), endsWith(s.area.district));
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
      final host = ProfileSummary.fromJson({
        'id': 'u-raka',
        'name': 'Raka Pratama',
        'username': 'raka',
        'photo_path': null,
        'is_friend': true,
        'attendance': {'attended_count': 18, 'recorded_count': 18},
        'hosted_count': 6,
      });
      expect(
        [host.attendedCount, host.recordedCount, host.hostedCount],
        [18, 18, 6],
      );
      final profile = ProfileSummary.fromJson({
        'id': 'u-lina',
        'name': 'Lina',
        'username': 'lina',
        'attended_count': 12,
        'attendance_recorded_count': 13,
        'hosted_count': 4,
      });
      expect([profile.attendedCount, profile.recordedCount], [12, 13]);
      expect(ProfileSummary.fromJson(host.toJson()).recordedCount, 18);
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

    test('a cancel reason keeps its original punctuation', () {
      expect(reasonLine('Lapangan tutup'), 'Reason: Lapangan tutup');
      expect(reasonLine('Hujan deras!'), 'Reason: Hujan deras!');
      expect(reasonLine('Under minimum'), 'Reason: Under minimum');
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
        'city': 'Tangerang Selatan',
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
        'is_friend': true,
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
          'is_friend': true,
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
      expect(s.friendsGoingCount, 1);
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

    test('GET /sessions answers {items, total}', () async {
      final json = asJson(
        await api.get(
          '/sessions',
          query: const SessionQuery(
            categoryId: 1,
            districtCode: '36.74.03',
          ).toQueryParameters(),
        ),
      );
      expect(json.keys.toSet(), {'items', 'total'});
      final result = SessionSearchResult.fromJson(json);
      expect(result.total, result.sessions.length);
      expect(result.sessions.map((s) => s.category.slug).toSet(), {'sports'});
      expect(result.sessions.map((s) => s.area.districtCode).toSet(), {
        '36.74.03',
      });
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
              'is_friend': true,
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
              'is_friend': false,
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
              'is_friend': true,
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
      expect(p.invited.single.id, 'u-tika');
      expect(p.invited.single.source, 'friend');
      expect(p.invited.single.status, 'pending');
      expect(p.takenCount, 2);

      final sample = asJson(await api.get('/sessions/s19/participants'));
      expect(sample.containsKey('session_id'), isFalse);
      expect(sample['joined_count'], 3);
    });

    test('categories, districts and Me use the API shapes', () async {
      final categories = asJson(await api.get('/categories'));
      expect(asItems(categories).first.keys.toSet(), {'id', 'name', 'slug'});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sports = (await container.read(categoriesProvider.future)).first;
      expect(sports.slug, 'sports');
      expect(sports.activities, 'Badminton, futsal, running, hiking');

      final districts = asItems(await api.get('/areas/districts'))
          .map(District.fromJson)
          .toList();
      expect(districts.length, 10);
      expect(districts.first.name, 'Cilandak');
      expect(
        districts.firstWhere((d) => d.code == '36.03.23').nameWithCity,
        'Cisauk, Tangerang Regency',
      );

      final me = Me.fromJson(asJson(await api.get('/me')));
      expect(me.homeDistrict?.code, '36.74.03');
      expect(me.attendanceRecordedCount, 24);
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
    test('GET /sessions?q=padel returns the two padel sessions', () async {
      final result = SessionSearchResult.fromJson(
        asJson(await api.get('/sessions?q=padel')),
      );
      expect(result.total, 2);
      expect(result.sessions.map((s) => s.name).toSet(), {
        'Padel Fun Match',
        'Padel for Beginners',
      });
      expect(result.sessions.map((s) => s.id).toSet(), {'s14', 's10'});
    });

    test('search through the query map gives the same result', () async {
      final result = SessionSearchResult.fromJson(
        asJson(
          await api.get(
            '/sessions',
            query: const SessionQuery(q: 'PADEL').toQueryParameters(),
          ),
        ),
      );
      expect(result.total, 2);
    });

    test('join on an open session joins and adds one', () async {
      final before = await getSession('s2');
      expect(before.privacy, 'open');
      expect(before.myParticipationStatus, isNull);
      final after = Session.fromJson(
        asJson(await api.post('/sessions/s2/join')),
      );
      expect(after.myParticipationStatus, 'joined');
      expect(after.joinedCount, before.joinedCount + 1);
      expect(after.participantsPreview.first.id, 'u-alvin');
    });

    test('join on a request session makes it pending', () async {
      final before = await getSession('s15');
      expect(before.privacy, 'request');
      final after = Session.fromJson(
        asJson(await api.post('/sessions/s15/join')),
      );
      expect(after.myParticipationStatus, 'pending');
      expect(after.joinedCount, before.joinedCount);
    });

    test('leave after join gives left', () async {
      final before = await getSession('s2');
      await api.post('/sessions/s2/join');
      final after = Session.fromJson(
        asJson(
          await api.post('/sessions/s2/leave', body: {'reason': 'misclick'}),
        ),
      );
      expect(after.myParticipationStatus, 'left');
      expect(after.joinedCount, before.joinedCount);
    });

    test('accepting the Morning Run invitation joins', () async {
      final before = await getSession('s4');
      expect(before.myInvitation?.id, 'inv-s4');
      expect(before.myInvitation?.status, 'pending');
      expect(before.myInvitation?.invitedBy?.name, 'Tika');
      // friends_going: ProfileSummary objects, the host included.
      expect(before.friendsGoing.map((p) => p.firstName), contains('Dimas'));
      expect(before.friendsGoingCount, before.friendsGoing.length);
      final after = Session.fromJson(
        asJson(
          await api.patch('/invitations/inv-s4', body: {'status': 'accepted'}),
        ),
      );
      expect(after.myParticipationStatus, 'joined');
      expect(after.joinedCount, before.joinedCount + 1);
      expect(after.myInvitation?.status, 'accepted');
    });

    test('GET /home happening_now is Board Game Night', () async {
      final feed = HomeFeed.fromJson(asJson(await api.get('/home')));
      expect(feed.happeningNow?.name, 'Board Game Night');
      expect(feed.happeningNow?.isOngoing, isTrue);
      expect(feed.sections.map((s) => s.key).toList(), [
        'recommended',
        'popular_nearby',
        'friends',
        'hosts_joined',
      ]);
    });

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

    test('unknown route is 404', () async {
      await expectLater(
        api.get('/nope'),
        throwsA(
          isA<TikumApiException>().having(
            (e) => e.statusCode,
            'statusCode',
            404,
          ),
        ),
      );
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
        feed.sections.first.subtitle(homeDistrict: me.homeDistrict?.name),
        'Sessions near Pondok Aren',
      );
      expect(feed.sections.first.subtitle(), isNull);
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

  group('host routes', () {
    Matcher apiError(int code, [String? message]) => throwsA(
      isA<TikumApiException>()
          .having((e) => e.statusCode, 'statusCode', code)
          .having((e) => e.message, 'message', message ?? anything),
    );

    Future<List<Session>> mySessions() async =>
        asItems(await api.get('/me/sessions')).map(Session.fromJson).toList();

    Future<List<Session>> drafts() async =>
        asItems(await api.get('/me/sessions', query: const {'scope': 'drafts'}))
            .map(Session.fromJson)
            .toList();

    Future<SessionParticipants> participants(String id) async =>
        SessionParticipants.fromJson(
          asJson(await api.get('/sessions/$id/participants')),
          sessionId: id,
        );

    const newSession = <String, Object?>{
      'name': 'Sunday Futsal',
      'category_id': 1,
      'area_id': 13,
      'place_name': 'Leo Sport Hall Futsal & Badminton',
      'address': 'Jl. Raya Kby. Lama No.182, Cipulir',
      'start_time': '2025-11-23T19:00:00+07:00',
      'end_time': '2025-11-23T21:00:00+07:00',
      'fee_type': 'per_person',
      'fee_amount': 50000,
      'min_participants': 4,
      'max_participants': 8,
      'privacy': 'open',
    };

    test(
      'POST /sessions creates a session that appears in /me/sessions',
      () async {
        final created = Session.fromJson(
          asJson(await api.post('/sessions', body: newSession)),
        );
        expect(created.status, 'open');
        expect(created.isHost, isTrue);
        expect(created.joinedCount, 1);
        expect(created.area.name, 'Cipulir');
        expect(dayTimeLabel(created.confirmationDeadline), 'Sun 23 Nov, 18:00');
        expect((await mySessions()).map((s) => s.id), contains(created.id));
        expect((await getSession(created.id)).name, 'Sunday Futsal');
      },
    );

    test('POST /sessions checks the required fields', () async {
      await expectLater(
        api.post('/sessions', body: {...newSession, 'name': ''}),
        apiError(422, 'Give your session a name'),
      );
      await expectLater(
        api.post('/sessions', body: {...newSession, 'category_id': null}),
        apiError(422, 'Choose a category so people can find it'),
      );
      await expectLater(
        api.post('/sessions', body: {...newSession, 'place_name': null}),
        apiError(422, 'Add where the session happens'),
      );
      await expectLater(
        api.post(
          '/sessions',
          body: {...newSession, 'start_time': '2025-11-14T08:00:00+07:00'},
        ),
        apiError(422, startTooSoonMessage),
      );
      // Sample now is Fri 14 Nov 19:30: 20:00 is less than 1 hour away.
      await expectLater(
        api.post(
          '/sessions',
          body: {
            ...newSession,
            'start_time': '2025-11-14T20:00:00+07:00',
            'end_time': '2025-11-14T22:00:00+07:00',
          },
        ),
        apiError(422, startTooSoonMessage),
      );
      await expectLater(
        api.post('/sessions', body: {...newSession, 'min_participants': 1}),
        apiError(422, 'The minimum must be at least 2.'),
      );
      await expectLater(
        api.post('/sessions', body: {...newSession, 'fee_amount': 500}),
        apiError(422, 'Enter a price of at least Rp1.000.'),
      );
      await expectLater(
        api.post('/sessions', body: {...newSession, 'category_id': 7}),
        apiError(422, 'Name the activity in 1 to 30 characters.'),
      );
    });

    test('drafts: list, save, delete, restore, publish', () async {
      final initial = await drafts();
      expect(initial.map((d) => d.displayName).toList(), [
        'Untitled session',
        'Futsal Night',
      ]);
      expect(initial.first.isDraft, isTrue);
      expect(initial.first.hasCategory, isFalse);
      expect(initial.first.hasLocation, isFalse);
      expect(
        draftMetaFacts(initial.first).join(' · '),
        'Sat 15 Nov, 19:00 · Edited Fri 14 Nov',
      );
      expect(
        draftMetaFacts(initial.last).join(' · '),
        'Sports · Thu 20 Nov, 20:00 · Edited Thu 13 Nov',
      );
      final mine = (await mySessions()).map((s) => s.id);
      expect(mine, isNot(contains('d-untitled')));

      final saved = Session.fromJson(
        asJson(
          await api.post(
            '/sessions',
            body: {'name': 'Padel Night', 'status': 'draft'},
          ),
        ),
      );
      expect(saved.status, 'draft');
      expect((await drafts()).first.id, saved.id);

      final futsal = (await drafts()).firstWhere(
        (d) => d.id == 'd-futsal-night',
      );
      // 204: restoring posts the draft's own fields again (a new id).
      expect(await api.delete('/sessions/d-futsal-night'), isNull);
      expect(
        (await drafts()).map((d) => d.id),
        isNot(contains('d-futsal-night')),
      );
      final restored = Session.fromJson(
        asJson(
          await api.post(
            '/sessions',
            body: {...futsal.toBody(), 'status': 'draft'},
          ),
        ),
      );
      expect(restored.displayName, 'Futsal Night');
      expect(
        draftMetaFacts(restored).join(' · '),
        startsWith('Sports · Thu 20 Nov, 20:00'),
      );
      await expectLater(
        api.post(
          '/sessions',
          body: {'name': 'Cover', 'status': 'draft', 'cover_photo_path': 'x'},
        ),
        apiError(400),
      );

      await expectLater(api.delete('/sessions/s17'), apiError(409));

      final published = Session.fromJson(
        asJson(
          await api.patch(
            '/sessions/${restored.id}',
            body: {
              'status': 'open',
              'area_id': 13,
              'place_name': 'Leo Sport Hall Futsal & Badminton',
              'address': 'Jl. Raya Kby. Lama No.182, Cipulir',
            },
          ),
        ),
      );
      expect(published.status, 'open');
      expect(published.joinedCount, 1);
      expect((await mySessions()).map((s) => s.id), contains(restored.id));
      expect((await drafts()).map((d) => d.id), isNot(contains(restored.id)));
    });

    test('Car Meetup is under minimum after its deadline', () async {
      final s = await getSession('s17');
      expect(s.isPastDeadline, isTrue);
      expect(s.joinedCount, 2);
      expect(s.minParticipants, 4);
      expect(s.autoCancel, isFalse);
      expect(s.status, 'open');
      expect(dayTimeLabel(s.confirmationDeadline), 'Fri 14 Nov, 14:00');
    });

    test(
      'reschedule creates a new session and invites the old participants',
      () async {
        final created = Session.fromJson(
          asJson(
            await api.post(
              '/sessions/s17/reschedule',
              body: {
                'start_time': '2025-11-22T14:00:00+07:00',
                'end_time': '2025-11-22T16:00:00+07:00',
                'confirmation_deadline': '2025-11-22T13:00:00+07:00',
                'auto_cancel': true,
              },
            ),
          ),
        );
        expect(created.id, isNot('s17'));
        expect(created.name, 'Car Meetup');
        expect(created.status, 'open');
        expect(created.autoCancel, isTrue);
        expect(created.rescheduledFromId, 's17');
        expect(created.rescheduledFrom?.id, 's17');
        expect(created.joinedCount, 1);

        final old = await getSession('s17');
        expect(old.status, 'rescheduled');
        expect(old.rescheduledTo?.id, created.id);

        final p = await participants(created.id);
        expect(p.invited.map((e) => e.id).toList(), ['u-bima']);
        expect(p.invited.single.source, 'reschedule');
        expect(p.invited.single.status, 'pending');
      },
    );

    test('reschedule into the past fails with the exact message', () async {
      await expectLater(
        api.post(
          '/sessions/s17/reschedule',
          body: {
            'start_time': '2025-11-14T19:00:00+07:00',
            'end_time': '2025-11-14T21:00:00+07:00',
          },
        ),
        apiError(422, startTooSoonMessage),
      );
      expect((await getSession('s17')).status, 'open');
    });

    test('cancel needs a reason', () async {
      await expectLater(
        api.post('/sessions/s17/cancel', body: {'reason': '  '}),
        apiError(422),
      );
      await expectLater(api.post('/sessions/s17/cancel'), apiError(422));
      final cancelled = Session.fromJson(
        asJson(
          await api.post(
            '/sessions/s17/cancel',
            body: {'reason': 'Not enough people could join this week'},
          ),
        ),
      );
      expect(cancelled.status, 'cancelled');
      expect(cancelled.cancelReason, 'Not enough people could join this week');
    });

    test(
      'important edits answer 409 IMPORTANT_CHANGE, regular ones save',
      () async {
        Future<Object?> edit(Map<String, Object?> body) =>
            api.patch('/sessions/s19', body: body);
        for (final body in <Map<String, Object?>>[
          {'fee_amount': 70000},
          {'min_participants': 5},
          {'max_participants': 5},
          {'reserved_slots': 0},
          {'start_time': '2025-11-23T10:00:00+07:00'},
          {'fee_type': 'split_total', 'fee_amount': 240000},
          {'confirmation_deadline': '2025-11-21T10:00:00+07:00'},
        ]) {
          await expectLater(
            edit(body),
            throwsA(
              isA<TikumApiException>()
                  .having((e) => e.statusCode, 'statusCode', 409)
                  .having((e) => e.code, 'code', 'IMPORTANT_CHANGE'),
            ),
            reason: '$body',
          );
        }
        await expectLater(
          edit({'min_participants': 1}),
          apiError(422, 'The minimum must be at least 2.'),
        );
        await expectLater(
          edit({'max_participants': 101}),
          apiError(422, 'The maximum is 100.'),
        );
        await expectLater(
          edit({'fee_amount': 500}),
          apiError(422, 'Enter a price of at least Rp1.000.'),
        );
        await expectLater(
          edit({'fee_type': 'free'}),
          apiError(422, 'fee_amount must be 0 for a free session.'),
        );
        final updated = Session.fromJson(
          asJson(
            await edit({
              'name': 'Coffee Cupping',
              'fee_amount': 50000,
              'max_participants': 8,
              'reserved_slots': 2,
              'start_time': '2025-11-22T10:00:00+07:00',
            }),
          ),
        );
        expect(updated.feeAmount, 50000);
        expect(updated.maxParticipants, 8);
        expect(updated.reservedSlots, 2);
        final free = Session.fromJson(
          asJson(await edit({'fee_type': 'free', 'fee_amount': 0})),
        );
        expect(free.isFree, isTrue);
        expect(free.feeAmount, 0);
      },
    );

    test('Coffee Cupping participants, approve and reject', () async {
      final s = await getSession('s19');
      expect(
        slotFacts(s).join(' · '),
        '4/6 spots taken · incl. 1 reserved · min 4',
      );
      expect(s.description, startsWith('We taste four single-origin coffees'));

      final p = await participants('s19');
      expect(p.requests.map((e) => e.user.username).toList(), [
        'andre.padel',
        'dita.w',
      ]);
      expect(p.requests.map((e) => e.subtitle).toList(), [
        'Attended 12 of 13 · 2 mutual friends',
        'New to Tikum',
      ]);
      expect(p.joined.map((e) => e.id).toList(), [
        'u-alvin',
        'u-nadia',
        'u-sari',
      ]);
      expect(p.joined.first.isHost, isTrue);
      expect(p.joined.first.subtitle, 'Attended 24 of 24');
      expect(p.reservedSlots, 1);
      expect(p.takenCount, 4);
      expect(p.spotsLeft, 2);

      // The answer is the one Participant (participation.md).
      final approved = ParticipantEntry.fromJson(
        asJson(
          await api.patch(
            '/sessions/s19/participants/u-andre',
            body: {'status': 'joined'},
          ),
        ),
      );
      expect(approved.id, 'u-andre');
      expect(approved.status, 'joined');
      final afterApprove = await participants('s19');
      expect(afterApprove.joined.map((e) => e.id), contains('u-andre'));
      expect(afterApprove.takenCount, 5);

      final rejected = ParticipantEntry.fromJson(
        asJson(
          await api.patch(
            '/sessions/s19/participants/u-dita',
            body: {'status': 'rejected'},
          ),
        ),
      );
      expect(rejected.status, 'rejected');
      expect((await participants('s19')).requests, isEmpty);

      // The API has no undo for a rejection.
      await expectLater(
        api.patch(
          '/sessions/s19/participants/u-dita',
          body: {'status': 'pending'},
        ),
        apiError(400),
      );
    });

    test('approving a request on the full Board Game Night fails', () async {
      final p = await participants('s1-full');
      expect(p.isFull, isTrue);
      expect(p.joined.length, 8);
      expect(p.requests.map((e) => e.id).toList(), ['u-andre', 'u-dita']);
      await expectLater(
        api.patch(
          '/sessions/s1-full/participants/u-andre',
          body: {'status': 'joined'},
        ),
        apiError(409),
      );
    });

    test('Board Game Night today has five joined', () async {
      final p = await participants('s1');
      expect(p.joined.map((e) => e.user.firstName).toList(), [
        'Alvin',
        'Raka',
        'Lina',
        'Bima',
        'Nadia',
      ]);
      final s = await getSession('s1');
      expect(
        s.description,
        'Casual board games, beginners welcome. We teach every game.',
      );
      expect(s.spotsLeft, 3);
    });

    test('attendance save sets attended', () async {
      final past = await getSession('s22');
      expect(past.isEnded, isTrue);
      expect(sessionRangeLabel(past), 'Fri 7 Nov, 19:00–22:00');
      expect(past.joinedCount, 7);
      final before = await participants('s22');
      expect(before.joined.every((e) => e.attended == null), isTrue);

      // participation.md: {attendance: [{user_id, attended}]}, answering
      // the updated entries.
      final updated = asItems(
        await api.put(
          '/sessions/s22/attendance',
          body: {
            'attendance': [
              {'user_id': 'u-tika', 'attended': false},
              {'user_id': 'u-sari', 'attended': true},
            ],
          },
        ),
      ).map(ParticipantEntry.fromJson).toList();
      expect(updated.map((e) => e.id).toList(), ['u-tika', 'u-sari']);
      final saved = await participants('s22');
      ParticipantEntry entry(String id) =>
          saved.joined.firstWhere((e) => e.id == id);
      expect(entry('u-tika').attended, isFalse);
      expect(entry('u-sari').attended, isTrue);
      expect(entry('u-dita').attended, isNull);

      await expectLater(
        api.put(
          '/sessions/s19/attendance',
          body: {
            'attendance': [
              {'user_id': 'u-sari', 'attended': true},
            ],
          },
        ),
        apiError(409),
      );
    });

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

    test('places and areas for the location picker', () async {
      // reference-data.md: autocomplete needs >= 3 characters and a token.
      final leo = asItems(
        await api.get(
          '/places/autocomplete',
          query: const {'q': 'leo', 'session_token': 'token-1'},
        ),
      ).map(PlaceSuggestion.fromJson).toList();
      expect(leo.map((p) => p.primaryText).toList(), [
        'Leo Sport Hall Futsal & Badminton',
        'Leo Sport Futsal',
        'Leo Sport Center',
        'Leo Sports Badminton',
      ]);
      expect(
        leo.first.secondaryText,
        'Jl. Raya Kby. Lama No.182, Cipulir, Kota Jakarta Selatan',
      );
      await expectLater(
        api.get(
          '/places/autocomplete',
          query: const {'q': 'le', 'session_token': 'token-1'},
        ),
        apiError(400),
      );

      final details = PlaceDetails.fromJson(
        asJson(
          await api.get(
            '/places/${leo.first.placeId}',
            query: const {'session_token': 'token-1'},
          ),
        ),
      );
      expect(details.name, 'Leo Sport Hall Futsal & Badminton');
      expect(details.area?.name, 'Cipulir');
      expect(details.nearbyAreas.length, 6);
      expect(details.nearbyAreas.first.id, details.area?.id);

      final pin = PinLookup.fromJson(
        asJson(
          await api.get(
            '/places/reverse-geocode',
            query: geoPointQuery(details.location),
          ),
        ),
      );
      expect(pin.area?.name, 'Cipulir');
      expect(pin.address, contains('Cipulir'));

      final near = asItems(
        await api.get('/areas/nearby', query: geoPointQuery(details.location)),
      ).map(Area.fromJson).toList();
      expect(near.length, 6);
      expect(near.first.name, 'Cipulir');
      await expectLater(api.get('/areas/nearby'), apiError(400));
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

  group('chat', () {
    Matcher apiError(int code, [String? message]) => throwsA(
      isA<TikumApiException>()
          .having((e) => e.statusCode, 'statusCode', code)
          .having((e) => e.message, 'message', message ?? anything),
    );

    const me = 'u-alvin';

    Future<List<ChatRoom>> chats([String filter = 'active']) async =>
        asItems(await api.get('/chats', query: {'filter': filter}))
            .map((j) => ChatRoom.fromJson(j, meId: me))
            .toList();

    Future<ChatRoom> room(String id) async =>
        ChatRoom.fromJson(asJson(await api.get('/chats/$id')), meId: me);

    /// As chatMessagesProvider: oldest first, unsent left out, my messages
    /// read once another member's last_read_at reaches them.
    Future<List<ChatMessage>> messages(String id) async {
      final r = await room(id);
      final list = asItems(await api.get('/chats/$id/messages')).reversed
          .map((j) => ChatMessage.fromJson(j, meId: me))
          .toList();
      return [
        for (final m in list)
          if (!m.isUnsent)
            m.isMine
                ? m.withStatus(r.readByOthers(m.sentAt, me) ? 'read' : 'sent')
                : m,
      ];
    }

    test('GET /chats lists Board Game Night first with unread 3', () async {
      final list = await chats();
      final first = list.first;
      expect(first.id, 'c-s1');
      expect(first.title, 'Board Game Night');
      expect(first.unreadCount, 3);
      expect(first.preview, 'See you at 7!');
      expect(first.subtitle, '5 people');
      expect(dayTimeLabel(first.session!.startTime), 'Fri 14 Nov, 19:00');

      // The Figma inbox (7a) shows these 7; older host chats follow below.
      final active = list.take(7).toList();
      expect(active.map((c) => c.title).toList(), [
        'Board Game Night',
        'Sunmori Crew',
        'Tika',
        'Badminton Doubles',
        'Raka Pratama',
        'Futsal 5v5',
        'Sari',
      ]);
      expect(active.map((c) => chatAgoLabel(c.lastMessageAt!)).toList(), [
        '1h',
        '2h',
        '4h',
        '5h',
        '5h',
        '1d',
        '3d',
      ]);
      expect(active.map((c) => c.preview).toList(), [
        'See you at 7!',
        'Sunday 06:00 at BSD?',
        'Coming to the Morning Run on Sunday?',
        'Court 3, bring water',
        'You: Nice. See you at the arena at 4!',
        'Bibs provided',
        'Thanks for hosting!',
      ]);
      expect(active.map((c) => c.unreadCount).toList(), [3, 1, 1, 0, 0, 0, 0]);
      final group = active[1];
      expect(group.isGroup, isTrue);
      expect(group.memberCount, 6);
      expect(group.subtitle, '6 members');
      expect(group.membersPreview.length, 3);
      expect(active[4].subtitle, 'Friend');

      final archived = await chats('archived');
      expect(
        archived
            .map((c) => '${c.title} · ${shortDateLabel(c.session!.startTime)}')
            .toList(),
        ['Padel for Beginners · 13 Nov', 'Futsal 5v5 · 8 Nov'],
      );
      // D3 = C: one line for a reschedule and a replacement alike.
      expect(archived.map((c) => c.archivedNote).toSet(), {
        'Moved to a new session',
      });
      expect(list.map((c) => c.id), isNot(contains('c-s5')));
      expect(list.map((c) => c.id), isNot(contains('c-dm-andre')));
      await expectLater(
        api.get('/chats', query: const {'filter': 'nope'}),
        apiError(400),
      );
    });

    // My own system events say "You", others' name the sender's first name.
    test('system event previews say "You" or the first name', () {
      String preview(
        String senderId,
        String event, {
        String? sender,
        String? subject,
      }) => ChatRoom(
        id: 'c-test',
        type: 'session',
        createdAt: DateTime.utc(2025, 11, 14),
        meId: me,
        lastMessage: MessagePreview(
          id: 'm-test',
          senderId: senderId,
          senderName: sender,
          subjectName: subject,
          sentAt: DateTime.utc(2025, 11, 14),
          event: event,
        ),
      ).preview;

      expect(preview(me, 'joined_session'), 'You joined the session');
      expect(preview(me, 'left_session'), 'You left the session');
      expect(preview(me, 'group_created'), 'You created the group');
      expect(
        preview(me, 'member_added', subject: 'Sari Wulandari'),
        'You added Sari',
      );
      expect(preview(me, 'rescheduled'), 'You rescheduled the session');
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
      expect(preview('u-raka', 'cancelled', sender: raka), 'Session cancelled');
      // A deleted profile has no name.
      expect(preview('u-gone', 'joined_session'), 'Someone joined the session');
    });

    test('the Inbox names who joined from the sample backend', () async {
      final rooms = [...await chats(), ...await chats('archived')];
      final withEvent = rooms
          .where((r) => r.lastMessage?.event != null)
          .toList();
      expect(withEvent, isNotEmpty);
      for (final room in withEvent) {
        expect(room.lastMessage!.senderName, isNotNull, reason: room.id);
        expect(room.preview, isNot(startsWith('Someone')), reason: room.id);
      }
    });

    test('Board Game Night messages match the Figma chat', () async {
      final list = await messages('c-s1');
      expect(list.map((m) => m.text).toList(), [
        "Hi all! I'll bring Catan and Codenames. Anything else you want to play?",
        'Splendor please 🙏',
        'I can bring Dixit. Is there parking near Kopi Ruang?',
        'Bima joined the session',
        "Yes, there's parking in front. See you at 7!",
        'See you at 7!',
      ]);
      expect(list.map((m) => timeLabel(m.sentAt)).toList(), [
        '20:14',
        '20:20',
        '20:31',
        '20:45',
        '09:02',
        '18:02',
      ]);
      expect(chatDayLabel(list.first.sentAt), 'Yesterday');
      expect(chatDayLabel(list.last.sentAt), 'Today');
      expect(list.first.isMine, isTrue);
      expect(list.first.statusLabel, 'Read');
      expect(list[1].statusLabel, isNull);
      expect(list[3].isSystem, isTrue);
      expect(list[3].event, 'joined_session');
      expect(
        list[4].attachments.single.imagePath,
        'assets/images/sessions/board-game-night.jpg',
      );
      expect(list[4].statusLabel, 'Read');
      expect(list.last.sender.name, 'Nadia');

      final sari = await messages('c-dm-sari');
      final video = sari.first.attachments.firstWhere((a) => a.isVideo);
      expect(durationLabel(video.durationSeconds!), '0:12');
      final raka = await messages('c-dm-raka');
      expect(chatMediaTimeLabel(raka.first.sentAt), 'Today, 14:02');
    });

    test('sending appends the message; a retried id is not doubled', () async {
      final body = {'id': 'msg-1', 'content': 'Snacks are on me tonight'};
      final sent = ChatMessage.fromJson(
        asJson(await api.post('/chats/c-s1/messages', body: body)),
        meId: me,
      );
      expect(sent.isMine, isTrue);
      await api.post('/chats/c-s1/messages', body: body);
      final list = await messages('c-s1');
      expect(list.where((m) => m.id == 'msg-1').length, 1);
      expect(list.last.text, 'Snacks are on me tonight');
      expect(list.last.statusLabel, 'Sent');
      final first = (await chats()).first;
      expect(first.id, 'c-s1');
      expect(first.preview, 'You: Snacks are on me tonight');
      expect(first.unreadCount, 0);
      await expectLater(
        api.post('/chats/c-s1/messages', body: {'content': 'no id'}),
        apiError(400),
      );
    });

    test('more than 10 attachments fail with the exact message', () async {
      List<Map<String, Object?>> items(int n) => [
        for (var i = 0; i < n; i++)
          {
            'file_path': 'assets/images/sessions/board-game-night.jpg',
            'media_type': 'photo',
          },
      ];
      await expectLater(
        api.post(
          '/chats/c-s1/messages',
          body: {'id': 'msg-11', 'attachments': items(11)},
        ),
        apiError(400, 'You can send up to 10 items at once'),
      );
      expect(tooManyAttachmentsMessage, 'You can send up to 10 items at once');
      final album = ChatMessage.fromJson(
        asJson(
          await api.post(
            '/chats/c-s1/messages',
            body: {
              'id': 'msg-10',
              'content': 'Games are set up at the long table at the back',
              'attachments': items(10),
            },
          ),
        ),
      );
      expect(album.attachments.length, 10);
      expect(album.isAlbum, isTrue);
    });

    test('the archived Karaoke chat is read-only', () async {
      final s5 = Session.fromJson(asJson(await api.get('/sessions/s5')));
      expect(s5.chatRoomId, 'c-s5');
      final r = await room('c-s5');
      expect(r.isArchived, isTrue);
      expect(r.subtitle, 'archived');
      expect(dayTimeLabel(r.session!.startTime), 'Thu 20 Nov, 20:00');
      await expectLater(
        api.post('/chats/c-s5/messages', body: {'id': 'x', 'content': 'Hi?'}),
        apiError(409),
      );
      final list = await messages('c-s5');
      expect(list.last.text, 'Kevin rescheduled the session');
      expect(chatDayLabel(list.first.sentAt), 'Wed 19 Nov');
    });

    test("accepting Andre's request moves it to the normal list", () async {
      final before = await chats('requests');
      expect(before.map((c) => c.id).toList(), ['c-dm-andre', 'c-dm-lina']);
      final andre = before.first;
      expect(andre.isRequest, isTrue);
      expect(andre.subtitle, 'Message request');
      expect(andre.request?.sender.firstName, 'Andre');
      expect(andre.request?.message, 'Hi! Is Board Game Night still open?');
      expect(chatAgoLabel(andre.lastMessageAt!), '2h');
      expect(chatAgoLabel(before.last.lastMessageAt!), '1d');

      final accepted = ChatRoom.fromJson(
        asJson(
          await api.patch(
            '/chats/c-dm-andre',
            body: {'request_status': 'accepted'},
          ),
        ),
      );
      expect(accepted.requestStatus, 'accepted');
      expect(accepted.isRequest, isFalse);
      expect((await chats('requests')).map((c) => c.id).toList(), [
        'c-dm-lina',
      ]);
      expect((await chats()).map((c) => c.id), contains('c-dm-andre'));
      await expectLater(
        api.patch('/chats/c-dm-andre', body: {'request_status': 'declined'}),
        apiError(409),
      );
    });

    test('unsend, direct chats and groups', () async {
      expect(await api.delete('/chats/c-dm-raka/messages/m-dm-raka-2'), isNull);
      expect(
        (await chats()).firstWhere((c) => c.id == 'c-dm-raka').preview,
        'Message unsent',
      );
      // Someone else's message: 404 (chats.md).
      await expectLater(
        api.delete('/chats/c-dm-raka/messages/m-dm-raka-1'),
        apiError(404),
      );
      expect((await messages('c-dm-raka')).length, 1);

      final dm = ChatRoom.fromJson(
        asJson(
          await api.post(
            '/chats',
            body: {'type': 'direct', 'user_id': 'u-raka'},
          ),
        ),
      );
      expect(dm.id, 'c-dm-raka');

      final group = ChatRoom.fromJson(
        asJson(
          await api.post(
            '/chats',
            body: {
              'type': 'group',
              'name': 'Padel Squad',
              'member_ids': ['u-raka'],
            },
          ),
        ),
      );
      expect(group.title, 'Padel Squad');
      expect(group.subtitle, '2 members');
      final added = ChatRoom.fromJson(
        asJson(
          await api.post(
            '/chats/${group.id}/members',
            body: {
              'user_ids': ['u-tika'],
            },
          ),
        ),
      );
      expect(added.memberCount, 3);
      expect(added.members.map((p) => p.id), contains('u-tika'));
      expect((await messages(group.id)).map((m) => m.text).toList(), [
        'Alvin created the group',
        'Alvin added Tika to the group',
      ]);
      expect((await chats()).first.id, group.id);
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
      await actions.markRead('c-dm-tika');
      final tika = (await container.read(chatsProvider.future))
          .firstWhere((c) => c.id == 'c-dm-tika');
      expect(tika.unreadCount, 0);
      // Reading reloads Me, whose count drives the Social tab dot.
      expect(
        (await container.read(meProvider.future)).unreadChatCount,
        before - 1,
      );
      // Reading it again can't change the count, so Me stays: an open chat
      // reads on every new message, and its providers wait for Me.
      await actions.markRead('c-dm-tika');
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

  test('initialsOf matches the Figma avatars', () {
    expect(initialsOf('Alvin Wijaya'), 'AW');
    expect(initialsOf('Raka'), 'RK');
    expect(initialsOf('Lina'), 'LN');
    expect(initialsOf('Bima'), 'BM');
  });

  group('notifications, profiles, friends and settings', () {
    Matcher apiError(int code, [String? message]) => throwsA(
      isA<TikumApiException>()
          .having((e) => e.statusCode, 'statusCode', code)
          .having((e) => e.message, 'message', message ?? anything),
    );

    /// One tab as the screen loads it: `needs_action=true`, then the first
    /// page of `needs_action=false`.
    Future<NotificationsTab> tab(String name) async {
      Future<NotificationsPage> page(bool needsAction) async =>
          NotificationsPage.fromJson(
            asJson(
              await api.get(
                '/notifications',
                query: notificationsQuery(name, needsAction: needsAction),
              ),
            ),
          );
      final top = await page(true);
      final rest = await page(false);
      return NotificationsTab(
        tab: name,
        needsAction: top.items,
        items: rest.items,
        nextCursor: rest.nextCursor,
        unreadCounts: rest.unreadCounts,
      );
    }

    Future<UserProfile> profile(String id) async =>
        UserProfile.fromJson(asJson(await api.get('/users/$id')));

    Future<List<Friendship>> friendships([
      Map<String, String> query = const {},
    ]) async =>
        asItems(await api.get('/friends', query: query))
            .map(Friendship.fromJson)
            .toList();

    Future<List<Friendship>> requests() =>
        friendships(const {'status': 'incoming'});

    Future<List<BlockedUser>> blocked() async =>
        asItems(await api.get('/blocks')).map(BlockedUser.fromJson).toList();

    test('sessions tab: needs your action and the rest', () async {
      final sessions = await tab('sessions');
      // Newest first (notifications.md § GET /notifications).
      expect(sessions.needsAction.map((n) => n.title).toList(), [
        'Morning Run 5K',
        'Car Meetup',
        'Padel for Beginners',
      ]);
      final run = sessions.needsAction.first;
      expect(run.isInvitation, isTrue);
      expect(run.refs.invitationId, 'inv-s4');
      expect(run.content, 'Tika invited you and your friend Dimas is going.');
      expect(notificationAgoLabel(run.sentAt), '12m ago');
      expect(run.isRead, isFalse);

      final car = sessions.needsAction[1];
      expect(car.isUnderMinimum, isTrue);
      expect(car.content, 'Only 2 of the 4 needed have joined.');
      expect(notificationAgoLabel(car.sentAt), '5h ago');
      expect(cardWhenLabel(car.session!.startTime), '15 Nov, 14:00');

      final padel = sessions.needsAction.last;
      expect(padel.isInvitation, isTrue);
      expect(padel.refs.invitationId, 'inv-s10-invited');
      expect(padel.content, 'Lina rescheduled it from Thu 13 Nov.');
      expect(notificationAgoLabel(padel.sentAt), '1d ago');

      expect(sessions.items.map((n) => n.title).toList(), [
        'Badminton Doubles',
        'Board Game Night',
        'Car Meetup',
        'Badminton Doubles',
        'Badminton Doubles',
        'Movie Night',
        'Futsal 5v5',
      ]);
      expect(sessions.items.map((n) => n.content).toList(), [
        'Starts Sat 15 Nov, 19:00 at GOR Bintaro.',
        'Starts Fri 14 Nov, 19:00 at Kopi Ruang.',
        'Only 2 of the 4 needed have joined before the 14:00 deadline.',
        'Now Rp62.5k per person because a participant left.',
        'Your request to join was approved.',
        "Cancelled because it didn't reach the minimum.",
        'The host updated the description.',
      ]);
      expect(
        sessions.items.map((n) => notificationAgoLabel(n.sentAt)).toList(),
        ['now', '1h ago', '8h ago', '1d ago', '2d ago', '2d ago', '2d ago'],
      );
      expect(shortDateLabel(sessions.items[5].session!.startTime), '12 Nov');
      expect(sessions.unreadCounts, {'sessions': 1, 'friends': 1, 'system': 1});
      expect(sessions.unreadTotal, 3);
      expect(
        Me.fromJson(asJson(await api.get('/me'))).unreadNotificationCount,
        3,
      );
    });

    test('friends and system tabs', () async {
      final friends = await tab('friends');
      final nadia = friends.needsAction.single;
      expect(nadia.title, 'Nadia');
      expect(nadia.actor?.id, 'u-nadia');
      expect(nadia.content, 'Sent you a friend request.');
      expect(nadia.refs.friendshipId, 'f-5');
      expect(nadia.hasFriendRequestActions, isTrue);
      expect(notificationAgoLabel(nadia.sentAt), '12m ago');
      expect(
        friends.items
            .map((n) => '${n.title} ${notificationAgoLabel(n.sentAt)}')
            .toList(),
        ['Kevin 3d ago', 'Sari 1w ago'],
      );
      expect(friends.items.map((n) => n.content).toSet(), {
        'Accepted your friend request.',
      });

      final system = await tab('system');
      expect(system.needsAction, isEmpty);
      expect(
        system.items
            .map((n) => '${n.title} · ${notificationAgoLabel(n.sentAt)}')
            .toList(),
        [
          'Report reviewed · 1d ago',
          'Password changed · 3d ago',
          'Message request removed · 5d ago',
          'Terms & privacy policy updated · 1w ago',
          'Account warning · 1w ago',
        ],
      );
      expect(system.items.first.content, "We've reviewed your report.");
      expect(system.items.first.isRead, isFalse);

      final read = TikumNotification.fromJson(
        asJson(
          await api.patch(
            '/notifications/n-nadia-request',
            body: {'is_read': true},
          ),
        ),
      );
      expect(read.isRead, isTrue);
      expect((await tab('system')).unreadTotal, 2);
      await expectLater(
        api.patch('/notifications/n-nadia-request', body: {'is_read': 'yes'}),
        throwsA(isA<TikumApiException>()),
      );
      await api.post('/notifications/read', body: {'tab': 'system'});
      expect((await tab('system')).unreadIn('system'), 0);
    });

    test('declining an invitation removes its action card', () async {
      Future<List<String?>> needsAction() async =>
          (await tab('sessions')).needsAction.map((n) => n.sessionId).toList();
      await api.patch('/invitations/inv-s4', body: {'status': 'declined'});
      expect(await needsAction(), ['s17', 's10-invited']);
      await api.patch('/invitations/inv-s4', body: {'status': 'pending'});
      expect((await needsAction()).length, 3);
      await api.post(
        '/sessions/s17/cancel',
        body: {'reason': 'Not enough people'},
      );
      expect(await needsAction(), ['s4', 's10-invited']);
    });

    test("accepting Nadia's request makes her a friend", () async {
      final before = await requests();
      expect(before.map((r) => r.user.name).toList(), ['Nadia']);
      expect(before.single.id, 'f-5');
      expect(before.single.isIncoming, isTrue);
      expect((await profile('u-nadia')).hasRequestedMe, isTrue);

      await api.patch('/friends/f-5', body: {'status': 'accepted'});
      final nadia = await profile('u-nadia');
      expect(nadia.isFriend, isTrue);
      expect(await requests(), isEmpty);
      expect((await friendships()).map((f) => f.user.name), contains('Nadia'));
      expect(Me.fromJson(asJson(await api.get('/me'))).friendsCount, 39);
      expect((await tab('friends')).needsAction, isEmpty);
    });

    test('other profiles: stats, interests, hosting and friendship', () async {
      final raka = await profile('u-raka');
      expect(raka.name, 'Raka Pratama');
      // Mutual friends by name replace the count after the username.
      expect(raka.handleLine, '@raka');
      expect(raka.mutualFriendsCount, 2);
      expect(raka.mutualFriendsLine, 'Friends with Dimas and Tika');
      expect(raka.attendedLabel, '18 of 18');
      expect(raka.user.hostedCount, 6);
      expect(raka.friendsCount, 21);
      expect(raka.isFriend, isTrue);
      expect(raka.interests.map((c) => c.name).toList(), ['Sports', 'Games']);
      expect(raka.hostingSoon.map((s) => s.name), contains('Futsal 5v5'));
      expect(raka.friendshipId, 'f-1');

      final lina = await profile('u-lina');
      expect(lina.handleLine, '@lina');
      expect(lina.mutualFriendsLine, 'Friends with Raka');
      // Two names and the rest as a count once there are more than 3.
      final named = [...raka.mutualFriends, ...lina.mutualFriends];
      expect(
        UserProfile(
          user: lina.user,
          mutualFriendsCount: 3,
          mutualFriends: named,
        ).mutualFriendsLine,
        'Friends with Dimas, Tika and Raka',
      );
      expect(
        UserProfile(
          user: lina.user,
          mutualFriendsCount: 5,
          mutualFriends: named,
        ).mutualFriendsLine,
        'Friends with Dimas, Tika and 3 others',
      );
      expect(lina.attendedLabel, '9 of 9');
      expect(lina.user.hostedCount, 4);
      expect(lina.friendsCount, 18);
      expect(lina.isRequestedByMe, isTrue);
      expect(lina.interests.map((c) => c.name).toList(), [
        'Sports',
        'Creative & Learning',
      ]);
      expect(lina.hostingSoon.map((s) => s.name).toList(), [
        'Padel for Beginners',
      ]);

      final dita = await profile('u-dita');
      expect(dita.handleLine, '@dita.w');
      expect(dita.friendshipId, isNull);
      expect(dita.isFriend || dita.isRequestedByMe, isFalse);

      final me = await profile('u-alvin');
      expect(me.id, 'u-alvin');
      expect(me.friendsCount, 38);
      expect(me.attendedLabel, '24 of 24');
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
      expect(andre.isRequestedByMe, isTrue);
      await api.delete('/friends/${andre.friendshipId}');
      expect((await profile('u-andre')).friendshipId, isNull);
    });

    test(
      'PATCH /me with a taken username fails with the exact message',
      () async {
        await expectLater(
          api.patch('/me', body: {'username': 'raka'}),
          apiError(409, 'This username is taken. Try another one.'),
        );
        expect(usernameTakenError, 'This username is taken. Try another one.');
        final me = Me.fromJson(
          asJson(
            await api.patch(
              '/me',
              body: {
                'name': 'Alvin W',
                'username': '@Alvin.W',
                'home_district_code': '31.74.07',
                'message_permission': 'friends',
                'photo_path': 'assets/images/sessions/board-game-night.jpg',
                'interest_category_ids': [4],
              },
            ),
          ),
        );
        expect(me.name, 'Alvin W');
        expect(me.username, 'alvin.w');
        expect(me.homeDistrict?.name, 'Kebayoran Baru');
        expect(me.homeDistrict?.city, 'South Jakarta');
        expect(me.interests.map((c) => c.slug).toList(), ['food_drinks']);
        expect(me.messagePermission, 'friends');
        expect(me.photoPath, 'assets/images/sessions/board-game-night.jpg');
        expect(me.photoUrl, 'assets/images/sessions/board-game-night.jpg');
        final removed = Me.fromJson(
          asJson(await api.patch('/me', body: {'photo_path': null})),
        );
        expect(removed.photoPath, isNull);
        await expectLater(
          api.patch('/me', body: {'message_permission': 'huge'}),
          apiError(422),
        );
      },
    );

    test('account and notification settings', () async {
      // The password changes through Supabase Auth (AuthGateway), not the
      // API. DELETE /me answers without a body.
      await api.delete('/me');

      final settings = asItems(await api.get('/me/notification-settings'))
          .map(NotificationSetting.fromJson)
          .toList();
      expect(settings.length, 5);
      expect(settings.where((s) => !s.isEnabled), isEmpty);
      final updated = asItems(
        await api.put(
          '/me/notification-settings',
          body: notificationSettingsBody(const [
            NotificationSetting(type: 'messages', isEnabled: false),
          ]),
        ),
      ).map(NotificationSetting.fromJson).toList();
      expect(isNotificationEnabled(updated, 'messages'), isFalse);
      expect(isNotificationEnabled(updated, 'reminders'), isTrue);
    });

    test('blocked users, unblock and block again', () async {
      final list = await blocked();
      expect(list.map((b) => b.user.name).toList(), ['Rizky', 'dian_88']);
      expect(list.map((b) => b.blockedOnText).toList(), [
        'Blocked on 2 Nov',
        'Blocked on 19 Oct',
      ]);
      await api.delete('/blocks/u-f09');
      expect((await blocked()).map((b) => b.user.name).toList(), ['dian_88']);
      // No undo: blocking again is a new block, listed first.
      await api.post('/blocks', body: {'user_id': 'u-f09'});
      expect((await blocked()).first.user.name, 'Rizky');

      await api.post('/blocks', body: {'user_id': 'u-raka'});
      final raka = await profile('u-raka');
      expect(raka.isBlocked, isTrue);
      expect(raka.isFriend, isFalse);
    });

    test('a report with two targets fails; also_block adds a block', () async {
      await expectLater(
        api.post(
          '/reports',
          body: {
            'reason': 'spam_or_advertising',
            'session_id': 's2',
            'user_id': 'u-yoga',
          },
        ),
        apiError(400, reportTargetError),
      );
      await expectLater(
        api.post('/reports', body: {'reason': 'spam_or_advertising'}),
        apiError(400, reportTargetError),
      );
      await api.post(
        '/reports',
        body: {
          'reason': 'harassment_or_unsafe_behaviour',
          'details': 'Rude in the chat.',
          'user_id': 'u-andre',
          'block_user': true,
        },
      );
      expect((await blocked()).map((b) => b.user.name).toList(), [
        'Andre Putra',
        'Rizky',
        'dian_88',
      ]);
      expect((await profile('u-andre')).isBlocked, isTrue);

      await api.post(
        '/reports',
        body: {
          'reason': 'spam_or_advertising',
          'session_id': 's2',
          'hide_session': true,
        },
      );
      final search = SessionSearchResult.fromJson(
        asJson(await api.get('/sessions', query: const {'q': 'basketball'})),
      );
      expect(search.total, 0);
      final feed = HomeFeed.fromJson(asJson(await api.get('/home')));
      expect(
        feed.sections.first.sessions.map((s) => s.id),
        isNot(contains('s2')),
      );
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
      // DELETE /friends/{id} unfriends; there is no undo.
      await actions.declineOrRemoveFriend('f-5');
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
