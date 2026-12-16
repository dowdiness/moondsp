# Browser score arena

The [Phase 3 design](../../plans/002-browser-score-admission.md#prove-the-smaller-protocol-before-wiring-it)
uses one comparison base and one grant for [#570](https://github.com/dowdiness/moondsp/issues/570).
[The Quint model](arena.qnt) specifies the ownership protocol used by the
[compiler worker](../../web/live/src/compiler-worker.ts) and [worklet reader](../../web/score-arena.js).
The compiler worker can publish one immutable score at a time. Only the
AudioWorklet knows which slots remain live, so it grants the worker **one**
writable slot instead of sharing a free list or reference counts.

## One control word hands off ownership

Each session gets a fresh `SharedArrayBuffer` with fixed slots, request and
result fields, and a signed atomic control word. Browser playback requires
cross-origin isolation. The arena does not share the Wasm GC heap.

1. Start at `+1` without a base. After loading `+i`, the worker alone can
   write slot `i`. Seal it. For Replace with a base, compare the pair before
   publishing. Restart and initial installation need no comparison. Cancellation
   discards the comparison but retains the grant and base. Finish the request
   before storing `-i`. While waiting, access neither images nor the base.
2. After loading `-i`, the worklet decides once at a block boundary. Replace
   can retain old readers; restart can clear them. Rejection or expiry leaves
   the readers untouched. Discard this request's comparison after deciding.
3. Choose `j` outside the **resulting** live set. With S live slots allowed
   and S+1 allocated, at least one is available. Rejection can return `i`.
   Write the result and the post-decision current slot before storing `+j`, even
   on rejection or expiry. Neither timeout nor worker restart reclaims a grant.

## A slot can stay live without needing comparison

`base` is the latest accepted score or zero. Only a successful decision can
change it. `live` also includes `tails`: images held by voice followers or
carried onsets. Playback can acquire a binding from the current score or
transfer a carried binding to a voice. Neither can add an image to `live`.
Only the worklet needs to know which tails survive.

`compared` tracks progress, not equality. The model independently tracks
physical initialization (`complete`) and comparisons that still refer to the
same candidate and old image (`fresh`). Reusing a cancelled slot number cannot
make a previous comparison valid. The model abstracts the entire pair result
as one operation; the compiler must separately check predecessor contents.

The sign encodes whose turn it is. It does not identify a UI request. The
worklet never waits. If playback stops servicing requests, close the session
without depending on another callback or reusing its arena.

## Player commits one selection

The [D3 model](selection.qnt) splits the [Player decision](../../plans/002-browser-score-admission.md#commit-one-player-selection-d3)
into publication, preflight and commit. The published slot is the candidate.
One retained reader and the selected image leave at least one of three slots
free. The model tags settings with their source slot to expose partial updates.
An independent reference tracks the accepted base and the reader's original
image. Replace preserves that reader; Restart clears it. Rejection and expiry
change neither identity. The model treats the decision as input; runtime fit
and the contents of the entry tick tables need separate tests.

## A carried onset can become a reader only once

The [audio model](followers.qnt) expands the protocol's abstract reader rule
in a separate state space. Between decisions, playback can only keep or drop
live images. At a decision the candidate uses the current grant, and the next
grant must exclude every resulting root. The model collapses publication and
acknowledgement into that decision; `arena.qnt` checks their interleavings.

One pool has two voices and up to two carry rows. A batch comes from one
score. Each row can be static or follow that score. Drain the entire batch
in order before generating another one. Ended stops new queries but can
retain the final batch across edits until the next drain. Both rows can
target the same voice or distinct voices. Release retains a binding; a steal
replaces it. Pause freezes audio while decisions remain possible. Restart
clears voices and carry on acceptance. Rejection preserves playback and its
budget. Play after Ended clears tails before starting again.

With `V` voices, at most `V` distinct voice sources, one batch source and
one current score can be live. A further slot suffices for the next grant.
For two voices, `shortArena` starts with four slots and exposes exhaustion
as grant zero: hold A and B in voices, queue C, then accept D. The normal
five-slot model checks `hasGrant` even after that decision. Choosing from
an empty set would instead silently remove the transition from the search.

The [pool rule](../../plans/002-browser-score-admission.md#retain-only-the-signals-a-voice-still-reads)
counts each existing voice and carried onset once. For two voices, `budget`
adds the two largest positive excesses to twice the future cost. `oracle`
instead enumerates placing each row in either voice or neither, then keeping
or replacing each voice. In Ended, take the two largest costs across voices
and pending rows, counting duplicates. Reserve the larger of that sum and
fresh playback because the two cannot overlap. `safe` checks equality, the decision
at residual allowances 4 and 6, and that subsequent work fits the reservation.
The slot costs (0, 1, 3, 3, 3) and allowances distinguish decisions in the
model; they are not audio limits.

## Check the protocol

Run `bash specs/score-arena/check.sh` from the repository root with Bash,
Node.js/npm and Java 21. The first run downloads Quint 0.35.0 through `npx`
and its Apalache distribution for TLC. No browser build is required.

The script checks `safe` and both temporal properties over all reachable
states for 2, 3 and 4 slots. `responds` assumes continuously enabled decision
and acknowledgement steps eventually run. `drains` also assumes the worker
eventually collects an available result unless it stops. Neither sets a deadline.

The negative checks must produce counterexamples. They cover reading unsealed
data, carrying cancelled predecessors, missing comparison, overwriting a compared slot,
premature publication, a forgotten voice, timeout retry, an incomplete reply, destructive
rejection, in-place reconnection and double decisions. `preReserve` demonstrates
that waiting for a spare **before** deciding can stall even with both parties
running. `unfair` removes the scheduling assumption. The `no*` checks negate
reachability so the suite fails if comparison at capacity, a reply to a
stopped worker, expiry, restart at capacity, same-slot rejection or immediate
reuse of the previous score becomes unreachable. Base faults promote or read
a tail, publish a rejected proposal, clear the base on expiry or leave it stale.

The script also checks `followers.qnt` exhaustively. Its faults grant a
carried or releasing image, mix batches, retarget or replay carry, lose the
last row at finite end, keep a stolen binding, drop a released binding, flush
readers on rejection, omit, deduplicate or multiply carry cost, or reserve only
current work. `oldEnd` omits rows only after natural end. Reachability checks
require a paused two-row batch at capacity, voices sharing an old image through
release, and an edit **after** Ended but before both old rows reach voices.

The `selection.qnt` checks catch a write during preflight, settings left
behind on commit and a reader following the mutable selection. A witness
requires the selected and retained images to differ after replacement.

[`binding.qnt`](binding.qnt) separates three physical note rows from five
image slots. Two voices and a pending onset can share images but never rows.
The model checks the intermediate state between silence and retirement,
including release, steal, refused starts and replacement by a per-key reader.
Eight faults must break safety. Witnesses require both a shared image during
release and four live images with the fifth granted to the writer.

[`mailbox.qnt`](mailbox.qnt) follows four submissions through supersession,
stop, compiler error, publication, decision and delivery. A stop cuts off
earlier replies. Under weak fairness of progress, all requests settle even
if the last acknowledgement stays with the writer until its next request.
The check requires that witness and detects a lost replacement, a duplicate
decision and stale delivery. It makes no wall-clock progress guarantee.

[`publisher.qnt`](publisher.qnt) composes the mailbox with the worker's
comparison base, an in-progress build, a published image and lazy ACK pickup.
Two sample layout commits can arrive independently of the four requests.
The publisher waits for the required prefix, even if a slot is free. The
model checks that every published and playing score fits the committed
layout and reaches a wait while an older score continues to play.
It checks that rejection preserves the base, a published image cannot be
overwritten and every request settles under weak fairness. A witness requires
a new run with two requests before the old acceptance has been collected.

[`runs.qnt`](runs.qnt) checks the other side of the Stop fence over three
runs. The page can close without another callback. Transport and rendering
retire the previous selection before using it, even with no publication.
The comparison base survives. An initial Update cannot inherit Playing.
Only progress of the published slot assumes that rendering continues.

These are separate finite checks, not a proof of their composition. The
protocol tracks sets of source slots without reader multiplicity. The audio
model omits arbitrary pool sizes, sample timing and batches larger than two.
Real reader accounting, memory ordering, allocations and deadlines still
need implementation tests.
