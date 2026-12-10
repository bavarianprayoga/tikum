/// Web addresses inside message text.
library;

/// One address in a text: the characters [start] to [end] and the [uri] to
/// open (`https://` added to a bare `www.` address).
class TextLink {
  const TextLink(this.start, this.end, this.uri);

  final int start, end;
  final Uri uri;
}

/// `http://`, `https://` or `www.` up to the next space, not inside a word
/// or an email address.
final _address = RegExp(
  r'''(?<![\w@./-])(?:https?://|www\.)[^\s<>"]+''',
  caseSensitive: false,
);

/// Punctuation that ends a sentence rather than the address.
const _trailing = '.,;:!?\'"]}>*_';

/// Every address in [text], in order. Punctuation after an address ("see
/// https://tikum.app/s/1.") isn't part of it, nor is a closing bracket it
/// didn't open ("(www.example.com)").
List<TextLink> findLinks(String text) {
  final links = <TextLink>[];
  for (final match in _address.allMatches(text)) {
    final start = match.start;
    var end = match.end;
    while (end > start) {
      final last = text[end - 1];
      if (last == ')') {
        final part = text.substring(start, end);
        if ('('.allMatches(part).length >= ')'.allMatches(part).length) break;
      } else if (!_trailing.contains(last)) {
        break;
      }
      end--;
    }
    final raw = text.substring(start, end);
    final uri = Uri.tryParse(
      raw.toLowerCase().startsWith('www.') ? 'https://$raw' : raw,
    );
    // "https://" alone, or "www." with nothing after it.
    if (uri == null || (!uri.host.contains('.') && uri.host != 'localhost')) {
      continue;
    }
    links.add(TextLink(start, end, uri));
  }
  return links;
}
