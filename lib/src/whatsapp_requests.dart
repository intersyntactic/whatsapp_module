/// A message out through the Cloud API, as a [ProposedRequest]: described
/// for the web request driver to send, never sent here. The airlock grants
/// it under [whatsappSendPrefix], and the driver signs it with a
/// `bearer-token` sign-in pinned to the same prefix, so the token, which can
/// send from every number on the business account, reaches only this one.
///
/// A 200 from the endpoint means Meta accepted the message, not that anyone
/// got it: delivery and failure come later as statuses, which the relay
/// records.
library;

import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show
        BodyFieldName,
        PinnedBodyFields,
        RepliesWithPinnedBodyFields,
        ReplyContent,
        ReplyText;
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart'
    show ChangingMethod, ContentType, ProposedRequest, RequestBody;
import 'package:is_sign_in_vocabulary/is_sign_in_vocabulary.dart' show SignIn;
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart'
    show Origin, PathPrefix, WebPath;

import 'whatsapp_ids.dart';

/// The Graph API version every request names. Moving it means moving the
/// sign-in's pinned prefix with it.
const graphVersion = 'v27.0';

final _graph = Origin.parse('https://graph.facebook.com')!;

/// What a trajectory's rule grants to send from [from]: everything under
/// `/v27.0/<phone number id>/`. It does not cover `/v27.0/<phone number id>`
/// itself, where the number's webhook is set.
PathPrefix whatsappSendPrefix(PhoneNumberId from) =>
    PathPrefix.parse('/$graphVersion/${from.value}/')!;

/// [text] from [from] to [to], under [signIn].
ProposedRequest whatsappTextRequest({
  required PhoneNumberId from,
  required WhatsAppRecipient to,
  required WhatsAppText text,
  required SignIn signIn,
}) => ProposedRequest.change(
  _graph,
  method: ChangingMethod.post,
  path: _messagesPath(from),
  signIn: signIn,
  body: RequestBody(
    jsonEncode({
      for (final MapEntry(:key, :value) in _chatFields(to).entries)
        key.value: value,
      'type': 'text',
      'text': {'body': text.value},
    }),
    ContentType.json,
  ),
);

/// Where replies in a chat with [to] go: [from]'s messages path, with a
/// body naming exactly [to]. WhatsApp's message body nests its text, which
/// a pinned body can't express, so the endpoint pins the chat only and a
/// reply to it is refused.
RepliesWithPinnedBodyFields whatsappReplyEndpoint({
  required PhoneNumberId from,
  required WhatsAppRecipient to,
}) => RepliesWithPinnedBodyFields.at(
  origin: _graph,
  path: _messagesPath(from),
  // Null only for an empty map; _chatFields always has three fields.
  pinned: PinnedBodyFields.pinningOnly(_chatFields(to))!,
)!;

/// The fields that name the chat a message goes to.
Map<BodyFieldName, String> _chatFields(WhatsAppRecipient to) => {
  _messagingProduct: 'whatsapp',
  _recipientType: to._kind,
  _to: to._id,
};

final _messagingProduct = BodyFieldName.parse('messaging_product')!;
final _recipientType = BodyFieldName.parse('recipient_type')!;
final _to = BodyFieldName.parse('to')!;

WebPath _messagesPath(PhoneNumberId from) =>
    WebPath.parse('/$graphVersion/${from.value}/messages')!;

/// Who a message goes to: one person, or a group.
sealed class WhatsAppRecipient {
  const WhatsAppRecipient();

  factory WhatsAppRecipient.person(WhatsAppPhoneNumber number) = _Person;
  factory WhatsAppRecipient.group(GroupId group) = _Group;

  String get _kind;
  String get _id;
}

final class _Person extends WhatsAppRecipient {
  const _Person(this.number);
  final WhatsAppPhoneNumber number;
  @override
  String get _kind => 'individual';
  @override
  String get _id => number.value;
}

final class _Group extends WhatsAppRecipient {
  const _Group(this.group);
  final GroupId group;
  @override
  String get _kind => 'group';
  @override
  String get _id => group.value;
}

/// A phone number as Meta writes a `wa_id`: country code and number, digits
/// only.
final class WhatsAppPhoneNumber {
  const WhatsAppPhoneNumber._(this.value);

  final String value;

  static WhatsAppPhoneNumber? parse(String s) =>
      _digits.hasMatch(s) ? WhatsAppPhoneNumber._(s) : null;

  static final _digits = RegExp(r'^[1-9][0-9]{5,14}$');

