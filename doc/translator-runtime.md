# A translator in its own process: the translator wire

Status: proposal, not built. The station side is
https://github.com/intersyntactic/docking_station/pull/99. The joint /design-temper ran
three rounds, each RECAST (4 of 4) with no finding against the frame. The folds of all
three, and Nick's rulings of 6 Dec, are in both docs. Three RECASTs do not make SOUND, so
the design is provisional; what it needs before anything is built on this wire is in
"Open questions" at the end. On 7 Dec Nick chose the deploy chain (section 6), pinning the
exact build each deploy writes, over a new logbook per translator fix.

This doc describes the runner, which intersyntactic owns, as well as what whatsapp_module
supplies to it. The runner's sections move to the is_relayed_event_translator_runner repo
once it exists.

## What changes

Today the docking station compiles each supplier's translator in
(`service/lib/src/compiled_in_translators.dart`). It reads every `<source>-event` entry,
calls `TranslatesRelayedEvents.step`, keeps each translator's state in memory, and decides
admission. Every breaking release of a supplier is therefore a release of the station.

A module is not a program. It supplies things: translators, and sometimes programs of
its own, such as a relay (Nick, 8 and 9 Dec). After this change, intersyntactic runs each
supplied translator in its own process, which only reads and writes the logbook. The
station reads what that process wrote and imports no supplier. whatsapp_module supplies
two translators, one per source, so intersyntactic runs two translator programs:

| Translator program | Reads | Writes |
|---|---|---|
| WhatsApp Cloud (`WhatsAppEventTranslator`) | `whatsapp-event`, `whatsapp-translated` | `whatsapp-translated` |
| WhatsApp linked (`LinkedEventTranslator`) | `whatsapp-linked-event`, `whatsapp-linked-translated` | `whatsapp-linked-translated` |

Each program is a few lines: one supplied translator handed to the runner,
is_relayed_event_translator_runner, at the supplier's published version. Intersyntactic
writes and builds those few lines; they never live in a supplier's repo, and no supplier
depends on the runner. A supplier depends only on the contract,
is_relayed_event_translation_vocabulary: `TranslatesRelayedEvents`, `StepTaken`, the
translated event, and the answer's encode and decode. The station depends on it too, so
only a breaking change to the contract moves both sides. Every supplier that implements
the interface today (Teams, Slack, GitHub, WhatsApp) gets its translators run the same
way, and the stepping loop leaves the station in one move rather than four copies.

## 1. What it writes: one answer per relayed event

For every `<source>-event` entry, exactly one `<source>-translated` entry, whose previous
line is that event (section 3). Its body names the build that wrote it (section 6) and
one outcome:

    {"build": "sha256:<hex>", "translated": <encodeTranslatedEvent(...)>}
    {"build": "sha256:<hex>", "case": "nothing-to-admit"}
    {"build": "sha256:<hex>", "case": "event-unreadable"}
    {"build": "sha256:<hex>", "case": "before-translator-started"}   (section 4)

- `build` says which build answered, so the runner never has to work that out from where
  the answer sits in the log (sections 3 and 6). The station reads it as part of the
  answer and decides by the outcome alone.
- The body doesn't name its event. The station reads the event from the answer's previous
  line (`Entry.previous`), which the logbook checked, so no second copy of the link can
  disagree with the first.
- `translated` reuses the wire the contract already has (`encodeTranslatedEvent`, the
  form an `event-admitted-to-mission` entry carries), so there is no second encoding of a
  translated event. It moves from docking_station_api into
  is_relayed_event_translation_vocabulary with the rest of the contract.
- **Nothing-to-admit is written too.** If only admissible events were written, the station
  could not tell "translated to nothing" from "not translated yet", or from a translator program
  that has stopped. An answer for every event makes the gap visible: an event with no
  answer, after the program has caught up, means the program is down or stuck.
- The kind carries the source. The sender table lets one user write each
  `<source>-translated` kind, so who wrote an answer vouches for its source, just as
  `<source>-event` does for relayed events.

