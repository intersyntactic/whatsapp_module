# How this design got here

DESIGN.md is docs/reply-route.md from intersyntactic/whatsapp_linked_device at commit 2b8a45a
(PR 34). It describes how an AI agent's reply reaches a WhatsApp chat through a WhatsApp Web
"linked device" that intersyntactic runs itself.

## The producer question this recast answers

The bad outcome: a reply piece sent to a person twice, or a piece that never went out
being blocked from ever going out. Its producer was a duplicate check that lived in the
driver, one process away from the only process that can put bytes on the wire (the relay).

Two cage-match rounds, four model families each, all returned REQUEST_CHANGES:

- Round 1 (PR 33): the driver wrote a "sent" entry to the logbook after each acknowledged
  piece, and reading those entries was meant to stop a re-send after a crash. Reviewers
  found that the gap between the server's acknowledgement and that write stayed open.
- The round-1 fix added a write-ahead "sending" entry and four read paths in the driver.
  Round 2 (PR 34 at 46fa1e9) found that this fix caused its own defects. Two concurrent
  calls both read "neither" and both sent. A refused, never-sent piece left a "sending"
  entry that blocked every retry forever. A fallback kept ids in driver state that a crash
  erases. A failed read was reported as "nothing went out".
- Tesla's round-2 producer-first answer: the relay, which holds the session lock and is the
  only emitter, should own the at-most-once guarantee. This recast (section 6, "The library
  sends each id at most once") does that with a claim record saved just before the socket
  write. The driver keeps no state.

The same round also moved the library's `deliver` callback out of the session queue,
through an on-disk spool (section 5), so sends never wait on the logbook.

## Assumptions the author is enthusiastic about, and so may have laundered

- That a claim saved immediately before `_connection.send` makes "no claim" imply "no bytes
  left". This holds if nothing can write the stanza except that one call after the claim.
- That one process (enforced by a state-folder lock) means concurrent calls always meet in
  one queue.
- That a general WhatsApp Web library should own at-most-once delivery per caller id.
- That a head-of-line block in the spool (a message the logbook keeps refusing) is better
  than skipping or reordering.
- That the airlock deciding the same grant again yields the same key and ids (airlock-60
  verified this for the file-grant path, not yet for this one).
