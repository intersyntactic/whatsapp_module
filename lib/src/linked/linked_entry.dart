/// The entries a linked device reports, one per event, and their JSON.
library;

import 'package:checked_json/checked_json.dart';
import 'package:is_shapes/is_shapes.dart' show ActorId;

import 'linked_source.dart';
import 'whatsapp_jid.dart';

/// Which kind of entry a JSON object's `kind` names.
enum LinkedEntryKind {
  message('message'),
  pollVote('poll-vote');

  const LinkedEntryKind(this.wire);

  final String wire;

  static LinkedEntryKind? parse(String s) {
    for (final kind in values) {
      if (kind.wire == s) return kind;
    }
    return null;
  }
}

/// What a reader dedupes on: delivery is at least once, so the same event
/// can be reported twice, always with the same chat and message id.
typedef LinkedEntryKey = ({LinkedChat chat, LinkedMessageId id});

/// One event a linked device received.
///
/// A reader switches on all three cases. [UnknownLinkedEntry] is a kind a
/// newer writer added: it is kept whole, so passing it on loses nothing.
sealed class LinkedEntry {
  const LinkedEntry();

  /// [json] as an entry. A kind this version doesn't know is an
  /// [UnknownLinkedEntry]; a known kind is read strictly, so a field
  /// missing, extra, of the wrong type or malformed is a
  /// [FormatException].
  factory LinkedEntry.fromJson(JsonObject json) {
    final kind = json.string('kind');
    return switch (LinkedEntryKind.parse(kind)) {
      LinkedEntryKind.message => LinkedMessage._fromJson(json),
      LinkedEntryKind.pollVote => LinkedPollVote._fromJson(json),
      null => UnknownLinkedEntry._(kind, json),
    };
  }

  /// This entry as JSON, for `jsonEncode`.
  JsonObject toJson();
}

/// The fields every known entry carries.
sealed class KnownLinkedEntry extends LinkedEntry {
  const KnownLinkedEntry({
    required this.chat,
    required this.id,
    required this.sender,
    required this.sentAt,
    required this.fromThisAccount,
  });

  /// The chat it was sent in: the other person's LID for a direct message,
  /// or the group. The same person is always the same chat.
  final LinkedChat chat;

  /// The message's id within [chat], the stanza's `id`.
  final LinkedMessageId id;

  final LinkedSender sender;

  /// When the sender's device sent it, from the stanza's `t`, in UTC and
  /// to the second.
  final DateTime sentAt;

  /// Whether it was sent from this account: by its phone or another of its
  /// linked devices, as a copy of what they sent.
  final bool fromThisAccount;

  LinkedEntryKey get key => (chat: chat, id: id);

  Map<String, Object?> _commonJson(LinkedEntryKind kind) => {
    'kind': kind.wire,
    'chat': chat.value,
    'id': id.value,
    'sender': sender.toJson(),
    'sentAt': sentAt.toUtc().toIso8601String(),
    'fromThisAccount': fromThisAccount,
  };
}

const _commonFields = {
  'kind',
  'chat',
  'id',
  'sender',
  'sentAt',
  'fromThisAccount',
};

/// A message with content a person sees. At most one per stanza: a stanza
/// with two content parts is trouble the writer reports, never two entries,
/// and a stanza with only protocol parts (sender keys, bare context info)
/// is never an entry.
final class LinkedMessage extends KnownLinkedEntry {
  const LinkedMessage({
    required super.chat,
    required super.id,
    required super.sender,
    required super.sentAt,
    required super.fromThisAccount,
    required this.content,
    required this.mentionsThisAccount,
    this.replyTo,
  });

  final LinkedMessageContent content;

  /// Whether it @mentions this account: its context info's `mentionedJid`
  /// names the account by its LID or its phone number. Always false in a
  /// direct message, where there is no one to mention.
  final bool mentionsThisAccount;

  /// The message this one replies to, when it is a reply.
  final LinkedReply? replyTo;

  factory LinkedMessage._fromJson(JsonObject json) {
    _allowOnly(json, {
      ..._commonFields,
      'content',
      'mentionsThisAccount',
      'replyTo',
    }, 'LinkedMessage');
    final common = _readCommon(json);
    return LinkedMessage(
      chat: common.chat,
      id: common.id,
      sender: common.sender,
      sentAt: common.sentAt,
      fromThisAccount: common.fromThisAccount,
      content: LinkedMessageContent.fromJson(json.object('content')),
      mentionsThisAccount: json.boolean('mentionsThisAccount'),
      replyTo: switch (json.objectOrNull('replyTo')) {
        final reply? => LinkedReply.fromJson(reply),
        null => null,
      },
    );
  }

  @override
  JsonObject toJson() => JsonObject.of({
    ..._commonJson(LinkedEntryKind.message),
    'content': content.toJson(),
    'mentionsThisAccount': mentionsThisAccount,
    'replyTo': ?replyTo?.toJson(),
  });
}