The station side (docking-station-20's half,
https://github.com/intersyntactic/docking_station/pull/99) reads each answer's event from
its previous line, and its decision names the answer's entry. The answer's kind, vouched
for by the sender table, says its source. The logbook, not the station, holds one answer
per event (section 3).

An answer the station can't read gets a not-admitted decision (`AnswerUnreadable`). The
station never stops for one translator's bad entry. A second answer to one event can't be
written at all (section 3).

## 2. What it reads, and how it rebuilds on start

The program keeps no file, no database and no read position. The logbook is its only
store. On every start it subscribes from the beginning to four kinds: its source's
events, its own answers, its source's `<source>-translator-started` marker (section 4),
and its source's `<source>-translator-deployed` entries (section 6).

0. **The chain.** The marker says where the source starts, and each deploy entry after it
   names the exact build in force from there (section 6). The build in force is the one
   in the last deploy entry read. A second `<source>-translator-started` entry is a
   second root with different bytes (identical bytes would be `refused duplicate`), so it
   stops the program with 11: one source cannot have two start positions. A chain entry
   the program can't read, or a hole on the chain, stops it with 12 (section 6).
1. **Replay.** For each `<source>-event`, in log order, it steps the translator's state.
   It steps every event, answered or not. A translator's state comes from its input, and
   not only from what it admitted: Teams learns Entra ids from any event that names one
   (`TeamsEventTranslatorState`), and Slack remembers the bot's own posts, which it never
   admits (`SlackEventTranslatorState`). So state can't be rebuilt from the program's
   answers alone. (WhatsApp's could: `WhatsAppMessageAuthors` only remembers authors of
   messages it admitted. But the runner is for every translator.)
2. **Matching.** Each `<source>-translated` entry read marks its event answered, after
   the comparison in section 3.
3. **Caught up.** All four kinds come through one subscription, in the logbook's one order,
   and the subscription's `CaughtUp` item is the boundary: every entry before it is
   replay, every entry after it is live. At that point:
   - the program exits 11 unless the last deploy entry names its own build;
   - it exits 16 if an answer bearing its own build differed from what it computed
     (section 3);
   - the events with no answer must be a suffix of the events: the program writes in log
     order and waits for each write's acknowledgement before the next. An unanswered event
     followed by an answered one means something other than this program wrote, or the
     log is not what it thinks. The program stops with 10 and says so; it does not guess.
4. **Answer the suffix**, in order, then **follow live**: each new event is stepped and
   answered as it arrives. **Nothing is written before the marker has been seen.** Events
   stepped before it keep their order and get their answers once it arrives. A program
   that has caught up and still has no marker exits 15 after a minute (section 4):
   setup writes every marker before any relay or translator unit starts, so a missing marker
   means the source was never configured, its kind is mistyped, or its reads grant is
   wrong. A deploy entry that arrives live, naming another build, changes nothing for the
   running program: it keeps answering, under its own build, until the deploy step
   restarts its unit on the new build (section 6). Exiting on it would leave the source
   silent, with nothing to page, if the step died before restarting the unit.

**One answer function.** An event's answer is one function of three things: what its
step returned, whether the event comes before the marker in log order, and the program's
own build. Before the marker, the outcome is `before-translator-started` whatever the step
returned. After it, the step's result decides: a translation, nothing-to-admit, or
event-unreadable. Every answer carries the build. The bytes this function produces are
the only answer bytes there are: the program keeps
them, writes them, and compares them with a recorded answer (section 3). There is no
second producer whose output has to agree with the first.

**One step per event.** An event is stepped exactly once per run. During replay, each
step's result is kept with its event until that event's answer is read and compared, and
then released (section 3 says which answers are compared), so
replay holds only the unanswered events, not the whole history. For an unanswered event, the answer built from that kept result is what the
program writes. It never steps the event again to get it, since stepping twice would apply
that event to the state twice. A live event is stepped once, and that step's result gives
its answer.

**Unreadable is a step outcome.** `TranslatesRelayedEvents.step` gains a third result
beside a translation and nothing-to-admit: "I can't read this body". That result, and
only that result, is answered `{"case": "event-unreadable"}`; the station decides it not
admitted and logs it at ERROR. It is its own case because "this body couldn't be read" is
not "this body holds nothing to admit". The interface change reaches every supplier that
implements `step` (station doc, section 7).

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
four kinds per start, since it subscribes to only those, and the reader table (below)
limits it to its supplier's kinds. That cost
grows with the logbook, and it is bounded: a logbook lives until the next breaking change
to the station or the wire, which starts a new one (section 5). A deploy (section 6) does
not start one, so a logbook now outlives translator fixes, and replay grows with it.

## 3. One answer per event, held by the logbook

On replay the program recomputes the answer for every event, answered ones included, with
the one answer function of section 2, and writes only for the unanswered. It compares
answers, never raw translations: a pre-marker event's recorded answer is
`before-translator-started`, and comparing it with the event's translation would stop an
unchanged build on its next start. An answer read before the marker has been seen cannot
have come from this program, which writes nothing before then, so it stops the program
with 11.

**The program compares only the answers its own build wrote.** Every answer names its
build (section 1). An answer bearing another build that this source's deploy chain names
was written by that build and stands: it marks its event answered and is never compared,
wherever it sits in the log, even after a deploy entry. An answer whose `build` is
missing, or names no build on this source's chain, can't be accounted for, and stops the
program with 12. An answer bearing this program's own build must equal what it computes
now. A difference means the same build gave two answers to one input, so the translator
is not deterministic, and the program exits 16, whether it meets the answer in replay or
live. A build that comes back after a rollback is compared against every answer it ever
wrote.

The `build` an answer carries is the sha256 of the program's executable file, computed
once at start and never taken from the chain. The logbook vouches for the OS user that
sent an answer, not for the executable, so any process running as the supplier's user could
write any `build`. That is the same trust boundary as the answer itself: the sender table
names users, and a supplier's user runs only its translators (section 4).

A `build` has exactly one written form: `sha256:` followed by 64 lowercase hex digits
(`^sha256:[0-9a-f]{64}$`), in answers and deploy entries alike. Anything else fails to
parse rather than being normalised, because the runner compares builds as equal strings,
and one hash written two ways would read as two builds.

**The pin is the exact build** (Nick, 7 Dec). Comparing answers can't catch every change
of meaning: a new build can match every recorded answer while learning different state
(Teams' Entra ids, Slack's own posts), and its next live answer then comes from a fork. A
version range can't catch that either, since it lets a patch run unrecorded. So every
deploy writes a deploy entry naming the sha256 of the executable it puts in force (section 6),
and at `CaughtUp` a program whose own executable hashes to anything else exits 11. Every change of code is then a recorded deploy, written by the deploy itself,
and no person has to judge whether a release changed meaning. The program checks its
build before it answers anything (section 2), so a build that isn't in force has no path
to writing an answer. The marker carries no build (section 6).

An exact pin costs one deploy entry per deploy, written by the deploy, not a new logbook
per release. The station and every translator program also lock the same
is_relayed_event_translation_vocabulary minor. The manifest pins that one minor, and the
deploy refuses a build made against any other (section 6), so no single deploy can leave
a translator writing an answer the station is too old to read. At run time the runner also decodes each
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
- An answer naming an entry the logbook doesn't hold gets `refused unknown`, so a translator
  can't claim a hash that names no event.

The logbook holds at most one answer per event by itself. The race where a program sends an
answer, dies before the acknowledgement, and answers again after restarting can't produce a
second answer, and the station's `AnswerRepeated` has nothing left to catch. The answer
uses the previous line, never `attaching:`: an event's chain has no trajectory, and an
attachment to an unowned parent is refused `parent-unowned`.

How the runner reads each refusal:

- `refused duplicate`: its own answer is already there. That is the acknowledgement.
- `refused not-tip`, naming an answer of its own kind: read it. If it bears another
  build, that build answered first (an old build's last write can land after the deploy
  that replaced it) and its answer stands. If it bears this build and equals what it
  computed, an earlier run of this build answered. Either way the event is answered.
- `refused not-tip` naming an answer of its own kind that bears this build with a
  different body stops the program with 16: the comparison above, arriving late. One
  that bears a build this source's chain doesn't name stops it with 12.
- `refused not-tip` naming a tip of another kind, or a tip it can't read, stops the
  program with 12. Under the reader table, a
  program may read only its supplier's kinds, so an entry it can't read is the logbook
  saying "not yours". A tip of a sibling source's kind is readable, but it is still
  another kind, so it stops the program too.
- `refused kind-may-not-follow` (the `extends:` rule, below) stops the program with 12. The
  runner only ever extends its own source's event, so on a logbook with the right table
  this can't happen; it means the table is not the one this design assumes.
- `refused hole <id>`: the event's chain is cut by a lost entry. The program stops with
  12 too; healing a hole is the logbook operator's job, not a translator's.

**Which kind may extend which: the `extends:` rule, a prerequisite.** The tip rule alone
checks no kinds. Two things go wrong without a kind rule:
- Another source's translator could answer a `whatsapp-event` and take its tip.
- A second answer could extend the first (event, then answer, then another answer). Its
  previous is the first answer, not the event, so the station would decide it as a
  fresh answer.

The logbook closes both with a table line keyed on the **previous entry's kind**
(Nick, 6 Dec):

    extends: whatsapp-translated whatsapp-event

A `whatsapp-translated` entry must have a previous, and that previous must be a
`whatsapp-event`. So the rule refuses three entries:
- an answer that extends another source's event;
- an answer that extends an answer;
- an answer with no previous at all (a translated root), which the station would read
  with no event: a kind on the left of an `extends:` line may be a root only if the line
  lists `-`.

No line lets anything extend a `whatsapp-translated`, so an answer ends its chain. That
blocks nothing the station does: a station decision's previous is the station's last
decision or its start entry (`service/lib/src/run.dart`), never the answer it decides,
which the decision names in a body field (station doc, sections 3 and 4). The rule
generalises one the logbook already hard-codes for the airlock (an outcome extends a
decision's chain and nothing else). The table is deny by default, so the station's and the
airlock's own chains need their lines too, listed in the station doc, section 4.

Like the airlock's rule, it holds from a logbook's first entry. **This wire ships only on a
logbook created with the rule**, so a squat or a grandchild answer can never be written,
and the station can rely on "an answer's event is its previous line" without checking.
The runner still exits 12 on a tip that isn't its own: with the rule in force, that means
the logbook is not what this design assumes.

The suffix check in section 2 holds throughout: a refused retry adds nothing, so it can
never create a gap. The check stays about gaps only.

## 4. Who may read and write what

Each translator program runs in its own process, and every translator a supplier
supplies runs as that supplier's one OS user (Nick, 9 Dec). Trust follows who wrote the
code. whatsapp_module's two translators both run as `whatsapp-module`:

    senders: whatsapp-module whatsapp-translated whatsapp-linked-translated
    reads:   whatsapp-module whatsapp-event whatsapp-translated whatsapp-translator-started whatsapp-translator-deployed whatsapp-linked-event whatsapp-linked-translated whatsapp-linked-translator-started whatsapp-linked-translator-deployed
    extends: whatsapp-translated        whatsapp-event
    extends: whatsapp-linked-translated whatsapp-linked-event
    extends: whatsapp-translator-deployed        whatsapp-translator-started whatsapp-translator-deployed
    extends: whatsapp-linked-translator-deployed whatsapp-linked-translator-started whatsapp-linked-translator-deployed

The supplier's user sends only `-translated` answers. Setup's user (`logbook-setup`)
sends the `-translator-started` markers (below). The deploy's user
(`deploys-translators-for-operator`) sends the `-translator-deployed` entries, and reads
its sources' markers and deploy entries (section 6). So a supplier never chooses where
its source starts or which of its builds runs.

A relay a supplier ships, such as whatsapp_module's Cloud relay, does not run as the
supplier's user. It keeps a user of its own (`<relay user> <source>-event`), because it
faces the internet: a relay may record events and nothing else, so a compromised relay
can't write an answer the station would act on.

What one user per supplier gives up: the two WhatsApp translators can each read and
write the other's kinds. A Cloud translator could answer a linked event. The `extends:`
lines still pin each answer kind to its own source's events, and a refused write still
stops the program (section 3). This weakens isolation only between translators of the
same author, which Nick accepted (9 Dec). Isolation between suppliers is unchanged.

**Setup runs before anything that writes.** The logbook accepts writes from the moment it
starts, before setup has written anything, so an ordering rule has to hold the window
shut. Setup is a one-shot systemd unit that exits once the station's start entry and every
marker are acknowledged. Every relay unit and every translator unit has `After=` and
`Requires=` on it, so no relayed event can land before its source's marker. The add-source
step is the same: a one-shot unit that writes the new marker, which the new relay's unit
requires.

Setup runs again after every reboot, against a logbook it has already set up, so it must
be safe to run twice. It reads `refused duplicate` as "already written", just as the
runner does (section 3). The logbook calls an entry a duplicate only when its bytes are
identical, header included (`<kind>\n<previous>\n<body>`), so each marker must meet two
conditions:
- it starts its own chain: its previous is `-`, never the logbook's current tip, which
  differs from one run to the next;
- its body is a pure function of the manifest: no time, nonce or run id, and encoded by
  one `toJson` with fixed key order and spacing.

Then rerunning setup without changing the manifest gets a duplicate for each marker. A
marker is a root, though, so the logbook would accept one with different bytes as a
second root, and that entry could never be removed: the translator would exit 11 on every
start until the logbook was replaced. **The logbook refuses it: a `once:` line, a second
prerequisite beside `extends:`** (Nick, 6 Dec; both ship in is_logbook 0.10.0):

    once: docking-station-set-up whatsapp-translator-started whatsapp-linked-translator-started

The logbook accepts at most one entry of each kind a `once:` line names, from any writer
by any path, and refuses a second as `refused once-kind-again`, which names no entry.
Setup's user stays write-only. Identical bytes are answered `refused duplicate` before the
`once:` check, so `once-kind-again` always means different bytes. While the logbook has a
hole (an entry whose bytes or kind it has lost), a write of a `once:` kind is answered
`refused hole <id>`, so a lost marker can't let a second one in. Resending the hole's own
bytes heals it, so setup resending a marker whose bytes were lost repairs the logbook
rather than being refused. infra's writer runs setup in an `ensure` mode (is_logbook
0.10.0 carries both rules):
- written, `refused duplicate`, or a healed hole: done;
- `refused once-kind-again`: fail the unit, because the manifest no longer matches the
  marker already written, and a marker never changes;
- `refused hole`: fail the unit; another entry's bytes must be resent to heal it first;
- a result it never heard: write again, since a retry lands or comes back as a duplicate.

Fixing a failed setup means reverting the manifest; a second root could never have been
fixed. The runner's stop on a second marker (status 11, section 2) stays, as exit 12
does: on a logbook with the rule, it means the logbook is not what this design assumes.
The same line answers infra's long-open "a second start entry must be refused". The unit
also sets
`RemainAfterExit=yes`, so it stays active after it exits, and a relay or translator unit
restarting between reboots doesn't run it again.

**The station reads only `<source>-translated`, never a relayed event.** Translation is
the boundary. A relayed body is outside input that only its translator parses; the station
read raw bodies before only because it ran the translators itself. A decision names the
answer's entry (station doc, section 3).

Today the station used the events for two things, and neither needs a body:

- **Seeing an event with no answer.** That is a health check, not admission. A translator
  program stops loudly on a gap (section 2), but one that is down reports nothing. Nick's
  ruling (6 Dec): systemd watches, and a failure pings Nick through the enspyr-infra
  Telegram bot (the alert itself is for Nick and infra to settle). Each translator program
  runs as a systemd unit, started by systemd and never by the station:
  - A crash restarts it (`Restart=on-failure`).
  - A deliberate stop exits with its own status, listed in `RestartPreventExitStatus=`, so
    the unit stays failed rather than replaying the logbook in a loop. Each stop has its own
    status, so the alert can say which it was:
    - **10, a gap:** an unanswered event before an answered one (section 2).
    - **11, not the build in force:** its executable isn't the build the last deploy entry
      names, including any launch that isn't the deployed executable (sections 2 and 6).
    - **12, not the logbook this design assumes:** a tip of another kind, one the program
      can't read, `refused kind-may-not-follow`, `refused hole` on its event's chain, or a
      marker or deploy entry it can't read, decode or match to the marker's supplier, or an
      answer whose `build` is missing or names no build on this source's chain (sections 3
      and 6).
    - **13, a step that threw:** a bug in the translator (section 2).
    - **14, an answer that doesn't decode:** the body it built fails the shared decoder
      (section 3).
    - **15, no marker:** caught up, and still no `<source>-translator-started` a minute
      later (section 2).
    - **16, not deterministic:** an answer bearing its own build differs from what it
      computes now, so one build answered one input two ways (section 3).

    Status 11 also covers a second marker for one source, and an answer read before the
    marker (sections 2 and 3).

    The runner holds these as an enum, so each status is defined in one place.

  Every intersyntactic unit sets `OnFailure=notify-failure@%n.service`, and a small
  notifier sends the unit name and exit status through the bot (infra-a5's starting shape,
  infra task 176). A deliberate stop counts as failed to systemd, so it reaches Nick too,
  which is the point.
  - A hang is caught by `WatchdogSec=`. The runner's loop waits for the next subscription
    item with a timeout shorter than the watchdog's, and feeds the watchdog on every pass:
    after each event it steps, each write acknowledgement, and each idle timeout. A write
    awaiting its acknowledgement has its own timeout. So a long replay and a quiet source
    both keep it fed, and only a loop stuck inside a step or a write stops feeding it.
    Fed only on progress, a healthy translator on a quiet source would be killed and
    restarted in a loop.

  A failed unit is the alert. A translator that was never configured, or whose reads grant
  hides its marker, now fails with 15. This still doesn't cover a translator whose grant
  hides its events. Catching that needs a watcher that reads both
  events and answers, with the check: every event has a decodable answer, the unanswered
  events are a suffix younger than a stated bound, and any `AnswerUnreadable` or
  `event-unreadable` pages someone (comparing counts is the wrong check, since duplicates
  and an all-unreadable source both fool it). That watcher is a later improvement, not a
  prerequisite.
