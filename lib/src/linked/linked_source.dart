/// The source the linked device writes before a chat's address or a person's
/// actor id, so that `whatsapp-linked:<jid>` is formatted and read in one
/// place.
library;

const _prefix = 'whatsapp-linked:';

/// [jid]'s text with the source in front: `whatsapp-linked:<jid>`.
String withLinkedSource(String jid) => '$_prefix$jid';

/// The text after the source in [s], or null when [s] doesn't start with it.
String? withoutLinkedSource(String s) =>
    s.startsWith(_prefix) ? s.substring(_prefix.length) : null;
