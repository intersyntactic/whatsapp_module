import 'dart:convert';
import 'dart:typed_data';

import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart';
import 'package:is_docking_station_api/is_docking_station_api.dart';
import 'package:is_relayed_event_vocabulary/is_relayed_event_vocabulary.dart';
import 'package:is_content_id/is_content_id.dart';
import 'package:is_whatsapp_module/is_whatsapp_module.dart';
import 'package:test/test.dart';

const translator = LinkedEventTranslator();

final groupChat = LinkedChat.parse('120363413351492772@g.us')!;
final personChat = LinkedChat.parse('111111111111111@lid')!;
final sonia = LinkedSender.of(
  lid: WhatsAppJid.parse('111111111111111@lid'),
  phoneNumber: WhatsAppJid.parse('61400000000@s.whatsapp.net'),
)!;
final theAgent = LinkedSender.of(
  lid: WhatsAppJid.parse('222222222222222@lid'),
)!;

LinkedMessage message({
  LinkedChat? chat,
  String id = '3EB0A',
  LinkedSender? sender,
  bool fromThisAccount = false,
  bool mentionsThisAccount = false,
  LinkedReply? replyTo,
  LinkedMessageContent content = const LinkedText('hello'),
}) => LinkedMessage(
  chat: chat ?? groupChat,
  id: LinkedMessageId.parse(id)!,
  sender: sender ?? sonia,
  sentAt: DateTime.utc(2026, 11, 29, 1),
  fromThisAccount: fromThisAccount,
  mentionsThisAccount: mentionsThisAccount,
  replyTo: replyTo,
  content: content,
);

LinkedReply replyTo({required bool toTheAgent, String id = '3EB0Q'}) =>
    LinkedReply(
      id: LinkedMessageId.parse(id)!,
      author: toTheAgent ? theAgent : sonia,
      fromThisAccount: toTheAgent,
      preview: 'the quoted text',
    );

/// [bytes] as the docking station hands them over.
StepTaken<Null> translate(List<int> bytes) {
  final (kind, entry) = encodeRelayedEvent(
    LinkedEventTranslator.whatsappLinked,
    at: DateTime.utc(2026, 11, 29),
    bytes: Uint8List.fromList(bytes),
  );
  final event = RelayedEvent.read(ObjectId.parse('0' * 64)!, kind, entry)!;
  return translator.step(translator.start, event);
}

StepTaken<Null> translateEntry(LinkedEntry e) =>
    translate(utf8.encode(jsonEncode(e.toJson())));

MessageSaid saidOf(StepTaken<Object?> step) => switch (step) {
  EventTranslated(event: final MessageSaid said) => said,
  _ => fail('not something said: $step'),
};

final nothingToAdmit = isA<EventTranslated<Object?>>().having(
  (s) => s.event,
  'event',
  isA<NothingToAdmit>(),
);

void main() {
  test('a text in a group is something said there, by its LID', () {
    final said = saidOf(translateEntry(message()));
    expect(
      said.addressInExternalSystem.value,
      'whatsapp-linked:120363413351492772@g.us',
    );
    expect(said.conversationKind, ConversationKind.groupChat);
    expect(said.node.author.value, 'whatsapp-linked:111111111111111@lid');
    expect(said.node.text, 'hello');
    expect(said.key.value, '3EB0A');
  });

  group('a reply goes back through the driver to the chat it answers', () {
    for (final (name, chat, address) in [
      ('group', groupChat, 'whatsapp-linked:120363413351492772@g.us'),
      ('person', personChat, 'whatsapp-linked:111111111111111@lid'),
    ]) {
      test('in a $name chat, at exactly the address it was said at', () {
        final said = saidOf(translateEntry(message(chat: chat)));
        expect(
          said.replyEndpoint,
          RepliesThroughDriverToAddress(said.addressInExternalSystem),
        );
        expect(
          said.replyEndpoint,
          isA<RepliesThroughDriverToAddress>().having(
            (e) => e.address.value,
            'address',
            address,
          ),
        );
      });
    }

    test(
      'a reply to someone else\'s message goes to the chat, not to them',
      () {
        final said = saidOf(
          translateEntry(message(replyTo: replyTo(toTheAgent: false))),
        );
        expect(
          said.replyEndpoint,
          RepliesThroughDriverToAddress(groupChat.address()),
        );
      },
    );
  });

  test('whether a person said it is not known', () {
    expect(
      saidOf(translateEntry(message(chat: personChat))).byAPerson,
      WhetherSaidByAPerson.notKnown,
    );
  });

  group('whether it is for the agent', () {
    WhetherForTheAgent of(LinkedMessage m) =>
        saidOf(translateEntry(m)).forTheAgent;

    test('a one-to-one chat always is', () {
      expect(
        of(message(chat: personChat)),
        WhetherForTheAgent.everyMessageHereIsForTheAgent,
      );
    });

    test('a group message that mentions the account is', () {
      expect(
        of(message(mentionsThisAccount: true)),
        WhetherForTheAgent.mentionsTheAgent,
      );
    });

    test('a reply to the account\'s message is, which carries a thread on', () {
      expect(
        of(message(replyTo: replyTo(toTheAgent: true))),
        WhetherForTheAgent.repliesToTheAgent,
      );
    });

    test('a mention that is also a reply to the agent counts as a mention', () {
      expect(
        of(
          message(
            mentionsThisAccount: true,
            replyTo: replyTo(toTheAgent: true),
          ),
        ),
        WhetherForTheAgent.mentionsTheAgent,
      );
    });

    test('a group message that does neither is not', () {
      expect(
        of(message(replyTo: replyTo(toTheAgent: false))),
        WhetherForTheAgent.neitherMentionsNorRepliesToTheAgent,
      );
      expect(
        of(message()),
        WhetherForTheAgent.neitherMentionsNorRepliesToTheAgent,
      );
    });
  });

  test('a reply quotes its author as the writer named them', () {
    final quote = saidOf(
      translateEntry(message(replyTo: replyTo(toTheAgent: true))),
    ).node.quotes;
    expect(quote?.source.value, '3EB0Q');
    expect(quote?.preview, 'the quoted text');
    expect(
      quote?.author,
      isA<KnownAuthor>().having(
        (a) => a.actor.value,
        'actor',
        'whatsapp-linked:222222222222222@lid',
      ),
    );
  });

  test('the account\'s own messages are nothing to admit', () {
    expect(
      translateEntry(message(fromThisAccount: true, sender: theAgent)),
      nothingToAdmit,
    );
  });

  for (final (name, id) in [
    ('longer than an event key holds', 'A' * 601),
    ('not printable ASCII', '3EB0é'),
  ]) {
    test('a text whose message id is $name is unreadable, not dropped', () {
      // No LinkedMessageId holds it, so it goes into the JSON as raw text.
      final json = {...message().toJson(), 'id': id};
      expect(
        translate(utf8.encode(jsonEncode(json))),
        isA<EventUnreadable<Null>>(),
      );
    });
  }

  test('a poll is nothing to admit yet', () {
    expect(
      translateEntry(
        message(
          content: const LinkedPoll(
            question: 'Dinner?',
            options: ['pasta', 'curry'],
            selectableCount: 1,
          ),
        ),
      ),
      nothingToAdmit,
    );
  });

  test('bytes that are no entry are unreadable', () {
    expect(translate(utf8.encode('not json')), isA<EventUnreadable<Null>>());
    expect(
      translate(utf8.encode('{"kind":"message"}')),
      isA<EventUnreadable<Null>>(),
    );
  });
}