- **Deciding only events after the station's start entry.** That filter goes: the station
  decides every answer in the logbook. It served two things that are gone: a translator
  learning state from pre-start events (state lives in the translator program now), and a
  station joining a logbook that already had history (a breaking change to the station
  starts a fresh logbook, and the start entry is written at setup). Kept on the answer's
  position, it would lose a message: a translator answering in the setup seconds before the
  start entry would have that answer ignored, and would never answer it again.

  One case the filter used to cover: a relay that recorded for months before its
  translator first ran would leave an archive, and without a filter the station would
  decide all of it, so the bot would answer months-old messages. It is not solved by a
  fresh logbook per source, since that would wipe every other source's state to add one
  (Nick, 6 Dec).

  The fix is a `<source>-translator-started` marker: a root entry that means "this source
  is configured from here", with a fixed body naming its supplier:
  `{"supplier": "is_whatsapp_module"}`. It carries no build, which the deploy chain after
  it names (section 6). **Setup writes it, never the translator** (Nick, 6 Dec). For the sources a logbook starts with,
  setup writes the markers as the logbook's first entries. A source added later gets its
  marker from the add-source step, and the unit ordering above keeps its relay from
  writing first. A program waits for its marker before it writes, and exits 15 if it
  never comes (section 2). Every event
  before the marker in log order is answered `{"case": "before-translator-started"}`, which
  the station decides not admitted. The program still steps its state through those
  events, so it learns from a backlog without acting on it. It is a separate case, not
  nothing-to-admit, because those events may well hold something to admit.

  Setup, not the translator, because on a fresh logbook every translator is on its first
  run. If each translator wrote its own marker when it first started, anything relayed before then
  would be dropped, with every check passing. A marker resent with the same bytes gets
  `refused duplicate`; one with different bytes would be a second root, which stops the
  program (section 2). "Before the marker" is a fixed fact of the log, so every replay
  computes the same answers. Setup's user, not the supplier's, sends the marker's kind.

