/// The linked device's replies as the pieces its driver sends, one
/// WhatsApp message each, cut as the Cloud route cuts them.
library;

import 'package:is_airlock_api/is_airlock_api.dart'
    show WritesReplyContentForDriver;
import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show ReplyContent, ReplyText;

import 'whatsapp_requests.dart';

/// Draws a reply's pieces for the linked device's driver, which sends each
/// as one message under an id made from the grant and the piece's index.
/// So drawing is pure: drawing the same content again gives the same
/// pieces, in the same order.
final class LinkedReplyContent implements WritesReplyContentForDriver {
  const LinkedReplyContent();

  /// [content] cut by [whatsappReplyPieces]. A piece of nothing but format
  /// characters such as U+200B is not reply text and is left out; the
  /// reply's text is never blank, so at least one piece always remains.
  @override
  List<ReplyText> draw(ReplyContent content) => [
    for (final piece in whatsappReplyPieces(content))
      ?ReplyText.parse(piece.value),
  ];
}
