import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show ReplyText;
import 'package:is_whatsapp_module/is_whatsapp_module.dart';
import 'package:test/test.dart';

void main() {
  test('is blank exactly when a reply text is', () {
    const samples = [
      ' ', '\n', ' ', '\u0085', '᠎', '​', '‍', //
      '‏', ' ', '　', '﻿', '\u{E0067}', 'a', 'ㅤ',
    ];
    for (final s in samples) {
      expect(
        WhatsAppText.parse(s) == null,
        ReplyText.parse(s) == null,
        reason: 'U+${s.runes.first.toRadixString(16)}',
      );
    }
  });

  test('never cuts away what format characters hold together', () {
    // A subdivision flag is a black flag, tag characters and a cancel tag;
    // a family is people joined by ZWJs; U+200F sets the direction.
    const flag =
        '\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}';
    const family = '\u{1F468}‍\u{1F469}‍\u{1F467}';
    expect(WhatsAppText.split('hello $flag').single.value, 'hello $flag');
    expect(WhatsAppText.split(flag).single.value, flag);
    expect(WhatsAppText.split('‏42 $family').single.value, '‏42 $family');
    final long = '${'x' * 3000}$family${'y' * 2000}';
    expect(WhatsAppText.split(long).first.value, contains(family));
  });

  test('a piece of only format characters is still blank and left out', () {
    final pieces = WhatsAppText.split('${'x' * 4096}${'​' * 5}');
    expect(pieces.single.value, 'x' * 4096);
  });
}
