import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show ReplyContent, ReplyText;
import 'package:is_whatsapp_module/is_whatsapp_module.dart';
import 'package:test/test.dart';

ReplyText _text(String s) => ReplyText.parse(s)!;

List<String> _draw(String text, {String? footer}) => const LinkedReplyContent()
    .draw(
      ReplyContent(
        text: _text(text),
        footer: footer == null ? null : _text(footer),
      ),
    )
    .map((p) => p.value)
    .toList();

void main() {
  const footer = '— 1.2k tokens';
  final long = List.filled(2000, 'word').join(' ');

  test('a short reply is one piece, the footer on it', () {
    expect(_draw('hello', footer: footer), ['hello\n\n$footer']);
    expect(_draw('hello'), ['hello']);
  });

  test('drawing the same content twice gives the same pieces', () {
    // The driver names each piece by the grant and its index, so a second
    // decision must draw exactly what the first did.
    final content = ReplyContent(text: _text(long), footer: _text(footer));
    const writer = LinkedReplyContent();
    expect(writer.draw(content), writer.draw(content));
  });

  test('every piece fits, and the footer joins the last', () {
    final pieces = _draw(long, footer: footer);
    expect(pieces.length, greaterThan(1));
    for (final p in pieces) {
      expect(p.runes.length, lessThanOrEqualTo(WhatsAppText.maxCharacters));
    }
    expect(pieces.last, endsWith('\n\n$footer'));
    expect(pieces.where((p) => p.contains(footer)), hasLength(1));
  });

  test(
    'a footer that does not fit on the last piece is a piece of its own',
    () {
      final full = 'x' * WhatsAppText.maxCharacters;
      expect(_draw(full, footer: footer), [full, footer]);
    },
  );

  test('fits by characters, as WhatsAppText counts, not UTF-16 units', () {
    // 4000 emoji are 8000 code units but 4000 characters, so the footer
    // still fits beside them. Which unit WhatsApp counts is unmeasured.
    final emoji = '🥦' * 4000;
    expect(_draw(emoji, footer: footer), ['$emoji\n\n$footer']);
  });

  test('a footer longer than one message is cut, never dropped', () {
    final hugeFooter = List.filled(1500, 'note').join(' ');
    final pieces = _draw('hello', footer: hugeFooter);
    expect(pieces.first, 'hello');
    expect(pieces.skip(1).join(' '), hugeFooter);
  });

  test('a piece of only format characters is left out', () {
    final text = '${'a' * WhatsAppText.maxCharacters}${'\u200B' * 10}';
    expect(_draw(text), ['a' * WhatsAppText.maxCharacters]);
  });

  test('a character Dart trims but ReplyText keeps is still sent', () {
    // U+0085 is whitespace to String.trim and text to ReplyText, so a cut
    // that trimmed with String.trim would draw no pieces at all.
    expect(_draw('\u0085'), ['\u0085']);
    expect(_draw('\u200B \u0085 \u200B', footer: footer), [
      '\u0085\n\n$footer',
    ]);
  });

  test('every piece of a mixed reply is reply text', () {
    final mixed =
        List.generate(
          3000,
          (i) => ['word', ' ', '\u200B', '\n', '🥦', '\u0085', '\u00A0'][i % 7],
        ).join() *
        3;
    final pieces = _draw(mixed, footer: footer);
    expect(pieces, isNotEmpty);
    for (final p in pieces) {
      expect(ReplyText.parse(p), isNotNull);
      expect(p.runes.length, lessThanOrEqualTo(WhatsAppText.maxCharacters));
    }
  });
}
