/// The linked-device route's events in the docking station's terms: each
/// entry the linked device's relay recorded, a [LinkedEntry], as a
/// [TranslatedEvent].
///
/// What is admitted so far: a text message someone else sent, in a group
/// or a one-to-one chat. Polls, votes, the account's own messages and
/// every other kind of content are [NothingToAdmit] until a reading needs
/// them. No reply endpoint is named yet: the linked device sends over its
/// own connection, not a web request, and that route isn't designed.
library;

import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show
        AddressInExternalSystem,
        ConversationKind,
        KnownAuthor,
        Quote,
        SourceMessageId,
        UserSaid;
import 'package:is_docking_station_api/is_docking_station_api.dart';
import 'package:is_shapes/is_shapes.dart' show ActorId;
import 'package:is_whatsapp_linked_device_api/is_whatsapp_linked_device_api.dart';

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
  (Null, TranslatedEvent) step(Null state, RelayedEvent event) {
    final LinkedEntry entry;
    try {
      entry = LinkedEntry.fromJson(JsonObject.decode(utf8.decode(event.bytes)));
    } on FormatException {
      return (null, const NothingToAdmit());
    }
    return (null, _translate(entry) ?? const NothingToAdmit());
  }

  static MessageSaid? _translate(LinkedEntry entry) {
    if (entry case LinkedMessage(
      fromThisAccount: false,
      content: LinkedText(:final text),
    )) {
      final author = linkedActor(entry.sender);
      final address = linkedAddress(entry.chat);
      final source = SourceMessageId.parse(entry.id.value);
      final key = EventKey.parse(entry.id.value);
      if (author == null || address == null || source == null || key == null) {
        return null;
      }
      return MessageSaid(
        addressInExternalSystem: address,
        containingAddress: null,
        addressedTo: null,
        replyEndpoint: null,
        conversationKind: entry.chat.isGroup
            ? ConversationKind.groupChat
            : ConversationKind.oneToOne,
        forTheAgent: whetherForTheAgent(entry),
        key: key,
        node: UserSaid(
          author: author,
          source: source,
          text: text,
          quotes: switch (entry.replyTo) {
            final reply? => _quote(reply),
            null => null,
          },
        ),
      );
    }
    return null;
  }

  static Quote? _quote(LinkedReply reply) {
    final source = SourceMessageId.parse(reply.id.value);
    final author = linkedActor(reply.author);
    if (source == null || author == null) return null;
    return Quote(
      source: source,
      author: KnownAuthor(author),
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

/// A person, by their LID when the writer gave one, which is how the
/// linked device names one person in every chat, else by phone number.
ActorId? linkedActor(LinkedSender sender) =>
    switch (sender.lid ?? sender.phoneNumber) {
      final jid? => ActorId.parse('whatsapp-linked:${jid.value}'),
      null => null,
    };

/// A chat: a group, or a person by LID, so one person is one address.
AddressInExternalSystem? linkedAddress(LinkedChat chat) =>
    AddressInExternalSystem.parse('whatsapp-linked:${chat.value}');