/// What a reply quotes, from the message's context info: the quoted
/// message's id (`stanzaId`) and who wrote it (`participant`, in both forms
/// when the stanza gives both).
final class LinkedReply {
  const LinkedReply({
    required this.id,
    required this.author,
    required this.fromThisAccount,
    this.preview,
  });

  /// The quoted message's id, in the same chat.
  final LinkedMessageId id;

  final LinkedSender author;

  /// Whether this account wrote the quoted message: [author] is the
  /// account, by its LID or its phone number. The writer knows the
  /// account's ids and the reader needn't.
  final bool fromThisAccount;

  /// The quoted text as the reply carries it, when it carries any.
  final String? preview;

  /// [json] as a reply, read strictly.
  factory LinkedReply.fromJson(JsonObject json) {
    _allowOnly(json, const {
      'id',
      'author',
      'fromThisAccount',
      'preview',
    }, 'LinkedReply');
    return LinkedReply(
      id: _messageId(json, 'id'),
      author: LinkedSender.fromJson(json.object('author')),
      fromThisAccount: json.boolean('fromThisAccount'),
      preview: json.stringOrNull('preview'),
    );
  }

  JsonObject toJson() => JsonObject.of({
    'id': id.value,
    'author': author.toJson(),
    'fromThisAccount': fromThisAccount,
    'preview': ?preview,
  });
}

/// A vote in a poll, decrypted by the writer into the options' names.
/// [id] is the vote's own message id; [poll] is the poll's.
///
/// A vote is encrypted with a secret only the poll's message carries, so a
/// vote in a poll this device never received (one sent before it was
/// linked) cannot be read and is never an entry.
final class LinkedPollVote extends KnownLinkedEntry {
  const LinkedPollVote({
    required super.chat,
    required super.id,
    required super.sender,
    required super.sentAt,
    required super.fromThisAccount,
    required this.poll,
    required this.selected,
  });

  /// The id of the [LinkedPoll] message voted in, in the same [chat].
  final LinkedMessageId poll;

  /// The names of the options the voter now has selected, as the poll
  /// wrote them. A later vote from the same voter replaces this one; an
  /// empty list takes their vote back.
  ///
  /// Naming options is not a loss: a vote itself holds the SHA-256 of each
  /// selected option's name, so two options with the same name are one
  /// option to WhatsApp too.
  final List<String> selected;

  factory LinkedPollVote._fromJson(JsonObject json) {
    _allowOnly(json, {..._commonFields, 'poll', 'selected'}, 'LinkedPollVote');
    final common = _readCommon(json);
    return LinkedPollVote(
      chat: common.chat,
      id: common.id,
      sender: common.sender,
      sentAt: common.sentAt,
      fromThisAccount: common.fromThisAccount,
      poll: _messageId(json, 'poll'),
      selected: json.strings('selected'),
    );
  }

  @override
  JsonObject toJson() => JsonObject.of({
    ..._commonJson(LinkedEntryKind.pollVote),
    'poll': poll.value,
    'selected': selected,
  });
}

/// An entry of a kind this version doesn't know, kept as it was written.
final class UnknownLinkedEntry extends LinkedEntry {
  const UnknownLinkedEntry._(this.kind, this.json);

  /// The `kind` it named.
  final String kind;

  /// The whole entry.
  final JsonObject json;

  @override
  JsonObject toJson() => json;
}

/// Who sent an event: the person's LID, their phone number, or both when
/// the stanza gave both. Only [of] and [fromJson] make one.
final class LinkedSender {
  const LinkedSender._(this.lid, this.phoneNumber);

  /// A sender, or null unless at least one is given and each is on its
  /// own server.
  static LinkedSender? of({WhatsAppJid? lid, WhatsAppJid? phoneNumber}) {
    if (lid == null && phoneNumber == null) return null;
    if (lid != null && lid.server != WhatsAppJidServer.lid) return null;
    if (phoneNumber != null &&
        phoneNumber.server != WhatsAppJidServer.phoneNumber) {
      return null;
    }
    return LinkedSender._(lid, phoneNumber);
  }

  /// [json] as a sender, read strictly.
  factory LinkedSender.fromJson(JsonObject json) {
    _allowOnly(json, const {'lid', 'phoneNumber'}, 'LinkedSender');
    WhatsAppJid? jid(String field) => switch (json.stringOrNull(field)) {
      null => null,
      final text =>
        WhatsAppJid.parse(text) ??
            (throw JsonFieldException(field, 'a WhatsApp address')),
    };
    return of(lid: jid('lid'), phoneNumber: jid('phoneNumber')) ??
        (throw const FormatException(
          'a sender needs a LID or a phone number, each on its own server',
        ));
  }

  final WhatsAppJid? lid;
  final WhatsAppJid? phoneNumber;

  /// The one address this sender is an actor by: the LID when there is
  /// one, which names the person the same in every chat, else the phone
  /// number.
  // [of] refuses a sender with neither, so one is always there.
  WhatsAppJid get actorJid => lid ?? phoneNumber!;

