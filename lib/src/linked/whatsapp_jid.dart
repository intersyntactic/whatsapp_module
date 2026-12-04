/// The addresses a linked device names chats and people by, and the ids it
/// names messages by.
library;

import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show AddressInExternalSystem;

import 'linked_source.dart';

/// Which server a [WhatsAppJid] is on, which says what it names.
enum WhatsAppJidServer {
  /// A person, by phone number: `61400000000@s.whatsapp.net`.
  phoneNumber('s.whatsapp.net'),

  /// A person, by LID, the account id WhatsApp gives in place of a phone
  /// number: `123456789012345@lid`.
  lid('lid'),

  /// A group chat: `120363000000000000@g.us`.
  group('g.us');

  const WhatsAppJidServer(this.wire);

  /// The part after the `@`.
  final String wire;
}

/// A WhatsApp address with no device: a person by phone number or LID, or
/// a group. Only [parse] makes one.
final class WhatsAppJid {
  const WhatsAppJid._(this.user, this.server);

  /// The part before the `@`.
  final String user;
  final WhatsAppJidServer server;

  /// [s] as an address; null unless it is `user@server` on one of the
  /// [WhatsAppJidServer]s, with a user that server gives out: a phone
  /// number's digits, a LID's digits, or a group's digits (an old group's
  /// `creator-timestamp` among them). A device (`user:4@…`) is refused.
  static WhatsAppJid? parse(String s) {
    final at = s.indexOf('@');
    if (at < 0) return null;
    final user = s.substring(0, at);
    final rest = s.substring(at + 1);
    for (final server in WhatsAppJidServer.values) {
      if (server.wire != rest) continue;
      final valid = switch (server) {
        WhatsAppJidServer.phoneNumber => _phoneNumber,
        WhatsAppJidServer.lid => _lid,
        WhatsAppJidServer.group => _group,
      };
      return valid.hasMatch(user) ? WhatsAppJid._(user, server) : null;
    }
    return null;
  }

  static final _phoneNumber = RegExp(r'^[1-9][0-9]{5,14}$');
  static final _lid = RegExp(r'^[1-9][0-9]{0,19}$');
  static final _group = RegExp(r'^[1-9][0-9]{4,29}(-[1-9][0-9]{4,19})?$');

  /// The address as WhatsApp writes it, `user@server`.
  String get value => '$user@${server.wire}';

  @override
  bool operator ==(Object other) =>
      other is WhatsAppJid && other.user == user && other.server == server;

  @override
  int get hashCode => Object.hash(user, server);

  @override
  String toString() => value;
}

/// The chat an event belongs to: the other person, by LID, for a direct
/// message, or the group. A person can arrive under their phone number in
/// one stanza and their LID in the next, so a direct message's chat is
/// always the LID: one person, one chat. The writer resolves a phone number
/// to its LID before it writes. Only [of] and [parse] make one.
final class LinkedChat {
  const LinkedChat._(this.jid);

  /// A LID or a group's address.
  final WhatsAppJid jid;

  /// [jid] as a chat; null for a phone number.
  static LinkedChat? of(WhatsAppJid jid) => switch (jid.server) {
    WhatsAppJidServer.lid || WhatsAppJidServer.group => LinkedChat._(jid),
    WhatsAppJidServer.phoneNumber => null,
  };

  /// [s] as a chat; null unless it is a LID or a group's address.
  static LinkedChat? parse(String s) => switch (WhatsAppJid.parse(s)) {
    final jid? => of(jid),
    null => null,
  };

  /// [address] as a chat; null unless it is `whatsapp-linked:` and then a
  /// LID or a group's address, the form [address] writes.
  static LinkedChat? parseAddress(AddressInExternalSystem address) =>
      switch (withoutLinkedSource(address.value)) {
        final jid? => parse(jid),
        null => null,
      };

  /// The chat as an address in an external system, `whatsapp-linked:<jid>`,
  /// which [parseAddress] reads back.
  AddressInExternalSystem address() =>
      // A JID is printable ASCII with no spaces, so the address always parses.
      AddressInExternalSystem.parse(withLinkedSource(value))!;

  /// Whether it is a group rather than a direct message.
  bool get isGroup => jid.server == WhatsAppJidServer.group;

  String get value => jid.value;

  @override
  bool operator ==(Object other) => other is LinkedChat && other.jid == jid;

  @override
  int get hashCode => jid.hashCode;

  @override
  String toString() => value;
}

/// A message's id within its chat, as the stanza's `id` carries it, such
/// as `3EB0C127D4A5B2F1A8E9`. Only [parse] makes one.
final class LinkedMessageId {
  const LinkedMessageId._(this.value);

  final String value;

  /// [s] as a message id; null unless it is 1 to 128 letters, digits, or
  /// `.`, `_`, `:` and `-`.
  static LinkedMessageId? parse(String s) =>
      _id.hasMatch(s) ? LinkedMessageId._(s) : null;

  static final _id = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');

  @override
  bool operator ==(Object other) =>
      other is LinkedMessageId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}
