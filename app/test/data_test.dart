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

    test('formatRupiahShort', () {
      expect(formatRupiahShort(50000), 'Rp50k');
      expect(formatRupiahShort(62500), 'Rp62.5k');
      expect(formatRupiahShort(1500000), 'Rp1.5jt');
      expect(formatRupiahShort(0), 'Rp0');
    });

    test('currentSplitShare', () async {
      final s = await getSession('s11');
      expect(s.feeAmount, 500000);
      expect(s.joinedCount, 8);
      expect(currentSplitShare(s), 62500);
      expect(currentSplitShare(s, joinedCount: 7), closeTo(71428, 1));
      expect(
        formatRupiahShort(currentSplitShare(s, joinedCount: 7)),
        'Rp71.4k',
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
      expect(hostedByLabel(s), 'Hosted by Raka');
      expect(hostStatsLabel(s), 'Attended 18 of 18 · hosted 6');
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
      expect(cancelReasonLabel(withReason('under_minimum')), 'Under minimum');
      expect(
        listNoteOf(withReason('under_minimum')),
        'Cancelled · under minimum',
      );
      expect(
        cancelReasonLabel(withReason('account_deleted')),
        'The host deleted their account',
      );
      expect(cancelReasonLabel(withReason('Court flooded.')), 'Court flooded.');
      expect(listNoteOf(withReason(null)), 'Cancelled');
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
        asJson(await api.post('/sessions/s2/leave')),
      );
      expect(after.myParticipationStatus, 'left');
      expect(after.joinedCount, before.joinedCount);
    });

    test('accepting the Morning Run invitation joins', () async {
      final before = await getSession('s4');
      expect(before.myInvitation?.id, 'inv-s4');
      expect(before.myInvitation?.status, 'pending');
      expect(before.myInvitation?.invitedBy?.name, 'Tika');
      expect(before.friendsGoing, ['Dimas']);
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
      expect(afterDeadline.canLeave, isFalse);
      expect(afterDeadline.rescheduledFrom?.id, 's12');
      await expectLater(
        api.post('/sessions/s13-after-deadline/leave'),
        throwsA(isA<TikumApiException>()),
      );
      expect((await getSession('s12')).rescheduledTo?.id, 's13');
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
      expect(feed.sections.first.key, 'popular_near_you');
      expect(feed.sections.first.subtitle, 'Sessions near Pondok Aren');
    });

    test('HostActions.deleteDraft and restoreDraft refresh drafts', () async {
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
      final body = await actions.deleteDraft('d-futsal-night');
      final afterDelete = await container.read(draftsProvider.future);
      expect(afterDelete.map((d) => d.displayName).toList(), [
        'Untitled session',
      ]);
      await actions.restoreDraft(body);
      final restored = await container.read(draftsProvider.future);
      expect(restored.map(draftMetaLabel).toList(), [
        'Sat 15 Nov, 19:00 · Edited Fri 14 Nov',
        'Sports · Thu 20 Nov, 20:00 · Edited Thu 13 Nov',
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
        asJsonList(await api.get('/me/sessions'))
            .map(Session.fromJson)
            .toList();

    Future<List<Session>> drafts() async => asJsonList(
      await api.get('/me/sessions', query: const {'status': 'draft'}),
    ).map(Session.fromJson).toList();

    Future<SessionParticipants> participants(String id) async =>
        SessionParticipants.fromJson(
          asJson(await api.get('/sessions/$id/participants')),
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
        apiError(422, 'This time has already passed. Pick a time after now.'),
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
        draftMetaLabel(initial.first),
        'Sat 15 Nov, 19:00 · Edited Fri 14 Nov',
      );
      expect(
        draftMetaLabel(initial.last),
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

      final body = asJson(await api.delete('/sessions/d-futsal-night'));
      expect(
        (await drafts()).map((d) => d.id),
        isNot(contains('d-futsal-night')),
      );
      final restored = Session.fromJson(
        asJson(await api.post('/sessions', body: body)),
      );
      expect(restored.displayName, 'Futsal Night');
      expect(
        draftMetaLabel(restored),
        'Sports · Thu 20 Nov, 20:00 · Edited Thu 13 Nov',
      );

      await expectLater(api.delete('/sessions/s17'), apiError(409));

      final published = Session.fromJson(
        asJson(
          await api.patch(
            '/sessions/${restored.id}',
            body: {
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
        apiError(422, 'This time has already passed. Pick a time after now.'),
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
      'in-place edits follow the only-decrease / only-increase rules',
      () async {
        Future<Object?> edit(Map<String, Object?> body) =>
            api.patch('/sessions/s19', body: body);
        await expectLater(
          edit({'fee_amount': 70000}),
          apiError(422, 'The price can only decrease.'),
        );
        await expectLater(
          edit({'min_participants': 5}),
          apiError(422, 'The minimum can only decrease.'),
        );
        await expectLater(
          edit({'max_participants': 5}),
          apiError(422, 'The maximum can only increase.'),
        );
        await expectLater(
          edit({'reserved_slots': 0}),
          apiError(422, 'Reserved spots can only increase.'),
        );
        await expectLater(
          edit({'start_time': '2025-11-23T10:00:00+07:00'}),
          apiError(422),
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
        final free = Session.fromJson(asJson(await edit({'fee_type': 'free'})));
        expect(free.isFree, isTrue);
        expect(free.feeAmount, 0);
      },
    );

    test('Coffee Cupping participants, approve and reject', () async {
      final s = await getSession('s19');
      expect(slotsCaption(s), '4/6 joined · incl. 1 reserved · min 4');
      expect(s.description, startsWith('We taste four single-origin coffees'));

      final p = await participants('s19');
      expect(p.requests.map((e) => e.user.username).toList(), [
        'andre.padel',
        'dita.w',
      ]);
      expect(p.requests.map((e) => e.subtitle).toList(), [
        'Attended 12 of 13 · 2 mutual friends',
        'New to Tikum · no sessions yet',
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

      final approved = SessionParticipants.fromJson(
        asJson(
          await api.patch(
            '/sessions/s19/participants/u-andre',
            body: {'status': 'joined'},
          ),
        ),
      );
      expect(approved.joined.map((e) => e.id), contains('u-andre'));
      expect(approved.takenCount, 5);

      final rejected = SessionParticipants.fromJson(
        asJson(
          await api.patch(
            '/sessions/s19/participants/u-dita',
            body: {'status': 'rejected'},
          ),
        ),
      );
      expect(rejected.requests, isEmpty);
      final undone = SessionParticipants.fromJson(
        asJson(
          await api.patch(
            '/sessions/s19/participants/u-dita',
            body: {'status': 'pending'},
          ),
        ),
      );
      expect(undone.requests.single.id, 'u-dita');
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

      final saved = SessionParticipants.fromJson(
        asJson(
          await api.put(
            '/sessions/s22/attendance',
            body: {
              'attended': {'u-tika': false, 'u-sari': true},
            },
          ),
        ),
      );
      ParticipantEntry entry(String id) =>
          saved.joined.firstWhere((e) => e.id == id);
      expect(entry('u-tika').attended, isFalse);
      expect(entry('u-sari').attended, isTrue);
      expect(entry('u-dita').attended, isNull);

      await expectLater(
        api.put(
          '/sessions/s19/attendance',
          body: {
            'attended': {'u-sari': true},
          },
        ),
        apiError(409),
      );
    });

    test('friends to invite to Board Game Night', () async {
      Future<List<FriendEntry>> friends() async => asJsonList(
        await api.get('/friends', query: const {'session_id': 's1'}),
      ).map(FriendEntry.fromJson).toList();
      final list = await friends();
      expect(list.map((f) => f.user.name).toList(), [
        'Tika',
        'Dimas',
        'Sari',
        'Kevin',
      ]);
      expect(list.map((f) => f.nextSessionLabel).toList(), [
        'Hosting Morning Run 5K · Sun',
        'Going to Badminton Doubles · Sat',
        'Going to Coffee Cupping · 22 Nov',
        'Hosting Karaoke Night · Thu',
      ]);
      expect(list.any((f) => f.invited), isFalse);
      await api.post('/sessions/s1/invitations', body: {'user_id': 'u-tika'});
      final after = await friends();
      expect(after.firstWhere((f) => f.id == 'u-tika').invited, isTrue);
      await expectLater(
        api.post('/sessions/s1/invitations', body: {'user_id': 'u-yoga'}),
        apiError(403),
      );
    });

    test('places and areas for the location picker', () async {
      final leo = asJsonList(
        await api.get('/places', query: const {'q': 'leo'}),
      ).map(Place.fromJson).toList();
      expect(leo.map((p) => p.name).toList(), [
        'Leo Sport Hall Futsal & Badminton',
        'Leo Sport Futsal',
        'Leo Sport Center',
        'Leo Sports Badminton',
      ]);
      expect(leo.first.area.name, 'Cipulir');
      expect(
        leo.first.subtitle,
        'Jl. Raya Kby. Lama No.182, Cipulir, Kota Jakarta Selatan',
      );
      expect(leo[1].subtitle, 'Pondok Kacang Timur, Kota Tangerang Selatan');

      final seduh = asJsonList(
        await api.get('/places', query: const {'q': 'seduh lab'}),
      ).map(Place.fromJson).toList();
      expect(seduh.single.area.name, 'Kebayoran Lama');

      final near = asJsonList(
        await api.get('/areas', query: const {'near': '13'}),
      ).map(Area.fromJson).toList();
      expect(near.map((a) => a.name).toList(), [
        'Cipulir',
        'Grogol Selatan',
        'Kebayoran Lama Utara',
        'Kebayoran Lama Selatan',
        'Ulujami',
        'Petukangan Utara',
      ]);
      expect(near.last.district, 'Pesanggrahan');
    });
  });

  group('chat', () {
    Matcher apiError(int code, [String? message]) => throwsA(
      isA<TikumApiException>()
          .having((e) => e.statusCode, 'statusCode', code)
          .having((e) => e.message, 'message', message ?? anything),
    );

    Future<List<ChatRoom>> chats() async =>
        asJsonList(await api.get('/chats')).map(ChatRoom.fromJson).toList();

    Future<List<ChatRoom>> requests() async =>
        asJsonList(await api.get('/chats', query: const {'requests': 'true'}))
            .map(ChatRoom.fromJson)
            .toList();

    Future<List<ChatMessage>> messages(String id) async =>
        asJsonList(await api.get('/chats/$id/messages'))
            .map(ChatMessage.fromJson)
            .toList();

    test(
      'GET /chats lists Board Game Night first with unread 3 and its preview',
      () async {
        final list = await chats();
        final first = list.first;
        expect(first.id, 'c-s1');
        expect(first.title, 'Board Game Night');
        expect(first.unreadCount, 3);
        expect(first.preview, 'Nadia: See you at 7!');
        expect(first.subtitle, '5 participants · Fri 14 Nov, 19:00');
        expect(pinnedSessionDetail(first.session!), 'Kopi Ruang · 5/8 · Free');

        // The Figma inbox (7a) shows these 7; older host chats follow below.
        final active = list.where((c) => !c.isArchived).take(7).toList();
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
          'Nadia: See you at 7!',
          'Bima: Sunday 06:00 at BSD?',
          'Coming to the Morning Run on Sunday?',
          'Raka: Court 3, bring water',
          'You: Nice. See you at the arena at 4!',
          'Raka: Bibs provided',
          'Thanks for hosting!',
        ]);
        expect(active.map((c) => c.unreadCount).toList(), [
          3,
          5,
          1,
          0,
          0,
          0,
          0,
        ]);
        final group = active[1];
        expect(group.isGroup, isTrue);
        expect(group.memberCount, 6);
        expect(group.subtitle, '6 members');
        expect(active[4].subtitle, 'Friend');
        expect(
          pinnedSessionDetail(active[3].session!),
          'GOR Bintaro · 8/10 · Rp50k–100k',
        );
        expect(
          pinnedSessionDetail(active[5].session!),
          'Futsal Arena · 8/12 · Rp40k',
        );

        final archived = list.where((c) => c.isArchived).toList();
        expect(
          archived
              .map(
                (c) => '${c.title} · ${shortDateLabel(c.session!.startTime)}',
              )
              .toList(),
          ['Padel for Beginners · 13 Nov', 'Futsal 5v5 · 8 Nov'],
        );
        expect(archived.map((c) => c.archivedNote).toSet(), {
          'Read-only · rescheduled to Sun 16 Nov',
        });
        expect(list.map((c) => c.id), isNot(contains('c-s5')));
        expect(list.map((c) => c.id), isNot(contains('c-dm-andre')));
      },
    );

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
      expect(list.first.statusLabel, '✓✓ Read');
      expect(list[1].statusLabel, isNull);
      expect(list[3].isSystem, isTrue);
      expect(
        list[4].attachments.single.filePath,
        'assets/images/sessions/board-game-night.jpg',
      );
      expect(list[4].statusLabel, '✓✓ Read');
      expect(list.last.sender.name, 'Nadia');

      final sari = await messages('c-dm-sari');
      final video = sari.first.attachments.firstWhere((a) => a.isVideo);
      expect(durationLabel(video.durationSeconds!), '0:12');
      final raka = await messages('c-dm-raka');
      expect(chatMediaTimeLabel(raka.first.sentAt), 'Today, 14:02');
    });

    test('sending appends the message and updates the preview', () async {
      final sent = ChatMessage.fromJson(
        asJson(
          await api.post(
            '/chats/c-s1/messages',
            body: {'content': 'Snacks are on me tonight'},
          ),
        ),
      );
      expect(sent.isMine, isTrue);
      expect(sent.statusLabel, '✓ Sent');
      final list = await messages('c-s1');
      expect(list.last.id, sent.id);
      expect(list.last.text, 'Snacks are on me tonight');
      final first = (await chats()).first;
      expect(first.id, 'c-s1');
      expect(first.preview, 'You: Snacks are on me tonight');
      expect(first.unreadCount, 0);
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
        api.post('/chats/c-s1/messages', body: {'attachments': items(11)}),
        apiError(422, 'You can send up to 10 items at once'),
      );
      expect(tooManyAttachmentsMessage, 'You can send up to 10 items at once');
      final album = ChatMessage.fromJson(
        asJson(
          await api.post(
            '/chats/c-s1/messages',
            body: {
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
      final room = ChatRoom.fromJson(
        asJson(await api.get('/chats/for-session/s5')),
      );
      expect(room.id, 'c-s5');
      expect(room.isArchived, isTrue);
      expect(room.subtitle, 'Thu 20 Nov · archived');
      await expectLater(
        api.post('/chats/c-s5/messages', body: {'content': 'Hello?'}),
        apiError(409),
      );
      final list = await messages('c-s5');
      expect(list.last.text, 'Kevin rescheduled the session to Fri 21 Nov');
      expect(chatDayLabel(list.first.sentAt), 'Wed 19 Nov');
    });

    test("accepting Andre's request moves it to the normal list", () async {
      final before = await requests();
      expect(before.map((c) => c.id).toList(), ['c-dm-andre', 'c-dm-lina']);
      final andre = before.first;
      expect(andre.isRequest, isTrue);
      expect(andre.subtitle, 'Not friends · message request');
      expect(andre.request?.sender.firstName, 'Andre');
      expect(andre.request?.attendedText, 'Attended 12 of 13');
      expect(andre.request?.message, 'Hi! Is Board Game Night still open?');
      expect(andre.request?.context, 'Requested Board Game Night');
      expect(chatAgoLabel(andre.lastMessageAt!), '2h');
      expect(before.last.request?.context, 'Hosts Padel for Beginners');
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
      expect((await requests()).map((c) => c.id).toList(), ['c-dm-lina']);
      expect((await chats()).map((c) => c.id), contains('c-dm-andre'));
    });

    test('unsend, undo, direct chats and groups', () async {
      await api.delete('/chats/c-dm-raka/messages/m-dm-raka-2');
      expect(
        (await chats()).firstWhere((c) => c.id == 'c-dm-raka').preview,
        'Bibs are provided on Sunday, just bring your shoes.',
      );
      await expectLater(
        api.delete('/chats/c-dm-raka/messages/m-dm-raka-1'),
        apiError(403),
      );
      await api.patch(
        '/chats/c-dm-raka/messages/m-dm-raka-2',
        body: {'unsent_at': null},
      );
      expect((await messages('c-dm-raka')).length, 2);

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
              'member_ids': ['u-raka', 'u-tika'],
            },
          ),
        ),
      );
      expect(group.title, 'Padel Squad');
      expect(group.subtitle, '3 members');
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
        container.listen(unreadChatsCountProvider, (_, _) {}),
      ];
      addTearDown(() {
        for (final s in subs) {
          s.close();
        }
      });
      expect(await container.read(unreadChatsCountProvider.future), 5);
      final actions = container.read(chatActionsProvider);
      await actions.markRead('c-dm-tika');
      final tika = (await container.read(chatsProvider.future))
          .firstWhere((c) => c.id == 'c-dm-tika');
      expect(tika.unreadCount, 0);
      expect(await container.read(unreadChatsCountProvider.future), 4);

      final sent = await actions.send('c-dm-tika', 'Yes, see you there!');
      final after = await container.read(
        chatMessagesProvider('c-dm-tika').future,
      );
      expect(after.last.id, sent.id);
      await actions.unsend('c-dm-tika', sent.id);
      expect(
        (await container.read(chatMessagesProvider('c-dm-tika').future))
            .map((m) => m.id),
        isNot(contains(sent.id)),
      );
      await actions.undoUnsend('c-dm-tika', sent.id);
      expect(
        (await container.read(chatMessagesProvider('c-dm-tika').future))
            .last
            .id,
        sent.id,
      );

      expect(await container.read(sessionChatIdProvider('s1').future), 'c-s1');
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

    Future<NotificationsTab> tab(String name) async =>
        NotificationsTab.fromJson(
          asJson(await api.get('/notifications', query: {'tab': name})),
        );

    Future<UserProfile> profile(String id) async =>
        UserProfile.fromJson(asJson(await api.get('/users/$id')));

    Future<List<FriendRequest>> requests() async =>
        asJsonList(await api.get('/friends', query: const {'requests': 'true'}))
            .map(FriendRequest.fromJson)
            .toList();

    Future<List<BlockedUser>> blocked() async =>
        asJsonList(await api.get('/blocks')).map(BlockedUser.fromJson).toList();

    test('sessions tab: needs your action and earlier', () async {
      final sessions = await tab('sessions');
      expect(sessions.needsAction.map((a) => a.session.name).toList(), [
        'Car Meetup',
        'Padel for Beginners',
        'Morning Run 5K',
      ]);
      final car = sessions.needsAction.first;
      expect(car.isUnderMinimum, isTrue);
      expect(car.message, 'Only 2 of the 4 needed have joined.');
      expect(notificationAgoLabel(car.sentAt), '5h ago');
      expect(cardWhenLabel(car.session.startTime), '15 Nov, 14:00');
      expect(car.note, isNull);

      final padel = sessions.needsAction[1];
      expect(padel.isInvitation, isTrue);
      expect(padel.invitationId, 'inv-s10-invited');
      expect(padel.message, 'Lina rescheduled it from Thu 13 Nov.');
      expect(notificationAgoLabel(padel.sentAt), '1d ago');
      expect(
        padel.note,
        'Invitation valid until Sun 16 Nov, 16:00 or until full',
      );

      final run = sessions.needsAction.last;
      expect(run.invitationId, 'inv-s4');
      expect(run.message, 'Tika invited you and your friend Dimas is going.');
      expect(notificationAgoLabel(run.sentAt), '12m ago');
      expect(
        run.note,
        'Invitation valid until Sun 16 Nov, 05:00 or until full',
      );
      expect(run.isRead, isFalse);

      expect(sessions.newItems, isEmpty);
      expect(sessions.earlier.map((n) => n.title).toList(), [
        'Badminton Doubles',
        'Board Game Night',
        'Car Meetup',
        'Badminton Doubles',
        'Badminton Doubles',
        'Movie Night',
        'Futsal 5v5',
      ]);
      expect(sessions.earlier.map((n) => n.content).toList(), [
        'Starts Sat 15 Nov, 19:00 at GOR Bintaro.',
        'Starts Fri 14 Nov, 19:00 at Kopi Ruang.',
        'Only 2 of the 4 needed have joined before the 14:00 deadline.',
        'Now Rp62.5k per person because a participant left.',
        'Your request to join was approved.',
        "Cancelled because it didn't reach the minimum.",
        'The host updated the description.',
      ]);
      expect(
        sessions.earlier.map((n) => notificationAgoLabel(n.sentAt)).toList(),
        ['now', '1h ago', '8h ago', '1d ago', '2d ago', '2d ago', '2d ago'],
      );
      expect(sessions.earlier[5].session?.startTime, isNotNull);
      expect(shortDateLabel(sessions.earlier[5].session!.startTime), '12 Nov');
      expect(sessions.unreadByTab, {'sessions': 1, 'friends': 1, 'system': 1});
      expect(sessions.unreadTotal, 3);
      expect(Me.fromJson(asJson(await api.get('/me'))).unreadNotifications, 3);
    });

    test('friends and system tabs: new and earlier', () async {
      final friends = await tab('friends');
      expect(friends.needsAction, isEmpty);
      final nadia = friends.newItems.single;
      expect(nadia.title, 'Nadia');
      expect(nadia.actor?.id, 'u-nadia');
      expect(nadia.content, 'Sent you a friend request.');
      expect(nadia.detail, 'Met at Board Game Night · 1 mutual friend');
      expect(nadia.friendRequestId, 'f-5');
      expect(notificationAgoLabel(nadia.sentAt), '12m ago');
      expect(
        friends.earlier
            .map((n) => '${n.title} ${notificationAgoLabel(n.sentAt)}')
            .toList(),
        ['Kevin 3d ago', 'Sari 1w ago'],
      );
      expect(friends.earlier.map((n) => n.content).toSet(), {
        'Accepted your friend request.',
      });

      final system = await tab('system');
      expect(system.newItems.map((n) => n.title).toList(), ['Report reviewed']);
      expect(
        system.newItems.single.content,
        "We've taken action on the host you reported.",
      );
      expect(notificationAgoLabel(system.newItems.single.sentAt), '1d ago');
      expect(
        system.earlier
            .map((n) => '${n.title} · ${notificationAgoLabel(n.sentAt)}')
            .toList(),
        [
          'Password changed · 3d ago',
          'Message request removed · 5d ago',
          'Terms & privacy policy updated · 1w ago',
        ],
      );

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
        apiError(422),
      );
    });

    test('declining an invitation removes its action card', () async {
      await api.patch('/invitations/inv-s4', body: {'status': 'declined'});
      expect(
        (await tab('sessions')).needsAction.map((a) => a.session.id).toList(),
        ['s17', 's10-invited'],
      );
      await api.patch('/invitations/inv-s4', body: {'status': 'pending'});
      expect((await tab('sessions')).needsAction.length, 3);
      await api.post(
        '/sessions/s17/cancel',
        body: {'reason': 'Not enough people'},
      );
      expect(
        (await tab('sessions')).needsAction.map((a) => a.session.id).toList(),
        ['s10-invited', 's4'],
      );
    });

    test("accepting Nadia's request makes her a friend", () async {
      final before = await requests();
      expect(before.map((r) => r.user.name).toList(), ['Nadia']);
      expect(before.single.subtitle, 'Met at Board Game Night · 1 mutual');
      expect(
        (await profile('u-nadia')).friendshipStatus,
        FriendshipStatus.requestedMe,
      );

      await api.patch(
        '/friends/${before.single.id}',
        body: {'status': 'accepted'},
      );
      final nadia = await profile('u-nadia');
      expect(nadia.isFriend, isTrue);
      expect(nadia.user.isFriend, isTrue);
      expect(await requests(), isEmpty);
      final friends = asJsonList(await api.get('/friends'))
          .map(FriendEntry.fromJson)
          .toList();
      expect(friends.last.user.name, 'Nadia');
      expect(Me.fromJson(asJson(await api.get('/me'))).friendsCount, 39);
      expect((await tab('friends')).newItems.single.friendRequestId, isNull);
    });

    test('other profiles: stats, interests, hosting and friendship', () async {
      final raka = await profile('u-raka');
      expect(raka.name, 'Raka Pratama');
      expect(raka.handleLine, '@raka · 2 mutual friends');
      expect(raka.attendedLabel, '18 of 18');
      expect(raka.user.hostedCount, 6);
      expect(raka.friendsCount, 21);
      expect(raka.isFriend, isTrue);
      expect(raka.interests.map((c) => c.name).toList(), ['Sports', 'Games']);
      expect(raka.hostingSoon.map((s) => s.name), contains('Futsal 5v5'));
      expect(raka.friendshipId, 'f-1');

      final lina = await profile('u-lina');
      expect(lina.handleLine, '@lina · 1 mutual friend');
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
      expect(dita.friendshipStatus, FriendshipStatus.none);

      final me = await profile('u-alvin');
      expect(me.isMe, isTrue);
      expect(me.friendsCount, 38);
      expect(me.attendedLabel, '24 of 24');
      expect(me.hostingSoon.map((s) => s.name).toList(), [
        'Board Game Night',
        'Car Meetup',
        'Coffee Cupping',
      ]);
      expect(dayLabel(me.hostingSoon[1].startTime), 'Sat 15 Nov');
      expect(Me.fromJson(asJson(await api.get('/me'))).friendsCount, 38);

      await expectLater(api.get('/users/u-nobody'), apiError(404));
    });

    test('friends list, suggestions and search', () async {
      final friends = asJsonList(await api.get('/friends'))
          .map(FriendEntry.fromJson)
          .toList();
      expect(friends.map((f) => f.user.firstName).toList(), [
        'Raka',
        'Tika',
        'Dimas',
        'Bima',
        'Sari',
        'Kevin',
      ]);
      expect(friends.map((f) => f.nextSessionLabel).toList(), [
        'Hosting Futsal 5v5 · Sun',
        'Hosting Morning Run 5K · Sun',
        'Going to Badminton Doubles · Sat',
        'Hosting Sunmori to Puncak · Sun',
        'Going to Coffee Cupping · 22 Nov',
        'Hosting Karaoke Night · Thu',
      ]);

      final suggestions = asJsonList(await api.get('/users/suggestions'))
          .map(UserListEntry.fromJson)
          .toList();
      expect(suggestions.map((s) => s.user.username).toList(), [
        'andre.padel',
        'dita.w',
        'lina',
      ]);
      expect(suggestions.map((s) => s.subtitle).toList(), [
        'Joined your Coffee Cupping · 2 mutual',
        'Joined your Coffee Cupping',
        'Hosts Padel for Beginners · 1 mutual',
      ]);
      expect(suggestions.map((s) => s.isRequestedByMe).toList(), [
        false,
        false,
        true,
      ]);

      Future<List<UserListEntry>> search(String q) async =>
          asJsonList(await api.get('/users', query: {'q': q}))
              .map(UserListEntry.fromJson)
              .toList();
      expect((await search('raka')).single.subtitle, '@raka · 2 mutual');
      expect((await search('@andre')).single.user.name, 'Andre Putra');
      expect(await search('rizky'), isEmpty);
      expect(await search('  '), isEmpty);

      await api.post('/friends', body: {'user_id': 'u-andre'});
      expect(
        (await profile('u-andre')).friendshipStatus,
        FriendshipStatus.requestedByMe,
      );
      await api.delete('/friends/u-andre');
      expect(
        (await profile('u-andre')).friendshipStatus,
        FriendshipStatus.none,
      );
    });

    test(
      'PATCH /me with a taken username fails with the exact message',
      () async {
        await expectLater(
          api.patch('/me', body: {'username': 'raka'}),
          apiError(422, 'This username is taken. Try another one.'),
        );
        expect(usernameTakenError, 'This username is taken. Try another one.');
        final me = Me.fromJson(
          asJson(
            await api.patch(
              '/me',
              body: {
                'name': 'Alvin W',
                'username': '@Alvin.W',
                'home_area_id': 2,
                'theme': 'dark',
                'message_permission': 'friends',
                'photo_path': 'assets/images/sessions/board-game-night.jpg',
              },
            ),
          ),
        );
        expect(me.name, 'Alvin W');
        expect(me.username, 'alvin.w');
        expect(me.homeArea?.name, 'Kebayoran Baru');
        expect(me.theme, 'dark');
        expect(me.messagePermission, 'friends');
        expect(me.photoPath, 'assets/images/sessions/board-game-night.jpg');
        final removed = Me.fromJson(
          asJson(await api.patch('/me', body: {'photo_path': null})),
        );
        expect(removed.photoPath, isNull);
        await expectLater(
          api.patch('/me', body: {'text_size': 'huge'}),
          apiError(422),
        );
      },
    );

    test('password, account and notification settings', () async {
      await expectLater(
        api.post('/me/password', body: {'current': 'short', 'new': 'abc12345'}),
        apiError(422, "That's not your current password"),
      );
      await expectLater(
        api.post(
          '/me/password',
          body: {'current': 'oldpass123', 'new': 'abcdefgh'},
        ),
        apiError(
          422,
          'Too short: use at least 8 characters, with a letter and a number.',
        ),
      );
      expect(
        asJson(
          await api.post(
            '/me/password',
            body: {'current': 'oldpass123', 'new': 'newpass123'},
          ),
        )['ok'],
        isTrue,
      );
      expect(asJson(await api.delete('/me'))['ok'], isTrue);

      final settings = asJsonList(await api.get('/me/notification-settings'))
          .map(NotificationSetting.fromJson)
          .toList();
      expect(settings.length, 5);
      expect(settings.where((s) => !s.isEnabled), isEmpty);
      final updated = asJsonList(
        await api.put(
          '/me/notification-settings',
          body: {
            'settings': [
              const NotificationSetting(
                type: 'messages',
                isEnabled: false,
              ).toJson(),
            ],
          },
        ),
      ).map(NotificationSetting.fromJson).toList();
      expect(isNotificationEnabled(updated, 'messages'), isFalse);
      expect(isNotificationEnabled(updated, 'reminders'), isTrue);
    });

    test('blocked users, unblock and undo', () async {
      final list = await blocked();
      expect(list.map((b) => b.user.name).toList(), ['Rizky', 'dian_88']);
      expect(list.map((b) => b.blockedOnText).toList(), [
        'Blocked on 2 Nov',
        'Blocked on 19 Oct',
      ]);
      final removed = BlockedUser.fromJson(
        asJson(await api.delete('/blocks/u-f09')),
      );
      expect((await blocked()).map((b) => b.user.name).toList(), ['dian_88']);
      await api.post(
        '/blocks',
        body: {'user_id': 'u-f09', 'created_at': timeToJson(removed.createdAt)},
      );
      expect((await blocked()).first.blockedOnText, 'Blocked on 2 Nov');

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
            'reason': 'Spam or scam',
            'session_id': 's2',
            'user_id': 'u-yoga',
          },
        ),
        apiError(422, reportTargetError),
      );
      await expectLater(
        api.post('/reports', body: {'reason': 'Spam or scam'}),
        apiError(422, reportTargetError),
      );
      await api.post(
        '/reports',
        body: {
          'reason': 'Harassment or unsafe behaviour',
          'details': 'Rude in the chat.',
          'user_id': 'u-andre',
          'also_block': true,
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
          'reason': 'Spam or advertising',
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

    test('SocialActions: decline, undo and accept refresh the lists', () async {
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
      final removed = await actions.declineOrRemoveFriend('u-nadia');
      expect(await container.read(friendRequestsProvider.future), isEmpty);
      await actions.restoreFriendship(removed);
      expect(
        (await container.read(friendRequestsProvider.future)).single.id,
        'f-5',
      );
      await actions.acceptFriend('f-5');
      expect(
        (await container.read(friendsListProvider.future)).last.user.name,
        'Nadia',
      );
      await container
          .read(notificationActionsProvider)
          .markRead('n-report-reviewed');
      expect(await container.read(unreadNotificationsCountProvider.future), 2);
    });

    test('text size large gives 1.15', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(textScaleProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(meProvider.future);
      expect(container.read(textScaleProvider), 1.0);
      await container.read(settingsActionsProvider).setTextSize('large');
      expect(container.read(textScaleProvider), 1.15);
      expect((await container.read(meProvider.future)).textSize, 'large');
      expect(textScaleFor('small'), 0.9);
      expect(textScaleFor('extra_large'), 1.3);
      expect(textSizeLabel('extra_large'), 'Extra large');
    });
  });
}
