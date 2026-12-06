# A translator as a program: the module side of the runtime-module wire

Status: proposal, not built. The module side of the runtime-module design; the station
side is https://github.com/intersyntactic/docking_station/pull/99. Round 1 of the joint
/design-temper returned RECAST (4 of 4), and its folds and Nick's rulings of 6 Dec are in
both docs. Round 2 is next. Nothing is built on this wire until a round returns SOUND.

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
    {"case": "before-module-started"}   (section 4)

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
https://github.com/intersyntactic/docking_station/pull/99) reads each answer's event from
its previous line, and its decision names the answer's entry. The answer's kind, vouched
for by the sender table, says its source. The logbook, not the station, holds one answer
per event (section 3).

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

**One step per event.** An event is stepped exactly once per run. During replay, the
translation each step returns is kept with its event until caught up. For an unanswered
event, that kept translation is what the program writes. It never steps the event again to
get it, since stepping twice would apply that event to the state twice. A live event is
stepped once, and that step's translation is its answer.

A relayed body the translator reports it can't read is answered
`{"case": "event-unreadable"}`, and the station decides it not admitted and logs it at
ERROR. It is a third case beside a translation and nothing-to-admit, because "this body
couldn't be read" is not "this body holds nothing to admit".

**A step that throws is a bug, not unreadable input.** The program exits with status 13,
and the unit stays failed, so Nick hears (Nick, 6 Dec). Answering a throw as
`event-unreadable` would let a translator that throws on every event write a full set of
answers, keep the watchdog fed and admit nothing, all while looking healthy. `step` is a
pure function: it takes an unchangeable state and returns a new one, so a step that
throws has changed nothing.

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
change of meaning is a breaking upgrade, which starts a new logbook.

**The pin is the module package's version range** (Nick, 6 Dec). Comparing answers can't
catch every change of meaning. A new build can match every recorded answer while learning
different state (Teams' Entra ids, Slack's own posts), and its next live answer then comes
from a fork. So setup records each source's module version range in the logbook, as a
caret range such as `is_whatsapp_module ^0.1.0`. On start, a program whose package version
is outside that range exits 11.

The range follows semver's existing rule. A changed translation is a breaking change for
the station, so it gets a breaking bump, which falls outside the range and needs a new
logbook. A patch, such as a relay fix that touches no translation, stays inside the range
and runs on. Pinning the exact version would make every release, patches included,
restart the whole system on a fresh logbook. whatsapp_module moves to 0.1.0 before it
ships as a program, since in 0.0.x every bump counts as breaking. The answer comparison
stays as the backstop for a change of meaning released as a patch. Instances that overlap
at a restart are inside the same range for the same reason. The station and every module
program also lock the same docking_station_api minor, checked at deploy, so a module can't
write an answer the station is too old to read. At run time the runner also decodes each
answer body with the shared decoder before sending it, and exits if that fails (status 14,
section 4). An answer the station couldn't read is caught before it is written, not after.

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

**Which kind may extend which: the `extends:` rule, a prerequisite.** The tip rule alone
checks no kinds. Two things go wrong without a kind rule:
- Another source's module could answer a `whatsapp-event` and take its tip.
- A second answer could extend the first (event, then answer, then another answer). Its
  previous is the first answer, not the event, so the station would decide it as a
  fresh answer.

The logbook closes both with a table line keyed on the **previous entry's kind**
(Nick, 6 Dec):

    extends: whatsapp-translated whatsapp-event

