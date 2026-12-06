# A translator as a program: the module side of the runtime-module wire

Status: proposal, not built. The module side of docking-station-20's runtime-module design
(its task 1). docking-station-20 writes the station side against this, and the two go to
/design-temper together. Nothing is built on this wire before that.

## What changes

Today the docking station compiles each module's translator in
(`service/lib/src/compiled_in_translators.dart`). It reads every `<source>-event` entry,
calls `TranslatesRelayedEvents.step`, keeps each translator's state in memory, and decides
admission. Every breaking release of a module is therefore a release of the station.

After this change, a module is a program that only reads and writes the logbook. The
station reads what the program wrote and imports no module. For WhatsApp that means two
programs, one per source:

| Program | Reads | Writes |
|---|---|---|
| `bin/whatsapp_translator.dart` | `whatsapp-event`, `whatsapp-translated` | `whatsapp-translated` |
| `bin/whatsapp_linked_translator.dart` | `whatsapp-linked-event`, `whatsapp-linked-translated` | `whatsapp-linked-translated` |

Each is a few lines: the translator it already has (`WhatsAppEventTranslator`,
`LinkedEventTranslator`) handed to a runner. The runner is generic, so it belongs beside
`TranslatesRelayedEvents` in docking_station_api (or a small package of its own), not in
each module. Every module that implements the interface today (Teams, Slack, GitHub,
WhatsApp) becomes a program by the same few lines, and the stepping loop leaves the station
in one move rather than four copies.

## 1. What it writes: one answer per relayed event

For every `<source>-event` entry, exactly one `<source>-translated` entry, whose previous
line is that event (section 3). Its body is one of:

    {"translated": <encodeTranslatedEvent(...)>}
    {"case": "nothing-to-admit"}
    {"case": "event-unreadable"}

- The body doesn't name its event. The station reads the event from the answer's previous
  line (`Entry.previous`), which the logbook checked, so no second copy of the link can
  disagree with the first.
- `translated` reuses the wire docking_station_api already has (`encodeTranslatedEvent`,
  the form an `event-admitted-to-mission` entry carries), so there is no second encoding of
  a translated event.
- **Nothing-to-admit is written too.** If only admissible events were written, the station
  could not tell "translated to nothing" from "not translated yet", or from a module that
  has stopped. An answer for every event makes the gap visible: an event with no answer,
  after the module has caught up, means the module is down or stuck.
- The kind carries the source. The sender table lets one user write each
  `<source>-translated` kind, so who wrote an answer vouches for its source, just as
  `<source>-event` does for relayed events.

