# A translator as a program: the module side of the runtime-module wire

Status: proposal, not built. The module side of the runtime-module design; the station
side is https://github.com/intersyntactic/docking_station/pull/99. The joint
/design-temper ran three rounds, each RECAST (4 of 4) with no finding against the frame.
The folds of all three, and Nick's rulings of 6 Dec, are in both docs. Three RECASTs do
not make SOUND, so the design is provisional; what it needs before anything is built on
this wire is in "Open questions" at the end. Nick chose the source upgrade (section 6)
over a new logbook per translator fix on 7 Dec.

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
store. On every start it subscribes from the beginning to four kinds: its source's
events, its own answers, its source's `<source>-translator-started` marker (section 4),
and its source's `<source>-translator-upgraded` entries (section 6).

0. **The range entries.** The marker's body carries the module's caret range (section 3),
   and each upgrade entry carries a newer one. The range in force is the one in the last
   range entry read. A second `<source>-translator-started` entry is a second root with
   different bytes (identical bytes would be `refused duplicate`), so it stops the
   program with 11: one source cannot have two start positions.
1. **Replay.** For each `<source>-event`, in log order, it steps the translator's state.
   It steps every event, answered or not. A translator's state comes from its input, and
   not only from what it admitted: Teams learns Entra ids from any event that names one
   (`TeamsEventTranslatorState`), and Slack remembers the bot's own posts, which it never
   admits (`SlackEventTranslatorState`). So state can't be rebuilt from the module's
   answers alone. (WhatsApp's could: `WhatsAppMessageAuthors` only remembers authors of
   messages it admitted. But the runner is for every module.)
2. **Matching.** Each `<source>-translated` entry read marks its event answered, after
   the comparison in section 3.
3. **Caught up.** All four kinds come through one subscription, in the logbook's one order,
   and the subscription's `CaughtUp` item is the boundary: every entry before it is
   replay, every entry after it is live. At that point:
   - the program checks its own package version against the range in force, and exits 11
     if it is outside;
   - it exits 11 if an answer read since the last range entry differed from what it
     computed (section 3);
   - the events with no answer must be a suffix of the events: the program writes in log
     order and waits for each write's acknowledgement before the next. An unanswered event
     followed by an answered one means something other than this program wrote, or the
     log is not what it thinks. The program stops with 10 and says so; it does not guess.
4. **Answer the suffix**, in order, then **follow live**: each new event is stepped and
   answered as it arrives. **Nothing is written before the marker has been seen.** Events
   stepped before it keep their order and get their answers once it arrives. A program
   that has caught up and still has no marker exits 15 after a minute (section 4):
   setup writes every marker before any relay or module unit starts, so a missing marker
   means the source was never configured, its kind is mistyped, or its reads grant is
   wrong. An upgrade entry that arrives live, whose range excludes the running version,
   stops the program with 11, so an old build steps aside as soon as its source is
   upgraded. One whose range includes it changes nothing.

**One answer function.** An event's answer is one function of two things: what its step
returned, and whether the event comes before the marker in log order. Before the marker,
the answer is `{"case": "before-module-started"}` whatever the step returned. After it,
the step's result decides: a translation, nothing-to-admit, or event-unreadable. The
bytes this function produces are the only answer bytes there are: the program keeps
them, writes them, and compares them with a recorded answer (section 3). There is no
second producer whose output has to agree with the first.

**One step per event.** An event is stepped exactly once per run. During replay, each
step's result is kept with its event until that event's answer is read, compared and
matched, and then released, so replay holds only the unanswered events, not the whole
history. For an unanswered event, the answer built from that kept result is what the
program writes. It never steps the event again to get it, since stepping twice would apply
that event to the state twice. A live event is stepped once, and that step's result gives
its answer.

**Unreadable is a step outcome.** `TranslatesRelayedEvents.step` gains a third result
beside a translation and nothing-to-admit: "I can't read this body". That result, and
only that result, is answered `{"case": "event-unreadable"}`; the station decides it not
admitted and logs it at ERROR. It is its own case because "this body couldn't be read" is
not "this body holds nothing to admit". The interface change reaches every module that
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
four kinds per start, and the reader table (below) means it reads only those. That cost
grows with the logbook, and it is bounded: a logbook lives until the next breaking change
to the station or the wire, which starts a new one (section 5). A source upgrade
(section 6) does not start one, so a logbook now outlives translator fixes, and replay
grows with it.

## 3. One answer per event, held by the logbook

On replay the program recomputes the answer for every event, answered ones included, with
the one answer function of section 2, and writes only for the unanswered. It compares
answers, never raw translations: a pre-marker event's recorded answer is
`before-module-started`, and comparing it with the event's translation would stop an
unchanged build on its next start. An answer read before the marker has been seen cannot
have come from this program, which writes nothing before then, so it stops the program
with 11.

