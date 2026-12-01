import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/format.dart';
import 'package:tikum/core/models/models.dart';
import 'package:tikum/core/providers.dart';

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
  });

  test('initialsOf matches the Figma avatars', () {
    expect(initialsOf('Alvin Wijaya'), 'AW');
    expect(initialsOf('Raka'), 'RK');
    expect(initialsOf('Lina'), 'LN');
    expect(initialsOf('Bima'), 'BM');
  });
}