  @override
  String toString() => value;
}

/// The body of one text message: not blank, and at most [maxCharacters]
/// characters, Meta's limit. Whether Meta, or WhatsApp's linked devices,
/// count characters or UTF-16 code units is unmeasured; this counts
/// characters, and an emoji outside the basic plane is one.
///
/// Blank means what it means for a reply's text: whatever `ReplyText.parse`
/// refuses. So every piece [split] cuts from a reply's text is reply text.
final class WhatsAppText {
  const WhatsAppText._(this.value);

  static const maxCharacters = 4096;

  final String value;

  static WhatsAppText? parse(String s) =>
      _isBlank(s) || s.runes.length > maxCharacters ? null : WhatsAppText._(s);

  /// [s] in pieces that each fit, cut only between user-perceived
  /// characters (grapheme clusters): at the last gap before the limit when
  /// there is one past halfway, and at the last cluster that fits
  /// otherwise. So an emoji sequence, a flag or a letter with its marks is
  /// never split across messages. A cluster longer than a whole message
  /// is the one thing cut between code points. A gap is a cluster of
  /// whitespace that a reply's text also calls blank, and only gaps at a
  /// piece's ends are dropped. A piece left blank is dropped. Blank [s]
  /// gives no pieces and any other [s] gives at least one, since what
  /// makes it reply text is never in a gap.
  static List<WhatsAppText> split(String s) {
    final clusters = s.characters.toList();
    final pieces = <WhatsAppText>[];
    var start = 0;
    while (true) {
      while (start < clusters.length && _isGapCluster(clusters[start])) {
        start++;
      }
      if (start == clusters.length) return pieces;
      if (clusters[start].runes.length > maxCharacters) {
        pieces.addAll(_cutBetweenCodePoints(clusters[start]));
        start++;
        continue;
      }
      var end = start;
      var size = 0;
      int? gapPastHalfway;
      while (end < clusters.length) {
        final pastHalfway = size > maxCharacters ~/ 2;
        if (pastHalfway && _isGapCluster(clusters[end])) gapPastHalfway = end;
        final next = size + clusters[end].runes.length;
        if (next > maxCharacters) break;
        size = next;
        end++;
      }
      if (end < clusters.length && gapPastHalfway != null) {
        end = gapPastHalfway;
      }
      // clusters[start] is not a gap, so this stops before reaching it.
      var last = end;
      while (_isGapCluster(clusters[last - 1])) {
        last--;
      }
      final piece = clusters.sublist(start, last).join();
      if (!_isBlank(piece)) pieces.add(WhatsAppText._(piece));
      start = end;
    }
  }

  /// [cluster], longer than one message, cut every [maxCharacters] code
  /// points, leaving out any piece that is blank.
  static Iterable<WhatsAppText> _cutBetweenCodePoints(String cluster) sync* {
    final runes = cluster.runes.toList();
    for (var i = 0; i < runes.length; i += maxCharacters) {
      final end = i + maxCharacters < runes.length
          ? i + maxCharacters
          : runes.length;
      final piece = String.fromCharCodes(runes, i, end);
      if (!_isBlank(piece)) yield WhatsAppText._(piece);
    }
  }

  static bool _isBlank(String s) => ReplyText.parse(s) == null;

  static bool _isGapCluster(String cluster) => cluster.runes.every(_isGap);

  // Both tests: String.trim calls U+0085 whitespace, ReplyText calls it text.
  static bool _isGap(int rune) {
    final c = String.fromCharCode(rune);
    return c.trim().isEmpty && _isBlank(c);
  }

  @override
  String toString() => value;
}

/// [content] as the text messages that send it, in order: its text cut by
/// [WhatsAppText.split], then its footer joined onto the last piece when
/// both fit in one message, and as a message of its own when they don't.
/// A footer longer than one message on its own is cut like the text, the
/// one case where a footer can't stay whole. Pure, so the same content
/// always gives the same pieces.
List<WhatsAppText> whatsappReplyPieces(ReplyContent content) {
  final pieces = WhatsAppText.split(content.text.value);
  if (content.footer case final footer?) {
    final joined = switch (pieces) {
      [..., final last] => WhatsAppText.parse(
        '${last.value}\n\n${footer.value}',
      ),
      [] => null,
    };
    if (joined != null) {
      pieces.last = joined;
    } else {
      pieces.addAll(WhatsAppText.split(footer.value));
    }
  }
  return pieces;
}