**A recomputed answer that differs from the recorded one stops the program, unless an
upgrade entry comes after it.** A difference means the code changed what an event means.
Answers recorded before the source's latest upgrade entry were written by an earlier
build, under an earlier range, and are expected to differ. Since replay reads in log
order, the program meets those answers before the upgrade entry that excuses them, so a
difference only sets a flag, and each range entry clears it. At `CaughtUp` a set flag
means a difference after the latest upgrade, and the program exits 11. A live answer is
compared too, and one that differs stops the program with 11 at once: after `CaughtUp`,
every range entry has been read, so nothing later can excuse it. That catches an old
build still running when an upgrade entry lands. What a difference after the last upgrade
means: the build changed meaning without a range that says so. Continuing would step
state with the new code beside answers the old code wrote, under the same range, and the
next live answer would come from a history the station never saw. So a translator's
meaning is pinned for as long as its range is: a change of meaning needs a new range,
written by a source upgrade (section 6).

**The pin is the module package's version range** (Nick, 6 Dec). Comparing answers can't
catch every change of meaning. A new build can match every recorded answer while learning
different state (Teams' Entra ids, Slack's own posts), and its next live answer then comes
from a fork. So the marker setup writes for each source (section 4) carries that source's
module and its version range as a caret range:

    {"module": "is_whatsapp_module", "versions": "^0.1.0"}

One setup-owned record says both "this source is configured from here" and "with this
range", on a kind the module's reads grant already names. A separate version record would
need its own kind, schema, grant and ordering against the marker. The program reads the
marker before it answers anything (section 2) and exits 11 if its package version is
outside the range, so a build outside it has no path to writing an answer.

The range follows semver's existing rule. A changed translation is a breaking change for
the station, so it gets a breaking bump, which falls outside the range and needs a source
upgrade (section 6) before it can run. A patch, such as a relay fix that touches no
translation, stays inside the range and runs on. Pinning the exact version would make every release, patches included,
restart the whole system on a fresh logbook. whatsapp_module moves to 0.1.0 before it
ships as a program, since in 0.0.x every bump counts as breaking. The answer comparison
stays as the backstop for a change of meaning released as a patch, and it sees output
only. **A named tradeoff:** a patch that learns different state while giving the same
answers is caught by neither the range nor the comparison. The range relies on the module
treating any change to what it learns as breaking (Nick ruled the caret, 6 Dec); pinning
the binary's hash instead would catch it, at the cost of a source upgrade for every
patch.
Instances that overlap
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
  program may read only its own four kinds, so an entry it can't read is the logbook saying
  "not yours".
- `refused kind-may-not-follow` (the `extends:` rule, below) stops the program with 12. The
  runner only ever extends its own source's event, so on a logbook with the right table
  this can't happen; it means the table is not the one this design assumes.
- `refused hole <id>`: the event's chain is cut by a lost entry. The program stops with
  12 too; healing a hole is the logbook operator's job, not a module's.

**Which kind may extend which: the `extends:` rule, a prerequisite.** The tip rule alone
checks no kinds. Two things go wrong without a kind rule:
- Another source's module could answer a `whatsapp-event` and take its tip.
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

Each program runs as its own OS user:

    senders: whatsapp-translator        whatsapp-translated
    reads:   whatsapp-translator        whatsapp-event whatsapp-translated whatsapp-translator-started whatsapp-translator-upgraded
    senders: whatsapp-linked-translator whatsapp-linked-translated
    reads:   whatsapp-linked-translator whatsapp-linked-event whatsapp-linked-translated whatsapp-linked-translator-started whatsapp-linked-translator-upgraded
    extends: whatsapp-translated        whatsapp-event
    extends: whatsapp-linked-translated whatsapp-linked-event
    extends: whatsapp-translator-upgraded        whatsapp-translator-started whatsapp-translator-upgraded
    extends: whatsapp-linked-translator-upgraded whatsapp-linked-translator-started whatsapp-linked-translator-upgraded

Setup's user sends the `-translator-started` markers, each carrying its source's version
range (below; section 3). The upgrade step's user sends the `-translator-upgraded`
entries, and reads its sources' markers and upgrade entries (section 6).

**Setup runs before anything that writes.** The logbook accepts writes from the moment it
starts, before setup has written anything, so an ordering rule has to hold the window
shut. Setup is a one-shot systemd unit that exits once the station's start entry and every
marker are acknowledged. Every relay unit and every module unit has `After=` and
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
second root, and that entry could never be removed: the module would exit 11 on every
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
- `refused once-kind-again`: fail the unit, because a range changes only through the
  upgrade step (section 6);
