import 'package:is_whatsapp_module/is_whatsapp_module.dart';
import 'package:test/test.dart';

/// Every piece's code points, joined, in order.
String rejoined(List<WhatsAppText> pieces) => pieces.map((p) => p.value).join();

void main() {
  group('a cut with no gap to take lands between clusters', () {
    // A family is people joined by ZWJs; a subdivision flag is a black flag,
    // tag characters and a cancel tag; Thai puts a vowel mark after its
    // consonant. Each straddles code point 4,096 here.
    const family = '\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}';
    const flag =
        '\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}';
    const thaiWithVowel = '\u0E01\u0E35';
    for (final (name, cluster) in [
      ('a family emoji', family),
      ('a subdivision flag', flag),
      ('a Thai consonant and its vowel', thaiWithVowel),
    ]) {
      test(name, () {
        final pieces = WhatsAppText.split('${'x' * 4095}$cluster${'y' * 10}');
        expect(pieces.map((p) => p.value), ['x' * 4095, '$cluster${'y' * 10}']);
      });
    }

    test('in text that has no spaces at all', () {
      final thai = '\u0E01\u0E35' * 3000;
      // One leading letter puts code point 4,096 between a consonant and
      // its vowel, so a cut at the limit would split a pair.
      final pieces = WhatsAppText.split('x$thai');
      expect(pieces.map((p) => p.value.runes.length), [4095, 1906]);
      expect(rejoined(pieces), 'x$thai');
      expect(pieces.last.value.runes.first, 0x0E01);
    });
  });

  test('a gap is still taken over a cluster cut when one is past halfway', () {
    final pieces = WhatsAppText.split('${'x' * 3000} ${'y' * 2000}');
    expect(pieces.map((p) => p.value), ['x' * 3000, 'y' * 2000]);
  });

  test('a cluster longer than a message is cut between code points', () {
    final zalgo = 'e${'\u0301' * 5000}';
    final pieces = WhatsAppText.split(zalgo);
    expect(pieces.map((p) => p.value.runes.length), [4096, 905]);
    expect(rejoined(pieces), zalgo);
  });

  test('text around a cluster longer than a message keeps its own pieces', () {
    final zalgo = 'e${'\u0301' * 5000}';
    final pieces = WhatsAppText.split('before $zalgo after');
    expect(pieces.first.value, 'before');
    expect(pieces.last.value, 'after');
    expect(pieces.map((p) => p.value).skip(1).take(2).join(), zalgo);
  });
}