The source set has seven homes:
- the station's `--translated-event-sources` file, a JSON list of source names that infra generates whole (config.json keeps only addressesLetIn);
- each relay's sender line (`<relay user> <source>-event`);
- each supplier's sender line;
- the station's `reads:` grant;
- each supplier's own `reads:` grant;
- each source's `extends:` lines, for its answers and its deploy entries;
- each source's marker kind on the `once:` line.

The deploy step's sender and reads lines come from the same list. A check that they
agree is the wrong shape, because it finds a disagreement after it is deployed. Instead,
one manifest, one line per source (`<source> <relay user> <supplier user> <supplier
package>`, every kind derived from the source), generates all seven, so they can't
disagree. Sources that share a supplier share its user and its sender and reads lines. Since only the
manifest writes a `<source>-event` row, each event kind has exactly one writer, and a
hand-written table that names a source kind is refused. A hand-written `extends:` line would bring back the
disagreement the manifest exists to remove, and a missing one silently refuses every
answer for its source. Infra owns it, since infra writes the logbook's tables and
the units.

is_logbook_client 0.9.0 says is_logbook 0.7.0 already
checks readers against `reads:` lines, which is what
https://github.com/intersyntactic/logbook/issues/31 asks for. Whether that issue is
now closed by 0.7.0, and whether the deployed logbook is 0.7, is for the logbook session to
say. Until then, a program can read every kind, and nothing here relies on it not doing
so.