- `refused hole`: fail the unit; another entry's bytes must be resent to heal it first;
- a result it never heard: write again, since a retry lands or comes back as a duplicate.

Fixing a failed setup means reverting the manifest; a second root could never have been
fixed. The runner's stop on a second marker (status 11, section 2) stays, as exit 12
does: on a logbook with the rule, it means the logbook is not what this design assumes.
The same line answers infra's long-open "a second start entry must be refused". The unit
also sets
`RemainAfterExit=yes`, so it stays active after it exits, and a relay or module unit
restarting between reboots doesn't run it again.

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
    - **11, a changed translation:** its package version is outside the range in force,
      or an answer after the latest range entry differs, or a same-kind tip has a
      different body, or a live upgrade entry's range excludes it (sections 2, 3 and 6).
    - **12, not the logbook this design assumes:** a tip of another kind, one the program
      can't read, `refused kind-may-not-follow`, or `refused hole` on its event's chain
      (section 3).
    - **13, a step that threw:** a bug in the translator (section 2).
    - **14, an answer that doesn't decode:** the body it built fails the shared decoder
      (section 3).
    - **15, no marker:** caught up, and still no `<source>-translator-started` a minute
      later (section 2).

    Status 11 also covers a second marker for one source, and an answer read before the
    marker (sections 2 and 3).

    The runner holds these as an enum, so each status is defined in one place.

  Every intersyntactic unit sets `OnFailure=notify-failure@%n.service`, and a small
  notifier sends the unit name and exit status through the bot (infra-a5's starting shape,
  infra task 176). A deliberate stop counts as failed to systemd, so it reaches Nick too,
  which is the point.
  - A hang is caught by `WatchdogSec=`. The runner feeds it on every event it steps and
    every write acknowledgement it receives, and on nothing else, so the watchdog fires
    when progress stops, not when a replay is merely long. Fed only "while it reads", a
    long healthy replay would look like a hang, be killed outside statuses 10 to 15, and
    restart into the same replay.

  A failed unit is the alert. A module that was never configured, or whose reads grant
  hides its marker, now fails with 15. This still doesn't cover a module whose grant
  hides its events. Catching that needs a watcher that reads both
  events and answers, with the check: every event has a decodable answer, the unanswered
  events are a suffix younger than a stated bound, and any `AnswerUnreadable` or
  `event-unreadable` pages someone (comparing counts is the wrong check, since duplicates
  and an all-unreadable source both fool it). That watcher is a later improvement, not a
  prerequisite.
- **Deciding only events after the station's start entry.** That filter goes: the station
  decides every answer in the logbook. It served two things that are gone: a translator
  learning state from pre-start events (state lives in the module now), and a station
  joining a logbook that already had history (a breaking change to the station starts a
  fresh logbook, and the start entry is written at setup). Kept on the answer's position, it
  would lose a message: a module answering in the setup seconds before the start entry
  would have that answer ignored, and the module would never answer it again.

  One case the filter used to cover: a relay that recorded for months before its
  translator first ran would leave an archive, and without a filter the station would
  decide all of it, so the bot would answer months-old messages. It is not solved by a
  fresh logbook per source, since that would wipe every other source's state to add one
  (Nick, 6 Dec).

  The fix is a `<source>-translator-started` marker: a root entry that means "this source
  is configured from here", carrying its module's version range (section 3). **Setup
  writes it, never the module** (Nick, 6 Dec). For the sources a logbook starts with,
  setup writes the markers as the logbook's first entries. A source added later gets its
  marker from the add-source step, and the unit ordering above keeps its relay from
  writing first. A program waits for its marker before it writes, and exits 15 if it
  never comes (section 2). Every event
  before the marker in log order is answered `{"case": "before-module-started"}`, which
  the station decides not admitted. The program still steps its state through those
  events, so it learns from a backlog without acting on it. It is a separate case, not
  nothing-to-admit, because those events may well hold something to admit.

  Setup, not the module, because on a fresh logbook every module is on its first run. If
  each module wrote its own marker when it first started, anything relayed before then
  would be dropped, with every check passing. A marker resent with the same bytes gets
  `refused duplicate`; one with different bytes would be a second root, which stops the
  program (section 2). "Before the marker" is a fixed fact of the log, so every replay
  computes the same answers. Setup's user, not the module's, sends the marker's kind.

The source set has six homes:
- the station's configuration;
- each module's sender line;
- the station's `reads:` grant;
- each module's own `reads:` grant;
- each source's `extends:` lines, for its answers and its upgrade entries;
- each source's marker kind on the `once:` line.

The upgrade step's sender and reads lines come from the same list. A check that they
agree is the wrong shape, because it finds a disagreement after it is deployed. Instead,
one manifest, which lists each source with its kinds, generates all six, so they can't
disagree. A hand-written `extends:` line would bring back the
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