  /// The sender as an actor, `whatsapp-linked:<jid>` for [actorJid].
  /// [actorJidOf] reads back the JID, not the sender: an actor id holds one
  /// address, so a sender that had both loses one.
  ActorId actorId() =>
      // A JID is printable ASCII with no spaces, so the id always parses.
      ActorId.parse(withLinkedSource(actorJid.value))!;

  /// The JID [id] names, the [actorJid] of the sender [actorId] made it
  /// from; null unless it is `whatsapp-linked:` and then a LID or a phone
  /// number.
  static WhatsAppJid? actorJidOf(ActorId id) =>
      switch (withoutLinkedSource(id.value)) {
        final text? => switch (WhatsAppJid.parse(text)) {
          final jid? when jid.server != WhatsAppJidServer.group => jid,
          _ => null,
        },
        null => null,
      };

  JsonObject toJson() =>
      JsonObject.of({'lid': ?lid?.value, 'phoneNumber': ?phoneNumber?.value});

  @override
  bool operator ==(Object other) =>
      other is LinkedSender &&
      other.lid == lid &&
      other.phoneNumber == phoneNumber;

  @override
  int get hashCode => Object.hash(lid, phoneNumber);

  @override
  String toString() => 'LinkedSender(lid: $lid, phoneNumber: $phoneNumber)';
}

/// Which kind of content a JSON object's `kind` names.
enum LinkedMessageContentKind {
  text('text'),
  poll('poll');

  const LinkedMessageContentKind(this.wire);

  final String wire;

  static LinkedMessageContentKind? parse(String s) {
    for (final kind in values) {
      if (kind.wire == s) return kind;
    }
    return null;
  }
}

/// What a [LinkedMessage] says. Like [LinkedEntry], a kind this version
/// doesn't know is kept whole.
sealed class LinkedMessageContent {
  const LinkedMessageContent();

  /// [json] as content; a known kind is read strictly.
  factory LinkedMessageContent.fromJson(JsonObject json) {
    final kind = json.string('kind');
    switch (LinkedMessageContentKind.parse(kind)) {
      case LinkedMessageContentKind.text:
        _allowOnly(json, const {'kind', 'text'}, 'LinkedText');
        return LinkedText(json.string('text'));
      case LinkedMessageContentKind.poll:
        _allowOnly(json, const {
          'kind',
          'question',
          'options',
          'selectableCount',
        }, 'LinkedPoll');
        return LinkedPoll(
          question: json.string('question'),
          options: json.strings('options'),
          selectableCount: json.integer('selectableCount'),
        );
      case null:
        return UnknownLinkedContent._(kind, json);
    }
  }

  JsonObject toJson();
}

/// Text: a plain message, or the text of a reply or a link preview.
final class LinkedText extends LinkedMessageContent {
  const LinkedText(this.text);

  final String text;

  @override
  JsonObject toJson() =>
      JsonObject.of({'kind': LinkedMessageContentKind.text.wire, 'text': text});
}

/// A poll. Its votes come as [LinkedPollVote]s naming this message.
final class LinkedPoll extends LinkedMessageContent {
  const LinkedPoll({
    required this.question,
    required this.options,
    required this.selectableCount,
  });

  final String question;

  /// The options' names, in the order the poll lists them.
  final List<String> options;

  /// How many options one voter may select; 0 means any number.
  final int selectableCount;

  @override
  JsonObject toJson() => JsonObject.of({
    'kind': LinkedMessageContentKind.poll.wire,
    'question': question,
    'options': options,
    'selectableCount': selectableCount,
  });
}

/// Content of a kind this version doesn't know, kept as it was written.
final class UnknownLinkedContent extends LinkedMessageContent {
  const UnknownLinkedContent._(this.kind, this.json);

  final String kind;
  final JsonObject json;

  @override
  JsonObject toJson() => json;
}

typedef _Common = ({
  LinkedChat chat,
  LinkedMessageId id,
  LinkedSender sender,
  DateTime sentAt,
  bool fromThisAccount,
});

_Common _readCommon(JsonObject json) => (
  chat:
      LinkedChat.parse(json.string('chat')) ??
      (throw JsonFieldException('chat', 'a LID or a group')),
  id: _messageId(json, 'id'),
  sender: LinkedSender.fromJson(json.object('sender')),
  sentAt: switch (DateTime.tryParse(json.string('sentAt'))) {
    final at? when at.isUtc => at,
    _ => throw JsonFieldException('sentAt', 'a UTC time'),
  },
  fromThisAccount: json.boolean('fromThisAccount'),
);

LinkedMessageId _messageId(JsonObject json, String field) =>
    LinkedMessageId.parse(json.string(field)) ??
    (throw JsonFieldException(field, 'a WhatsApp message id'));

void _allowOnly(JsonObject json, Set<String> fields, String what) {
  for (final key in json.keys) {
    if (!fields.contains(key)) {
      throw FormatException('`$key` is not a field of $what');
    }
  }
}