## 5. A breaking change to the station or the wire

A breaking change to the station, the answer wire or the
is_relayed_event_translation_vocabulary minor they share starts a new logbook, and nothing
reads the old one (AGENTS.md: no backward compatibility). A release of one supplier's
translator does not: it is a deploy (section 6). On a new logbook a translator program
starts from empty state, and the logbook holds none of the old events to replay. What
that costs, per supplier:

- **WhatsApp:** a reply quoting a message from before the new logbook names its author
  as unknown (`UnknownAuthor`), which the translator already handles.
- **Slack:** a reaction to a bot post from before the new logbook is not read as a
  verdict.
- **Teams:** a person's Entra id is unknown until they next send something that names it.

None of these loses an event or admits a wrong one; each loses context across the line.
Carrying state over would mean the new logbook's first entry is a snapshot written by the
old version and read by the new, which is the migration AGENTS.md rules out. Nick has
ruled these costs acceptable (6 Dec).

## 6. Deploying a build: the deploy chain

Every deploy of a translator program records the exact build it puts in force, and from
then only that build may start for its source (Nick, 7 Dec). Every answer names the build
that wrote it (section 1). A translator fix that changes what an event means is therefore
an ordinary deploy, not a new logbook: it wipes no other supplier's state and none of the
station's history, and it needs no second answer to any event. Nobody decides whether a
release changed meaning; every change of build is recorded, so none can slip through as a
patch.

