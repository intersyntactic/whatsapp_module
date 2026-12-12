import 'dart:convert';
import 'dart:typed_data';

import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart';
import 'package:is_docking_station_api/is_docking_station_api.dart';
import 'package:is_relayed_event_vocabulary/is_relayed_event_vocabulary.dart';
import 'package:is_content_id/is_content_id.dart';
import 'package:is_whatsapp_module/is_whatsapp_module.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

const translator = WhatsAppEventTranslator();

/// [body] as the docking station hands it over: recorded by the relay's
/// encoder, read back by its reader.
RelayedEvent relayed(List<int> body) {
  final (kind, entry) = encodeRelayedEvent(
    WhatsAppEventTranslator.whatsapp,
    at: DateTime.utc(2026, 11, 28),
    bytes: Uint8List.fromList(body),
  );
  return RelayedEvent.read(ObjectId.parse('0' * 64)!, kind, entry)!;
}

/// Steps through [bodies] from the start, as the docking station does: the
/// state moves on only when an event is translated.
List<StepTaken<WhatsAppMessageAuthors>> run(List<List<int>> bodies) {
  var state = translator.start;
  return [
    for (final body in bodies)
      () {
        final step = translator.step(state, relayed(body));
        if (step case EventTranslated(state: final next)) state = next;
        return step;
      }(),
  ];
}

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
  test('a text in a group is something said there', () {
    final said = saidOf(
      run([
        webhookBody([textMessageChange(id: 'wamid.A', text: 'hello')]),
      ]).single,
    );
    expect(said.addressInExternalSystem.value, 'whatsapp:group:$groupId');
    expect(said.containingAddress, isNull);
    expect(said.addressedTo?.value, 'whatsapp:number:$ourPhoneId');
    expect(said.conversationKind, ConversationKind.groupChat);
    expect(said.forTheAgent, WhetherForTheAgent.notKnown);
    // No reply endpoint can express WhatsApp's nested message body yet.
    expect(said.replyEndpoint, isNull);
    expect(said.key.value, 'wamid.A');
    expect(said.node.author.value, 'whatsapp:user:AU.1234567890123456789');
    expect(said.node.source.value, 'wamid.A');
    expect(said.node.text, 'hello');
    expect(said.node.quotes, isNull);
  });

  test('a text outside a group is said in the chat with the number', () {
    final said = saidOf(
      run([
        webhookBody([textMessageChange(id: 'wamid.A', inGroup: false)]),
      ]).single,
    );
    expect(
      said.addressInExternalSystem.value,
      'whatsapp:chat:$ourPhoneId:AU.1234567890123456789',
    );
    expect(said.conversationKind, ConversationKind.oneToOne);
    expect(said.forTheAgent, WhetherForTheAgent.everyMessageHereIsForTheAgent);
    expect(said.replyEndpoint, isNull);
  });

  test('whether a person said it is not known', () {
    final said = saidOf(
      run([
        webhookBody([textMessageChange(id: 'wamid.A', inGroup: false)]),
      ]).single,
    );
    expect(said.byAPerson, WhetherSaidByAPerson.notKnown);
  });

  test('a group id that is not one is unreadable, never a chat', () {
    expect(
      run([
        webhookBody([textMessageChange(id: 'wamid.A', group: 'not a group')]),
      ]).single,
      isA<EventUnreadable<Object?>>(),
    );
  });

  for (final (name, id) in [
    ('longer than an event key holds', 'wamid.${'A' * 600}'),
    ('not printable ASCII', 'wamid.é'),
  ]) {
    test('a text whose message id is $name is unreadable, not dropped', () {
      expect(
        run([
          webhookBody([textMessageChange(id: id)]),
        ]).single,
        isA<EventUnreadable<Object?>>(),
      );
    });
  }

  for (final timestamp in [
    '8640000000001',
    '-8640000000001',
    '9223372036854775',
    // Times 1000 wraps to 0: a date of 1970, not a throw.
    '-9223372036854775808',
  ]) {
    test('a timestamp of $timestamp is admitted with no time', () {
      final body = webhookBody([
        textMessageChange(id: 'wamid.A', timestamp: timestamp),
      ]);
      expect(saidOf(run([body]).single).node.text, 'hello');
      expect(WhatsAppDelivery.parse(body)!.messages.single.sentAt, isNull);
    });
  }

  test('a reply names who wrote what it quotes, once that was seen', () {
    final [_, reply] = run([
      webhookBody([textMessageChange(id: 'wamid.A', userId: 'AU.first')]),
      webhookBody([
        textMessageChange(
          id: 'wamid.B',
          userId: 'AU.second',
          replyTo: 'wamid.A',
        ),
      ]),
    ]);
    final quote = saidOf(reply).node.quotes;
    expect(quote?.source.value, 'wamid.A');
    expect(
      quote?.author,
      isA<KnownAuthor>().having(
        (a) => a.actor.value,
        'actor',
        'whatsapp:user:AU.first',
      ),
    );
  });

  test('a reply whose quoted id is not one is unreadable, never a quote of '
      'nothing', () {
    expect(
      run([
        webhookBody([
          textMessageChange(id: 'wamid.B', replyTo: 'not a message id'),
        ]),
      ]).single,
      isA<EventUnreadable<Object?>>(),
    );
  });

  test('a reply to a message never seen quotes an unknown author', () {
    final reply = run([
      webhookBody([
        textMessageChange(id: 'wamid.B', replyTo: 'wamid.NEVERSEEN'),
      ]),
    ]).single;
    expect(saidOf(reply).node.quotes?.author, isA<UnknownAuthor>());
  });

  test('a status is nothing to admit', () {
    expect(
      run([
        webhookBody([statusChange()]),
      ]).single,
      nothingToAdmit,
    );
  });

  test('bytes that are no webhook body are unreadable', () {
    expect(
      run([utf8.encode('not json')]).single,
      isA<EventUnreadable<Object?>>(),
    );
  });

  test('steps the same way twice from the start', () {
    final bodies = [
      webhookBody([textMessageChange(id: 'wamid.A', userId: 'AU.first')]),
      webhookBody([textMessageChange(id: 'wamid.B', replyTo: 'wamid.A')]),
    ];
    String said(List<StepTaken<Object?>> steps) => jsonEncode([
      for (final s in steps)
        if (s case EventTranslated(event: MessageSaid(:final node)))
          node.toJson(),
    ]);
    expect(said(run(bodies)), said(run(bodies)));
  });

  test('leaves the state it was given as it was', () {
    final before = translator.start;
    translator.step(
      before,
      relayed(webhookBody([textMessageChange(id: 'wamid.A')])),
    );
    expect(before.of(SourceMessageId.parse('wamid.A')!), isNull);
  });
}