A `whatsapp-translated` entry may extend only a `whatsapp-event`. No line names
`whatsapp-translated` as something to extend, so nothing may extend an answer: an answer
is the end of its chain. This generalises a rule the logbook already hard-codes for the
airlock (an outcome extends a decision's chain and nothing else).

Like the airlock's rule, it holds from a logbook's first entry. **This wire ships only on a
logbook created with the rule**, so a squat or a grandchild answer can never be written,
and the station can rely on "an answer's event is its previous line" without checking.
The runner still exits 12 on a tip that isn't its own: with the rule in force, that means
the logbook is not what this design assumes.

The suffix check in section 2 holds throughout: a refused retry adds nothing, so it can
never create a gap. The check stays about gaps only.

## 4. Who may read and write what

Each program runs as its own OS user:

    senders: whatsapp-translator        whatsapp-translated
    reads:   whatsapp-translator        whatsapp-event whatsapp-translated whatsapp-translator-started
    senders: whatsapp-linked-translator whatsapp-linked-translated
    reads:   whatsapp-linked-translator whatsapp-linked-event whatsapp-linked-translated whatsapp-linked-translator-started
    extends: whatsapp-translated        whatsapp-event
    extends: whatsapp-linked-translated whatsapp-linked-event

Setup's user sends the `-translator-started` markers and the recorded version range
(section 4, below; section 3).

**The station reads only `<source>-translated`, never a relayed event.** Translation is
the boundary. A relayed body is outside input that only its module parses; the station
read raw bodies before only because it ran the translators itself. A decision names the
answer's entry (station doc, section 3).

Today the station used the events for two things, and neither needs a body:

- **Seeing an event with no answer.** That is a health check, not admission. The module
  stops loudly on a gap (section 2), but a module that is down reports nothing. Nick's
  ruling (6 Dec): systemd watches, and a failure pings Nick through the enspyr-infra
  Telegram bot (the alert itself is for Nick and infra to settle). Each module program
  runs as a systemd unit:
  - A crash restarts it (`Restart=on-failure`).
  - A deliberate stop exits with its own status, listed in `RestartPreventExitStatus=`, so
    the unit stays failed rather than replaying the logbook in a loop. Each stop has its own
    status, so the alert can say which it was:
    - **10, a gap:** an unanswered event before an answered one (section 2).
    - **11, a changed translation:** its package version is outside the logbook's recorded
      range, or an answer differs on replay, or a same-kind tip has a different body
      (section 3).
    - **12, a foreign tip:** a tip of another kind, or one the program can't read (section 3).
    - **13, a step that threw:** a bug in the translator (section 2).
    - **14, an answer that doesn't decode:** the body it built fails the shared decoder
      (section 3).

    The runner holds these as an enum, so each status is defined in one place.

  Every intersyntactic unit sets `OnFailure=notify-failure@%n.service`, and a small
  notifier sends the unit name and exit status through the bot (infra-a5's starting shape,
  infra task 176). A deliberate stop counts as failed to systemd, so it reaches Nick too,
  which is the point.
  - A hang is caught by `WatchdogSec=`, which the runner keeps fed while it reads.

  A failed unit is the alert. This doesn't cover a module that runs but was never
  configured, or whose reads grant is wrong. Catching that needs a watcher that reads both
  events and answers, with the check: every event has a decodable answer, the unanswered
  events are a suffix younger than a stated bound, and any `AnswerUnreadable` or
  `event-unreadable` pages someone (comparing counts is the wrong check, since duplicates
  and an all-unreadable source both fool it). That watcher is a later improvement, not a
  prerequisite.
- **Deciding only events after the station's start entry.** That filter goes: the station
  decides every answer in the logbook. It served two things that are gone: a translator
  learning state from pre-start events (state lives in the module now), and a station
  joining a logbook that already had history (each breaking upgrade starts a fresh
  logbook, and the start entry is written at setup). Kept on the answer's position, it
  would lose a message: a module answering in the setup seconds before the start entry
  would have that answer ignored, and the module would never answer it again.

  One case the filter used to cover: a relay that recorded for months before its
  translator first ran would leave an archive, and without a filter the station would
  decide all of it, so the bot would answer months-old messages. It is not solved by a
  fresh logbook per source, since that would wipe every other source's state to add one
  (Nick, 6 Dec).

  The fix is a `<source>-translator-started` marker: a root entry with a fixed body that
  means "this source is configured". **Setup writes it, never the module** (Nick, 6 Dec).
  For the sources a logbook starts with, setup writes the markers as the logbook's first
  entries. A source added later gets its marker from the add-source step, before its relay
  may write. A program that finds no marker for its source waits for one. Every event
  before the marker in log order is answered `{"case": "before-module-started"}`, which
  the station decides not admitted. The program still steps its state through those
  events, so it learns from a backlog without acting on it. It is a separate case, not
  nothing-to-admit, because those events may well hold something to admit.

  Setup, not the module, because on a fresh logbook every module is on its first run. If
  each module wrote its own marker when it first started, anything relayed before then
  would be dropped, with every check passing. The marker's bytes never change, so a second
  copy gets `refused duplicate`. "Before the marker" is a fixed fact of the log, so every
  replay computes the same answers. Setup's user, not the module's, sends the marker's
  kind.

The source set has four homes:
- the station's configuration;
- each module's sender line;
- the station's `reads:` grant;
- each module's own `reads:` grant.

A check that they agree is the wrong shape, because it finds a disagreement after it is
deployed. Instead, one manifest, which lists each source with its kinds, generates all
four, so they can't disagree. Infra owns it, since infra writes the logbook's tables and
the units.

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
   (section 3, confirmed by logbook-87). The `extends:` rule, keyed on the previous
   entry's kind, is a prerequisite: this wire ships only on a logbook created with it
   (Nick, 6 Dec).
4. The reply-writer side (airlock-60's task 132) is the same shape in the other direction,
   and waits on Nick's task 201 (whether a reply is sealed after a partial post) and on
   airlock_api's typed-Allow 0.32.0. It is not covered here.
