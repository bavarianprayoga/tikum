import 'dart:async' show Completer;

import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/api/sample_backend.dart';
import 'package:tikum/core/api/tikum_api.dart' show ApiTransport;
import 'package:tikum/core/models/models.dart' show Json, asJson, asJsonList;
import 'package:tikum/core/providers.dart';
import 'package:tikum/core/widgets/skeleton.dart' show BrowseLoading;
import 'package:tikum/core/widgets/ticket.dart'
    show TikumSessionCard, TikumSessionListRow;
import 'package:tikum/features/discover/browse_session_card.dart'
    show sessionHeroTag;

import 'test_app.dart';

/// Answers from the sample backend, with the answers of the paths in [edits]
/// changed.
class _Edited implements ApiTransport {
  _Edited(this._backend, this.edits);

  final SampleBackend _backend;
  final Map<String, Json Function(Json answer)> edits;

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final answer = await _backend.handle(
      method,
      path,
      query: query,
      body: body,
    );
    final edit = edits[path];
    return edit == null ? answer : edit(asJson(answer));
  }
}

/// Answers from the sample backend; the tickets wait for [tickets].
class _LateTickets implements ApiTransport {
  _LateTickets(this._backend);

  final SampleBackend _backend;
  final tickets = Completer<void>();

  @override
  Future<Object?> request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    if (path == '/me/sessions') await tickets.future;
    return _backend.handle(method, path, query: query, body: body);
  }
}

/// A page of a list without anything in it.
Json noItems(Json page) => {...page, 'items': <Object?>[]};

Future<void> pumpEdited(
  WidgetTester tester,
  Map<String, Json Function(Json answer)> edits,
) {
  final backend = fileBackedBackend();
  return pumpTikumApp(
    tester,
    api: TikumApi(backend: backend, live: _Edited(backend, edits)),
  );
}

/// The names under Your tickets, from the top.
List<String> tickets(WidgetTester tester) => [
  for (final row in tester.widgetList<TikumSessionListRow>(
    find.byType(TikumSessionListRow),
  ))
    if (row.heroTag!.startsWith(sessionHeroTag('home-tickets', ''))) row.title,
];

