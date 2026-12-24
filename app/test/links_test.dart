import 'package:flutter_test/flutter_test.dart';
import 'package:tikum/core/format.dart';
import 'package:tikum/core/links.dart';

/// The addresses [findLinks] sees in [text], as typed.
List<String> _found(String text) => [
  for (final link in findLinks(text)) text.substring(link.start, link.end),
];

void main() {
  group('findLinks', () {
    test('finds http, https and www addresses', () {
      expect(
        _found(
          'a https://tikum.app/s/s11 b http://example.com/x c www.kopi.id',
        ),
        ['https://tikum.app/s/s11', 'http://example.com/x', 'www.kopi.id'],
      );
    });

    test('a www address opens over https', () {
      expect(
        findLinks('www.kopi.id/menu').single.uri.toString(),
        'https://www.kopi.id/menu',
      );
    });

    test('leaves out the punctuation after an address', () {
      expect(_found('See https://tikum.app/s/s11.'), [
        'https://tikum.app/s/s11',
      ]);
      expect(_found('Menu (www.kopi.id/menu)!'), ['www.kopi.id/menu']);
      expect(_found('"https://example.com/a?b=1",'), [
        'https://example.com/a?b=1',
      ]);
    });

    test('keeps a bracket the address opened', () {
      expect(_found('https://en.wikipedia.org/wiki/Padel_(sport) is fun'), [
        'https://en.wikipedia.org/wiki/Padel_(sport)',
      ]);
    });

    test('skips emails, words and empty addresses', () {
      expect(_found('mail me at hi@www.kopi.id'), isEmpty);
      expect(_found('notawww.kopi.id'), isEmpty);
      expect(_found('https:// and www. alone'), isEmpty);
      expect(_found('Hello, see you at 7!'), isEmpty);
    });
  });

  group('inviteLinkSessionId', () {
    // Sample mode (no API_URL): invite links are on https://tikum.app.
    test('reads the session id of an invite link', () {
      expect(inviteLinkSessionId(Uri.parse('https://tikum.app/s/s11')), 's11');
      expect(inviteLinkSessionId(Uri.parse('https://TIKUM.app/s/s11/')), 's11');
    });

    test('is null for any other address', () {
      for (final other in [
        'https://example.com/s/s11',
        'https://tikum.app:8443/s/s11',
        'http://tikum.app/s/s11',
        'https://tikum.app/session/s11',
        'https://tikum.app/s/s11/chat',
        'https://tikum.app/s/',
      ]) {
        expect(inviteLinkSessionId(Uri.parse(other)), isNull, reason: other);
      }
    });
  });

  test('a profile link and an invite link are told apart', () {
    final profile = Uri.parse(profileLink('u-raka'));
    expect(profileLinkUserId(profile), 'u-raka');
    expect(inviteLinkSessionId(profile), isNull);
    expect(profileLinkUserId(Uri.parse('https://tikum.app/s/s11')), isNull);
  });
}
