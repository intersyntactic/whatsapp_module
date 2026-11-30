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

  /// [content] cut by [whatsappReplyPieces]. The reply's text is never
  /// blank and the cut drops only what `ReplyText` calls blank, so there is
  /// always at least one piece, and every piece is reply text.
  @override
  List<ReplyText> draw(ReplyContent content) => [
    for (final piece in whatsappReplyPieces(content))
      // Never null: no piece is blank by ReplyText's own test (WhatsAppText).
      ReplyText.parse(piece.value)!,
  ];
}