A breaking change to the station, the answer wire or the docking_station_api minor they
share starts a new logbook, and nothing reads the old one (AGENTS.md: no backward
compatibility). A breaking release of one module's translator does not: it is a source
upgrade (section 6). So a program starts from empty state, and the new logbook holds
none of the old events to replay. What that costs, per module:

- **WhatsApp:** a reply quoting a message from before the upgrade names its author as
  unknown (`UnknownAuthor`), which the translator already handles.
- **Slack:** a reaction to a bot post from before the upgrade is not read as a verdict.
- **Teams:** a person's Entra id is unknown until they next send something that names it.

None of these loses an event or admits a wrong one; each loses context across the line.
Carrying state over would mean the new logbook's first entry is a snapshot written by the
old version and read by the new, which is the migration AGENTS.md rules out. Nick has
ruled these costs acceptable (6 Dec).

## 6. A breaking release of one translator: the source upgrade

A translator fix that changes what an event means gets a breaking bump, and a build
outside the range in force can't start (section 3). Without a way to move one source's
range, that fix would need a new logbook, wiping every module's state and the station's
history to fix one module. A source upgrade moves one source's range and leaves the
logbook alone (Nick, 7 Dec). It needs no second answer to any event.

**The upgrade entry.** `<source>-translator-upgraded`, with the marker's body shape:

    {"module": "is_whatsapp_module", "versions": "^0.2.0"}

Its previous is the source's current range entry: the marker, or the latest upgrade
entry. The `extends:` lines (section 4) let it follow only those two kinds, so it can't
be a root, and the tip rule keeps the chain a single line: two upgrades written against
the same tip can't both land. The range in force is the one in the chain's last entry.
A rollback is an upgrade entry carrying the older range.

**The step**, run by hand as its own one-shot unit and its own user:
1. Stop the source's module unit.
2. Read the source's marker and upgrade entries, and take the chain's tip. If the tip
   already carries the new range, write nothing: an earlier run of the step got there.
3. Write the upgrade entry with that tip as its previous.
4. Deploy the new build and start its unit.

Unlike the marker, an upgrade entry names a previous, so a retry after a lost
acknowledgement is not a duplicate: it gets `refused not-tip`, naming the entry that
landed. The step therefore answers every result but `ok` by reading the tip again (step
2): if the tip carries the new range, it is done; if not, it fails its unit. A
`refused kind-may-not-follow` or `refused hole` fails it too, since the logbook is not
what this design assumes.

**What the runner does with it** (sections 2 and 3):
- It reads the upgrade entries on its one subscription, and the range in force is the
  last one read. At `CaughtUp`, a version outside it exits 11.
- An answer that differs from its recomputation only sets a flag during replay, and every
  range entry clears the flag. So an answer an earlier build wrote is excused by the
  upgrade after it, and one written after the latest upgrade is not.
- Answers from before the upgrade still mark their events answered. No event is answered
  twice, and the gap check is unchanged.
- An upgrade entry arriving live whose range excludes the running build stops it with 11.
  If an old build races the step and writes after the upgrade entry, the new build
  compares that answer, and a difference stops it with 11.
- The marker alone decides `before-module-started`. An upgrade moves the range, never the
  start position.

**Why that is safe.** State is rebuilt from events, so the new build learns its own state
over the whole history, exactly as it would on a fresh logbook holding the same events.
Old answers are already decided and end their chains, so nothing reads them for meaning
again. The station's `DecidedSoFar` is built only from the station's own decisions and
never re-reads an answer (docking-station-20 checked).

**What it costs:**
- one kind per source, two `extends:` lines, and a step run by hand;
- an answer recorded before an upgrade is never checked again;
- if the fix changes how an event's (address, key) is derived, the station's
  `DuplicateEvent` won't match a redelivery across the upgrade with its first delivery;
- if it changes how an address or source message id is derived, an edit or reaction to a
  message from before the upgrade won't find that message's trajectory in `DecidedSoFar`.

A new logbook loses all of those too, since it forgets every key and trajectory, so the
upgrade is strictly cheaper. What still starts a new logbook is a breaking change to the
station or the wire (section 5).

## Open questions

0. The source upgrade (section 6) has not been through a design strike. The rest of the
   design was struck three times; this mechanism is new since round 3 and gets a narrow
   strike of its own before anything is built on it.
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
   (Nick, 6 Dec). The `once:` line (section 4) is a prerequisite on the same terms (Nick,
   6 Dec). Both ship in is_logbook 0.10.0.
4. The reply-writer side (airlock-60's task 132) is the same shape in the other direction,
   and waits on Nick's task 201 (whether a reply is sealed after a partial post) and on
   airlock_api's typed-Allow 0.32.0. It is not covered here.