**A build is an executable file.** Intersyntactic builds each translator program (the
runner's few lines and one supplied translator, at the supplier's published version) with
`dart compile exe`. Infra deploys it the way it deploys relays: a release directory per
version, switched into force by repointing the unit, with rollback. Translators never get a
second deploy mechanism (agreed with infra-57, 9 Dec). Four things the relay pattern must
keep for translators:
- **The entry names the bytes that run.** The deploy entry's `build` is the sha256 of the
  exact executable file the unit runs, because the runner checks the chain against its
  own executable.
- **The operator's tip.** The deploy entry is written by the deploy's user against the
  chain tip the operator saw, so a stale request fails rather than rolling back.
- **Never pruned.** A release whose executable any deploy entry names stays on disk for
  the life of the logbook, so a rollback always finds it. Relay releases are pruned to the
  last few; translator releases are exempt, or only releases no deploy entry names are
  pruned (infra-57 builds this).
- **Done when the hash matches.** A deploy is done only when the running process's
  executable hashes to the build the chain's tip names.

Deploying one source can't change what another source runs, even when both come from one
supplier, as is_whatsapp_module's two translators do: each source has its own unit,
release and chain. At start the runner hashes its own executable file
(`Platform.resolvedExecutable`, symlinks resolved) once, and that hash is the `build`
every answer it writes carries; it never takes a build from the chain. A program started
any other way, such as `dart run`, hashes the Dart VM instead and exits 11. A rebuild that
produces different bytes is a different build, which is harmless: its answers carry its
own build.

