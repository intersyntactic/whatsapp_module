/// The linked-device route's events in the docking station's terms: each
/// entry the linked device's relay recorded, a [LinkedEntry], as a
/// [TranslatedEvent].
///
/// What is admitted so far: a text message someone else sent, in a group
/// or a one-to-one chat. Polls, votes, the account's own messages and
/// every other kind of content are [NothingToAdmit] until a reading needs
/// them. A reply goes back to the chat it answers, sent by the linked
/// device's own driver rather than a web request.
library;

import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show
        ConversationKind,
        KnownAuthor,
        Quote,
        RepliesThroughDriverToAddress,
        SourceMessageId,
        UserSaid;
import 'package:is_docking_station_api/is_docking_station_api.dart';
import 'package:is_relayed_event_vocabulary/is_relayed_event_vocabulary.dart';

import 'linked/linked_entry.dart';

/// Needs no state: a reply names who wrote what it quotes, and the writer
/// says whether a message is addressed to the account.
final class LinkedEventTranslator implements TranslatesRelayedEvents<Null> {
  const LinkedEventTranslator();

  /// The source the linked device's relay records its events under.
  static final whatsappLinked = RelayedEventSource.parse('whatsapp-linked')!;

  @override
  RelayedEventSource get source => whatsappLinked;

  @override
  Null get start => null;

  @override
  StepTaken<Null> step(Null state, RelayedEvent event) {
    final LinkedEntry entry;
    try {
      entry = LinkedEntry.fromJson(JsonObject.decode(utf8.decode(event.bytes)));
    } on FormatException {
      return const EventUnreadable();
    }
    return _translate(entry);
  }

  static StepTaken<Null> _translate(LinkedEntry entry) {
    if (entry case LinkedMessage(
      fromThisAccount: false,
      content: LinkedText(:final text),
    )) {
      final source = SourceMessageId.parse(entry.id.value);
      final key = EventKey.parse(entry.id.value);
      // A text message whose id no event key can hold is still a message:
      // unreadable is decided and logged, where nothing-to-admit is silent.
      if (source == null || key == null) return const EventUnreadable();
      final address = entry.chat.address();
      return EventTranslated(
        null,
        MessageSaid(
          addressInExternalSystem: address,
          containingAddress: null,
          addressedTo: null,
          replyEndpoint: RepliesThroughDriverToAddress(address),
          conversationKind: entry.chat.isGroup
              ? ConversationKind.groupChat
              : ConversationKind.oneToOne,
          forTheAgent: whetherForTheAgent(entry),
          // A linked sender is a LID or a phone number, and neither says
          // whether a person or a program sends from it.
          byAPerson: WhetherSaidByAPerson.notKnown,
          key: key,
          node: UserSaid(
            author: entry.sender.actorId(),
            source: source,
            text: text,
            quotes: switch (entry.replyTo) {
              final reply? => _quote(reply),
              null => null,
            },
          ),
        ),
      );
    }
    return const EventTranslated(null, NothingToAdmit());
  }

  static Quote? _quote(LinkedReply reply) {
    final source = SourceMessageId.parse(reply.id.value);
    if (source == null) return null;
    return Quote(
      source: source,
      author: KnownAuthor(reply.author.actorId()),
      preview: reply.preview,
    );
  }
}

/// Whether [message] is for the agent. A one-to-one chat is only ever with
/// the agent. A group delivers everyone's messages, so one there is for the
/// agent when it mentions the account, or replies to a message the account
/// wrote, which is how people carry on with it.
WhetherForTheAgent whetherForTheAgent(LinkedMessage message) {
  if (!message.chat.isGroup) {
    return WhetherForTheAgent.everyMessageHereIsForTheAgent;
  }
  if (message.mentionsThisAccount) return WhetherForTheAgent.mentionsTheAgent;
  if (message.replyTo?.fromThisAccount ?? false) {
    return WhetherForTheAgent.repliesToTheAgent;
  }
  return WhetherForTheAgent.neitherMentionsNorRepliesToTheAgent;
}
