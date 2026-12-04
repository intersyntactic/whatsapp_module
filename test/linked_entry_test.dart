import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_whatsapp_module/is_whatsapp_module.dart';
import 'package:test/test.dart';

WhatsAppJid _jid(String s) => WhatsAppJid.parse(s)!;
LinkedMessageId _id(String s) => LinkedMessageId.parse(s)!;

/// [entry] written as text and read back, as a relay and its reader do.
LinkedEntry _roundTrip(LinkedEntry entry) =>
    LinkedEntry.fromJson(JsonObject.decode(jsonEncode(entry.toJson())));

void main() {
  final sender = LinkedSender.of(
    lid: _jid('123456789012345@lid'),
    phoneNumber: _jid('61400000001@s.whatsapp.net'),
  )!;
  final sentAt = DateTime.utc(2026, 11, 28, 3, 41, 7);
  final groupChat = LinkedChat.parse('120363000000000001@g.us')!;
  final reply = LinkedMessage(
    chat: LinkedChat.parse('123456789012345@lid')!,
    id: _id('3EB0REPLY'),
    sender: sender,
    sentAt: sentAt,
    fromThisAccount: false,
    content: const LinkedText('agreed'),
    mentionsThisAccount: false,
    replyTo: LinkedReply(
      id: _id('3EB0C127D4A5B2F1A8E9'),
      author: LinkedSender.of(lid: _jid('987654321098765@lid'))!,
      fromThisAccount: true,
      preview: 'shall we?',
    ),
  );

  final message = LinkedMessage(
    chat: groupChat,
    id: _id('3EB0C127D4A5B2F1A8E9'),
    sender: sender,
    sentAt: sentAt,
    fromThisAccount: false,
    content: const LinkedText('hello'),
    mentionsThisAccount: true,
  );
  final poll = LinkedMessage(
    chat: groupChat,
    id: _id('3EB0POLL'),
    sender: sender,
    sentAt: sentAt,
    fromThisAccount: true,
    content: const LinkedPoll(
      question: 'Lunch?',
      options: ['Pho', 'Ramen'],
      selectableCount: 1,
    ),
    mentionsThisAccount: false,
  );
  final vote = LinkedPollVote(
    chat: groupChat,
    id: _id('3EB0VOTE'),
    sender: LinkedSender.of(lid: _jid('123456789012345@lid'))!,
    sentAt: sentAt,
    fromThisAccount: false,
    poll: _id('3EB0POLL'),
    selected: const ['Ramen'],
  );

  group('round trips', () {
    for (final (name, entry) in [
      ('text', message),
      ('poll', poll),
      ('vote', vote),
      ('reply in a direct message', reply),
    ]) {
      test(name, () {
        final back = _roundTrip(entry);
        expect(back.toJson(), entry.toJson());
        expect(back, isA<KnownLinkedEntry>());
        if (back case final KnownLinkedEntry known) {
          expect(known.key, entry.key);
        }
      });
    }
  });

  test('the wire form is fixed', () {
    expect(
      jsonEncode(message.toJson()),
      jsonEncode({
        'kind': 'message',
        'chat': '120363000000000001@g.us',
        'id': '3EB0C127D4A5B2F1A8E9',
        'sender': {
          'lid': '123456789012345@lid',
          'phoneNumber': '61400000001@s.whatsapp.net',
        },
        'sentAt': '2026-11-28T03:41:07.000Z',
        'fromThisAccount': false,
        'content': {'kind': 'text', 'text': 'hello'},
        'mentionsThisAccount': true,
      }),
    );
  });

  test('a vote is kind poll-vote, and a reply carries what it quotes', () {
    expect(vote.toJson().string('kind'), 'poll-vote');
    expect(reply.toJson().object('replyTo'), {
      'id': '3EB0C127D4A5B2F1A8E9',
      'author': {'lid': '987654321098765@lid'},
      'fromThisAccount': true,
      'preview': 'shall we?',
    });
  });

  test('a message says whether it is addressed to this account', () {
    final back = _roundTrip(message) as LinkedMessage;
    expect(back.mentionsThisAccount, isTrue);
    final quoted = (_roundTrip(reply) as LinkedMessage).replyTo;
    expect(quoted?.fromThisAccount, isTrue);
  });

  test('a direct message\'s chat is a LID, never a phone number', () {
    expect(LinkedChat.parse('123456789012345@lid')?.isGroup, isFalse);
    expect(LinkedChat.parse('120363000000000001@g.us')?.isGroup, isTrue);
    expect(LinkedChat.parse('61400000001@s.whatsapp.net'), isNull);
  });

  test('a local sentAt is written as UTC', () {
    final local = LinkedMessage(
      chat: groupChat,
      id: _id('A'),
      sender: sender,
      sentAt: sentAt.toLocal(),
      fromThisAccount: false,
      content: const LinkedText('x'),
      mentionsThisAccount: false,
    );
    expect(local.toJson().string('sentAt'), '2026-11-28T03:41:07.000Z');
  });

  group('unknown kinds are kept whole', () {
    test('an entry', () {
      final json = JsonObject.of({'kind': 'reaction', 'emoji': '👍'});
      final entry = LinkedEntry.fromJson(json);
      expect(entry, isA<UnknownLinkedEntry>());
      expect((entry as UnknownLinkedEntry).kind, 'reaction');
      expect(entry.toJson(), json);
    });

    test('content', () {
      final json = message.toJson().withFields({
        'content': {'kind': 'sticker', 'size': 3},
      });
      final entry = LinkedEntry.fromJson(json) as LinkedMessage;
      expect(entry.content, isA<UnknownLinkedContent>());
      expect(entry.toJson(), json);
    });
  });

  group('a known kind is read strictly', () {
    final good = message.toJson();
    for (final (name, json) in [
      ('an extra field', good.withFields({'extra': 1})),
      ('a missing field', good.without(['chat'])),
      (
        'a device as the chat',
        good.withFields({'chat': '61400000001:4@s.whatsapp.net'}),
      ),
      (
        'a status broadcast as the chat',
        good.withFields({'chat': 'status@broadcast'}),
      ),
      (
        'a phone number as the chat',
        good.withFields({'chat': '61400000001@s.whatsapp.net'}),
      ),
      (
        'a reply with no author',
        good.withFields({
          'replyTo': {'id': '3EB0'},
        }),
      ),
      ('no mentionsThisAccount', good.without(['mentionsThisAccount'])),
      (
        'a mentionsThisAccount that is not a bool',
        good.withFields({'mentionsThisAccount': 'yes'}),
      ),
      (
        'a reply with no fromThisAccount',
        good.withFields({
          'replyTo': {
            'id': '3EB0',
            'author': {'lid': '987654321098765@lid'},
          },
        }),
      ),
      ('a local sentAt', good.withFields({'sentAt': '2026-11-28T03:41:07'})),
      ('an empty id', good.withFields({'id': ''})),
      (
        'a sender with neither',
        good.withFields({'sender': <String, Object?>{}}),
      ),
      (
        'a LID that is a phone number',
        good.withFields({
          'sender': {'lid': '61400000001@s.whatsapp.net'},
        }),
      ),
      (
        'an extra content field',
        good.withFields({
          'content': {'kind': 'text', 'text': 'x', 'bold': true},
        }),
      ),
    ]) {
      test('refuses $name', () {
        expect(() => LinkedEntry.fromJson(json), throwsFormatException);
      });
    }
  });

  group('WhatsAppJid', () {
    for (final good in [
      '61400000001@s.whatsapp.net',
      '123456789012345@lid',
      '120363000000000001@g.us',
      '61400000001-1597000000@g.us',
    ]) {
      test('reads $good', () => expect(WhatsAppJid.parse(good)?.value, good));
    }
    for (final bad in [
      '61400000001',
      '61400000001:4@s.whatsapp.net',
      '+61400000001@s.whatsapp.net',
      '@s.whatsapp.net',
      '123@hosted',
      '61400000001@g.us@g.us',
    ]) {
      test('refuses $bad', () => expect(WhatsAppJid.parse(bad), isNull));
    }
  });
}