**The deploy entry.** `<source>-translator-deployed`, written by the deploy's user
(`deploys-translators-for-operator`), never the supplier's:

    {"supplier": "is_whatsapp_module", "version": "0.2.3", "build": "sha256:<hex>"}

`build` is the executable's sha256. `version` is for people reading the log. Its previous is
the source's latest chain entry: the marker, or the previous deploy entry. The `extends:`
lines (section 4) let it follow only those two kinds, so it can't be a root, and the tip
rule keeps the chain a single line: two deploys written against the same tip can't both
land. The build in force is the one in the chain's last entry. The marker carries no
build: setup rewrites it after every reboot from the manifest, and `once:` would refuse it
the moment its bytes named a build that a later deploy had replaced.

**The deploy step**, one systemd unit per source, so systemd runs at most one deploy of a
source at a time. It is given a build to deploy and the chain tip the operator saw when
asking for it:
1. Stage the release (above), if it isn't there already, and check it was built against
   the is_relayed_event_translation_vocabulary minor the manifest pins. A mismatch fails
   the step with nothing written.
2. Read the source's marker and deploy entries and take the chain's tip. If the tip
   already names this build, skip step 3: an earlier run got there. If the tip is
   neither this build nor the one the operator saw, someone else deployed since: fail,
   rather than turn a stale request into an unintended rollback.
3. Write the deploy entry with that tip as its previous.
4. Reconcile the unit to the chain: point the translator unit at the release whose
   executable the chain's tip names (not the one this step was given), `reset-failed` it
   and restart it. The step is done only when the unit's running process's executable
   hashes to that build. Step 4 always runs, so a rerun after a death between steps 3 and 4 heals the
   unit.

The step unit restarts on failure until it is done. Its logbook write runs as the deploy
user, since the logbook knows writers by OS user; the release directories and the unit
changes run as root. A rollback is an explicit deploy of an older build, asked for against the
current tip.

Nothing waits for the old build to stop before step 3. The old build keeps answering after
the deploy entry lands, until step 4 restarts its unit; its answers name its own build, so
they are attributed correctly wherever they fall in the log. A write's result reads:
- `ok`, or `refused duplicate`: the same bytes are in the log, done. A retry after a lost
  acknowledgement resends the same bytes, so it comes back as a duplicate, because the
  logbook checks for identical bytes before the tip.
- `refused not-tip`: another entry took the tip. Go back to step 2.
- `refused kind-may-not-follow`, `refused hole`, or no result after retries: fail the unit.

One supplier can supply several translators: is_whatsapp_module supplies two. A deploy of
its new version runs one step per source, each on its own chain and unit, and is done only
when every one of its sources is running the build just staged. A deploy that dies part
way reruns until then.

On a new logbook, setup writes the markers and no deploy entry exists yet. Translator
units are not started by the boot graph until their source's first deploy: each is first
started by its deploy step's step 4, so a fresh logbook pages no one. After that, a
translator unit started at boot finds its deploy entry and runs. No translator is deployed
until the station it answers is running a decoder that reads `build` (section 1).

**What the runner does with it** (sections 2 and 3):
- It reads the deploy entries on its one subscription. At `CaughtUp` it exits 11 unless
  the chain's last entry names its own build.
- It compares only answers that bear its own build, and a difference exits 16: the same
  build answered one input two ways. Answers bearing other builds the chain names mark
  their events answered and stand; an answer naming no chain build exits 12.