void main() {
  testWidgets('Home leads with my next tickets and the categories', (
    tester,
  ) async {
    await pumpTikumApp(tester);

    expect(find.text('Your tickets'), findsOneWidget);
    expect(find.text('Browse categories'), findsOneWidget);
    // Board Game Night is on now, and in GET /me/sessions as well.
    expect(tickets(tester), ['Board Game Night', 'Car Meetup']);
    // Tomorrow's, by its date.
    final next = find.widgetWithText(TikumSessionListRow, 'Car Meetup');
    expect(tester.widget<TikumSessionListRow>(next).untilLabel, 'Sat 15 Nov');
  });

  // GET /me/sessions leaves out a session that began before midnight. Home
  // said "No tickets yet" under it.
  testWidgets('the session on now is a ticket like the others', (tester) async {
    await pumpEdited(tester, {'/me/sessions': noItems});
    expect(tickets(tester), ['Board Game Night']);
    expect(find.text('Ongoing'), findsOneWidget);
    expect(find.text('Find sessions'), findsNothing);
  });

  // It looked like a session I'm in, so I could go without being accepted.
  testWidgets('a request the host has not answered is marked', (tester) async {
    await pumpEdited(tester, {
      '/me/sessions': (page) => {
        ...page,
        'items': [
          for (final s in asJsonList(page['items']))
            if (s['name'] == 'Car Meetup')
              {...s, 'is_host': false, 'my_participation_status': 'pending'}
            else
              s,
        ],
      },
    });
    expect(tickets(tester), ['Board Game Night', 'Car Meetup']);
    expect(find.text('REQUESTED'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(TikumSessionListRow, 'Car Meetup'),
        matching: find.text('REQUESTED'),
      ),
      findsOneWidget,
    );
  });

  // On one line with the venue, a long venue name cut the area off.
  testWidgets('a card names the area under the venue, with the distance', (
    tester,
  ) async {
    await pumpEdited(tester, {
      '/home': (home) => {
        ...home,
        'sections': [
          for (final section in asJsonList(home['sections']))
            {
              ...section,
              'items': [
                for (final (i, s) in asJsonList(section['items']).indexed)
                  {
                    ...s,
                    'place_name': 'Lapangan Basket Sektor 9 Bintaro Jaya',
                    'area': {...asJson(s['area']), 'district': 'Pondok Aren'},
                    'distance_km': i == 0 ? 3.2 : null,
                  },
              ],
            },
        ],
      },
    });
    tester.view.physicalSize = const Size(1236, 6000);
    await tester.pumpAndSettle();
    final cards = find.byType(TikumSessionCard);
    for (final (i, distance) in [findsOneWidget, findsNothing].indexed) {
      Finder inCard(String text) =>
          find.descendant(of: cards.at(i), matching: find.text(text));
      expect(inCard('Pondok Aren'), findsOneWidget);
      expect(inCard(', 3.2 km'), distance);
    }
  });

  // The device copy can be from before it ended.
  testWidgets('a session that has ended is not the one on now', (tester) async {
    await pumpEdited(tester, {
      '/home': (home) => {
        ...home,
        'happening_now': {
          ...asJson(home['happening_now']),
          'start_time': '2025-11-14T08:00:00Z',
          'end_time': '2025-11-14T10:00:00Z',
        },
      },
      '/me/sessions': noItems,
    });
    expect(tickets(tester), isEmpty);
    expect(find.text('Find sessions'), findsOneWidget);
  });

  testWidgets('a new account gets one card for each thing it has none of', (
    tester,
  ) async {
    await pumpEdited(tester, {
      '/me': (me) => {...me, 'interests': <Object?>[], 'friends_count': 0},
      '/me/sessions': noItems,
      '/home': (home) => {
        ...home,
        'happening_now': null,
        'sections': [
          for (final s in asJsonList(home['sections']))
            if (s['key'] == 'popular_nearby') s,
        ],
      },
    });
    // The whole page.
    tester.view.physicalSize = const Size(1236, 6000);
    await tester.pumpAndSettle();
    for (final (title, button) in [
      ('Your tickets', 'Find sessions'),
      ('Recommended for you', 'Choose interests'),
      ("Friends' sessions", 'Find friends'),
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
      expect(find.text(button), findsOneWidget, reason: button);
    }
    expect(find.text('Popular sessions'), findsOneWidget);
  });

  group('Home waits for my tickets', () {
    /// Home with everything but the tickets loaded.
    Future<_LateTickets> pumpLate(WidgetTester tester) async {
      final backend = fileBackedBackend();
      final late = _LateTickets(backend);
      addTearDown(() {
        if (!late.tickets.isCompleted) late.tickets.complete();
      });
      await pumpTikumApp(
        tester,
        api: TikumApi(backend: backend, live: late),
        settle: false,
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      return late;
    }

    testWidgets('so they never push the page down', (tester) async {
      final late = await pumpLate(tester);
      expect(find.byType(BrowseLoading), findsOneWidget);
      expect(find.text('Browse categories'), findsNothing);

      late.tickets.complete();
      await tester.pumpAndSettle();
      expect(find.text('Your tickets'), findsOneWidget);
      expect(find.byType(BrowseLoading), findsNothing);
    });

    testWidgets('but not for long', (tester) async {
      await pumpLate(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Browse categories'), findsOneWidget);
      // The session on now comes with the feed.
      expect(tickets(tester), ['Board Game Night']);
    });

    testWidgets('and shows without them when they fail', (tester) async {
      final late = await pumpLate(tester);
      late.tickets.completeError(const TikumApiException(404, 'Gone'));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Browse categories'), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });
}