The station side (docking-station-20's half,
https://github.com/intersyntactic/docking_station/pull/99) takes the first answer per
(source, event), and its decision names the answer's entry. It reads no relayed event
(section 4), so it can't check that the named event exists. The answer's kind, vouched for
by the sender table, says its source, and the hash is the module's own claim. Keying by
source as well as hash is what keeps that claim inside the module's own source: keyed by
hash alone, a WhatsApp module could claim a Teams event's hash first, and Teams' real
answer would be dropped as a repeat. Within its own source, the claim is within the trust
the module already has: a module trusted to say what was said in an event is trusted to
say which event it was.

An answer the station can't read gets a not-admitted decision (`AnswerUnreadable`). The
station never stops for one module's bad entry. A second answer to one event can't be
written at all (section 3).

## 2. What it reads, and how it rebuilds on start

The program keeps no file, no database and no read position. The logbook is its only
store. On every start it subscribes from the beginning to two kinds, its source's events
and its own answers:

1. **Replay.** For each `<source>-event`, in log order, it steps the translator's state.
   It steps every event, answered or not. A translator's state comes from its input, and
   not only from what it admitted: Teams learns Entra ids from any event that names one
   (`TeamsEventTranslatorState`), and Slack remembers the bot's own posts, which it never
   admits (`SlackEventTranslatorState`). So state can't be rebuilt from the module's
   answers alone. (WhatsApp's could: `WhatsAppMessageAuthors` only remembers authors of
   messages it admitted. But the runner is for every module.)
2. **Matching.** Each `<source>-translated` entry read marks its event answered.
3. **Caught up.** Both kinds come through one subscription, in the logbook's one order,
   and the subscription's `CaughtUp` item is the boundary: every entry before it is
   replay, every entry after it is live. At that point the events with no answer must be
   a suffix of the events: the program writes in log order and waits for each write's
   acknowledgement before the next. An unanswered event followed by an answered one means
   something other than this program wrote, or the log is not what it thinks. The program
   stops and says so; it does not guess.
4. **Answer the suffix**, in order, then **follow live**: each new event is stepped and
   answered as it arrives.

A step that throws, or a relayed body the translator can't read, is answered
`{"case": "event-unreadable"}` and the state is left as it was before that event. It is
never a crash: a program that crashed on one event would replay the whole logbook on every
restart and crash again at the same place. The station decides it not admitted and logs it
at ERROR. It is a third case beside a translation and nothing-to-admit, because "this body
couldn't be read" is not "this body holds nothing to admit".

**Redelivery** moves with the stepping. Today the station discards the state a step
returns when the event translates to an (address, key) already seen
(`_TranslatorWithState` in `service/lib/src/run.dart`), so a redelivery never steps state
back past an edit. The runner keeps exactly that rule, since it is now the one stepping
state. The station keeps its own admission rule on (address, key) (`DuplicateEvent`), which
is about admission, not state.

**Why no read position.** The logbook client can resume from an entry
(`LogbookReader.subscribe(from:)`). A program that resumed would have to store its state
as well as its position, and keep the two in step with the log across crashes. That is a
second store that can disagree with the log. Replay costs one pass of the program's own
two kinds per start, and the reader table (below) means it reads only those. That cost
grows with the logbook, and it is bounded: a logbook lives until the next breaking
upgrade, which starts a new one (section 5).

## 3. One answer per event, held by the logbook

On replay the program recomputes a translation for every event, answered ones included,
and writes only for the unanswered. **If a recomputed translation differs from the recorded
one, the program stops**, as it does on a gap. A difference means the module's code
changed what an event means within one logbook. Continuing would step state with the new
code beside answers the old code wrote, and the next live answer would come from a history
the station never saw. So a translator's meaning is pinned for a logbook's lifetime: a
change of meaning is a breaking upgrade, which starts a new logbook. Instances that
overlap at a restart run the same build for the same reason. The station and every module
program also lock the same docking_station_api minor, checked at deploy, so a module can't
write an answer the station is too old to read.

**An answer chains to its event**, and that makes a second answer impossible rather than
harmless (confirmed by logbook-87). The answer's previous line is its `<source>-event`
entry. is_relay writes every relayed event as the root of its own chain
(`relay_server.dart`), and the logbook lets an entry extend a chain only at its tip, so:

- The first answer becomes the event chain's tip.
- An identical retry, such as the answer sent just before a crash, landing after the
  restart, gets `refused duplicate`. An id is the hash of kind, previous line and body,
  and the body is deterministic, so the retry has the same id.
- A different second answer gets `refused not-tip <first answer's id>`.
- An answer naming an entry the logbook doesn't hold gets `refused unknown`, so a module
  can't claim a hash that names no event.

The logbook holds at most one answer per event by itself. The race where a program sends an
answer, dies before the acknowledgement, and answers again after restarting can't produce a
second answer, and the station's `AnswerRepeated` has nothing left to catch. The answer
uses the previous line, never `attaching:`: an event's chain has no trajectory, and an
attachment to an unowned parent is refused `parent-unowned`.

How the runner reads each refusal:

- `refused duplicate`: its own answer is already there. That is the acknowledgement.
- `refused not-tip`, naming an answer of its own kind whose body equals what it computed:
  already answered, by an earlier run of the same build.
- `refused not-tip` naming anything else stops the program loudly. That covers an answer
  of its own kind with a different body, which is the replay stop above arriving late. It
  also covers a tip of another kind, or a tip it can't read. Under the reader table, a
  program may read only its own two kinds, so an entry it can't read is the logbook saying
  "not yours".

**Open hole: the tip rule doesn't check kinds.** Another source's module could write its
own answer on a `whatsapp-event` id and take the tip. Two things narrow this:
- A squatter needs a `reads:` grant on `whatsapp-event` to learn an event's id at all.
- The squatter doesn't block the real answer, which could still be written after it
  (logbook-87's correction).

The runner never writes after a tip that isn't its own, though: such a tip stops it
(above). So an answer's event is always its previous line, and the station never has to
check a previous's kind (it can't read one) or walk a chain to its root. A squatted event
stays unanswered until the fix lands, and the unanswered-event watcher (section 4) sees
it. The station decides the squatter as whatever its own kind says. The fix is a logbook
rule, `extends: <kind> <root kind…>`, saying which kind may extend a chain whose root is
which kind. That is Nick's call, and logbook-87 is putting it to him.

The suffix check in section 2 holds throughout: a refused retry adds nothing, so it can
never create a gap. The check stays about gaps only.

## 4. Who may read and write what

Each program runs as its own OS user:

    senders: whatsapp-translator        whatsapp-translated
    reads:   whatsapp-translator        whatsapp-event whatsapp-translated
    senders: whatsapp-linked-translator whatsapp-linked-translated
    reads:   whatsapp-linked-translator whatsapp-linked-event whatsapp-linked-translated

**The station reads only `<source>-translated`, never a relayed event.** Translation is
the boundary. A relayed body is outside input that only its module parses; the station
read raw bodies before only because it ran the translators itself. A decision names the
answer's entry (station doc, section 3).

Today the station used the events for two things, and neither needs a body:

- **Seeing an event with no answer.** That is a health check, not admission. The module
  stops loudly on a gap (section 2), but a module that is down reports nothing. Who
  watches is Nick's call. The check they need: every event has a decodable answer, the
  unanswered events are a suffix younger than a stated bound, and any `AnswerUnreadable`
  or `event-unreadable` pages someone. Comparing counts is the wrong check, since
  duplicates and an all-unreadable source both fool it.
- **Deciding only events after the station's start entry.** That filter goes: the station
  decides every answer in the logbook. It served two things that are gone: a translator
  learning state from pre-start events (state lives in the module now), and a station
  joining a logbook that already had history (each breaking upgrade starts a fresh
  logbook, and the start entry is written at setup). Kept on the answer's position, it
  would lose a message: a module answering in the setup seconds before the start entry
  would have that answer ignored, and the module would never answer it again.

  One case the filter used to cover is Nick's call: a source added to a logbook that has
  been running for months would answer its whole archive, and the station would decide it
  all. Either sources change only with a new logbook, which removes the case, or a module
  answers the events from before its own first start as not admitted.

The source set lives in three places: the station's configuration, the module's sender
line, and the station's reads grant. The station can't read its own grant, so a deploy
check confirms the three agree, beside the existing `subscribed_kinds` check.

is_logbook_client 0.9.0 says is_logbook 0.7.0 already
checks readers against `reads:` lines, which is what
https://github.com/intersyntactic/logbook/issues/31 asks for. Whether that issue is
now closed by 0.7.0, and whether the deployed logbook is 0.7, is for the logbook session to
say. Until then, a program can read every kind, and nothing here relies on it not doing
so.

## 5. A breaking upgrade

A breaking upgrade starts a new logbook, and nothing reads the old one (AGENTS.md: no
backward compatibility). So a program starts from empty state, and the new logbook holds
none of the old events to replay. What that costs, per module:

- **WhatsApp:** a reply quoting a message from before the upgrade names its author as
  unknown (`UnknownAuthor`), which the translator already handles.
- **Slack:** a reaction to a bot post from before the upgrade is not read as a verdict.
- **Teams:** a person's Entra id is unknown until they next send something that names it.

None of these loses an event or admits a wrong one; each loses context across the line.
Carrying state over would mean the new logbook's first entry is a snapshot written by the
old version and read by the new, which is the migration AGENTS.md rules out. Nick has
ruled these costs acceptable (6 Dec).

## Open questions for the temper

1. The runner is a package of its own, not part of docking_station_api: it needs the
   logbook client, and a vocabulary that every module and the station depend on shouldn't
   pull in a client (docking-station-20 and this module agree). What remains open is its
   name and which session owns it.
2. github-relay-f9's task 26 is settling the entry format, reader access and where a module
   keeps its read position. This proposal answers the last one with "nowhere", and should
   be checked against what task 26 decides.
3. Settled: an answer chains to its event, and the logbook holds one answer per event
   (section 3, confirmed by logbook-87). Still open: a logbook rule on which kind may
   extend which, so another source's module can't take an event's tip.
4. The reply-writer side (airlock-60's task 132) is the same shape in the other direction,
   and waits on Nick's task 201 (whether a reply is sealed after a partial post) and on
   airlock_api's typed-Allow 0.32.0. It is not covered here.