- No event is answered twice, and the gap check is unchanged.
- A deploy entry that arrives live, naming another build, changes nothing: the program
  keeps answering until step 4 restarts its unit.
- A chain entry it can't read, a hole on the chain, a body that doesn't decode, or a
  `supplier` that differs from the marker's stops it with 12. Falling back to the last
  readable entry would let an old build answer under a deploy it can't see.
- The marker alone decides `before-translator-started`. A deploy changes the build, never the
  start position.

**What a deploy accepts.** A deploy that changes meaning is section 3's fork, accepted on
purpose and bounded to one source and to the events the old build answered:
- Answers the old build wrote stand, and so do the station's decisions on them. An event
  the old build answered keeps its old meaning, and the answer the new build would give
  is never written. Answers the station had not yet decided when the deploy landed are
  decided as written.
- The moment of a deploy is fuzzy: the old build answers events after the deploy entry
  lands, until step 4 restarts its unit. Those answers name the old build and stand
  forever like the rest, `event-unreadable` included, and the new build never compares
  them, so the event a deploy was meant to fix can still get the old answer if it arrives
  in that window. Fencing them out would need the logbook to tie write permission to the
  deploy, a larger change for a window of seconds.
- The new build steps every event from the start, so its state is what its own code
  learns from the whole history. The station's `DecidedSoFar` still holds the decisions
  the old answers became. Where the two disagree, for instance an event the old build
  admitted and the new build would answer nothing-to-admit, an edit, reaction or reply to
  that message joins two histories.
- If the build changes how an event's (address, key) is derived, the station's
  `DuplicateEvent` won't match a redelivery across the deploy with its first delivery.
- If it changes how an address or source message id is derived, an edit or reaction to a
  message from before the deploy won't find that message's trajectory in `DecidedSoFar`.
- An answer is compared only by the build that wrote it, so an old build's answers are
  checked again only if that build is deployed again.

`DecidedSoFar` is built only from the station's own decisions and never re-reads an
answer (docking-station-20 checked), so nothing else relies on an old answer keeping its
meaning. A new logbook would lose the keys, trajectories and every other supplier's state
along with the old answers. The deploy keeps them, at the costs above.

**A rollback is a forward deploy of older code.** It writes a deploy entry naming the
older build, whose release is still on disk (section 6). The older build is compared against every answer
it wrote before, so a rollback can't hide its non-determinism. It does not undo anything: answers, decisions, keys and actions taken under
the newer build stand, and the events the newer build answered stay answered. Undoing a
meaning needs a new logbook. What still starts a new logbook is a breaking change to the
station or the wire (section 5).

## Open questions

0. The deploy chain (section 6) has had three narrow strikes (7 Dec; RECAST 4/4, 4/4,
   then 3/4 with Maxwell SOUND; no DISSOLVE), and all three rounds' findings are folded.
   Every family in the last round held attribution and the image store; what remained
   was operational. The image store has since been replaced by infra's relay-style
   release (section 6, 9 Dec), which no strike has seen. The four things section 6 says it
   must keep are what the strikes checked the image store for, so a strike on the
   replacement should check those four. Three RECASTs don't make SOUND, so the mechanism is
   provisional like the rest of the design. Nick chose the exact-build pin written by the
   deploy. The station side follows: the answer body gains `build` (section 1), so the
   shared decoder in the contract and the station doc both carry it. The station decides
   by the outcome and ignores the build.
1. Settled (9 Dec, with docking-station-api-95): the runner is
   is_relayed_event_translator_runner, a repo with its own session, because it needs the
   logbook client and the contract must not. The contract is
   is_relayed_event_translation_vocabulary, which both the station and every supplier
   depend on. Both repos wait on Nick. The vocabulary also waits on Nick's ruling on
   whether a `_vocabulary` may depend on is_annotation_shapes.
2. github-relay-f9's task 26 is settling the entry format, reader access and where a translator
   keeps its read position. This proposal answers the last one with "nowhere", and should
   be checked against what task 26 decides.
3. Settled: an answer chains to its event, and the logbook holds one answer per event
   (section 3, confirmed by logbook-87). The `extends:` rule, keyed on the previous
   entry's kind, is a prerequisite: this wire ships only on a logbook created with it
   (Nick, 6 Dec). The `once:` line (section 4) is a prerequisite on the same terms (Nick,
   6 Dec). Both ship in is_logbook 0.10.0.
4. The reply-writer side (airlock-60's task 132) is the same shape in the other direction,
   and waits on Nick's task 201 (whether a reply is sealed after a partial post) and on
   airlock_api's typed-Allow 0.32.0. It is not covered here.
