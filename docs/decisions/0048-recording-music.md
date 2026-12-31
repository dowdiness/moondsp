# ADR-0048 — Record music without constructing a player

Accepted 2026-12-17, amended 2026-12-31: a host can make an export block by block.

## Decision

A recording owns its stereo samples. A performance owns its clock, voices
and effects. The [render package](../../render/README.mbt.md) makes the
choice of owner explicit.

- `mini(text)` reads the score once. Its tempo, song layout, length and
  ending determine the recording interval. Mini checks the work of the
  largest query at that tempo and lowers a pattern or song. A source
  diagnostic retains its position and cause.
- `music(music)` takes a MoonBit pattern, song or snapshot. Both entry
  points give the same offline renderer a snapshot, tempo and recording window.
  Each recording owns its voices and effects. An input with independent
  layers requires no common loop period.
- `capture(player, length)` records an existing performance at its current
  position. Only the caller decides when to start or replace a cue.
  An incomplete final block stops the clock, voices and effects at the
  requested frame. The next call continues from exactly that point.

The first two paths use the same voice patches, stereo sends, effects and
output gain. [ADR-0047](0047-exact-playback-clocks.md) separates the
compiled audio callback from offline queries. Bundled FLACs, decoding,
recording storage and file encoding stay on the offline side of that
boundary. A browser or another host can still provide its own
[project catalog](0045-project-samples.md).

## Ending a phrase

An export measures two exclusive frame limits once. The first stops new
onsets and the second stops the output. They coincide for `Cut` and
`KeepPlaying`. For `LetRing` the first stays at the phrase boundary.
An extension in cycles uses the fractional frame left by the phrase.
The CLI uses this same window for the main mix, event stream and layers.
Part reports end at the onset limit.

The [window](../../render/window.mbt) determines the next block
from the frames already written and the available capacity. Only the
first block of a nonempty tail detaches the score. An onset that rounded
up to that frame is still pending and is discarded. Sounding voices keep
their gates and control sources. The clock, control update positions,
ducking, delay and room continue until the output limit.

The [player recording loop](../../render/take.mbt) takes either
a capture span or an export window. Only a capture commits a fractional
cut, as soon as the last block is copied and before notifying the host.
Its next attack stays pending for the next take. Only an export can
detach a score. The cursor and score operations are separate internal
traits. The PCM buffer owns neither the clock nor the performance.

A host that watches an export, as the CLI does to measure it, makes a
`@render.Take` one block at a time. `Take::start` takes a cue and starts it,
so the performance that it ends is its own. If the caller then starts or
replaces a score on the same player, the take raises `PlaybackChanged` and
leaves that score alone. No public function makes a take of a player that
already plays. This came with
[#825](https://github.com/dowdiness/moondsp/issues/825), which keeps hosts off
`internal/`.

## How a score carries its origin

The same Mini expression can be played by an editor or recorded from a
string. An editor must trace a note back to its source during edits.
A recording can discard that information. The lowering function takes the
operation that produces each pattern and returns `CompiledMaterial[O]`.
An editor gets `EventOrigin` on every event. A recording uses `Unit`.
The choice holds for the whole pattern or song, so a caller never needs
to invent an identity for a missing origin.

## Which waveforms are needed

An offline query can choose a sample dynamically. The renderer resolves
each attack's gate, pitch, destination and release before requesting its
waveform. A closed gate without a hold skips the note. An onset rounded to
the next block waits for that block. Only accepted attacks need samples.
Catalog identity is checked even when the corresponding slot is occupied.
The renderer plans all attacks before the first waveform request. A failed
request preserves the clock, voices, rejection count, carried attacks and
queued edit for a retry.

A persistent player compiles its score and uses the resolved expressions
to identify the waveforms a cue can request, including instrument choices
made where a definition is used. The notation reader and the onset merge used for playback also
project the instrument choices for repeating phrases. A rest in an
assignment leaves the preceding choice audible at that onset. A complete
repetition can span multiple cycles. If the pattern can vary from lap
to lap or its repetition exceeds the work budget, all possible choices
must be available before the callback runs.

`cue.samples()` exposes them to a host. A loader supplied to
`Player` runs at local start or replacement. `@render.player()` supplies
the loader for the standard bank. A generated entry carries its generator
so a single request installs just that waveform. A failed load preserves
the original host error. A successful return still requires an occupied
slot. Resume checks the selected slots without invoking the loader.

Before requesting waveforms for a replacement, the player checks the
arrangement and the cost of continuing the performance. The replacement
retains both scores through loading. Advancing the clock can change the
set of active voices. After each request, both start and replacement
check the selected session, transport state, position and tempo. If the
loader changed any of them, the player leaves that change in place and
reports `PlaybackChanged`.

The CLI validates every declared recording in a [project bank](0045-project-samples.md).
The browser keeps its asynchronous loading protocol. All compilation
and decoding stay outside the worklet.

## Composition and time

`@mini.parse` and `@score` constructors return an opaque `@score.Pattern`.
A musician can combine phrases, record them or call `events()` to
read one cycle of notes. `events(during=span)` selects another interval.
An explicit `snapshot()` exposes layer identities and control signals for
editors. Playback reads each layer from the original song, preserving
source origins and occurrence ids.
Composition uses the document compiler's time maps for events and
control signals. Projecting to a plain event array during composition
would discard the controls that keep changing after a note starts.
A MoonBit gain change and a Mini gain change share the same control
merge. This preserves nested signals and each layer's independent clock.

A stack preserves independent entry clocks. It numbers repeated copies
of an address in order. A sequence divides a cycle into slots and plays
as a single entry. A rest consumes a slot and contributes no layer to an
overlay. `@song.arrange` numbers uses of each section independently and
passes the resulting parts through the [song constructor](0034-a-song-is-built-one-way.md).
A host with its own persistent occurrence ids can build those parts directly.

The song contains its optional tempo marking. `@mini.parse_song` returns
that same song. Content edits, repeating and snapshotting preserve the
marking. `song.solo(id)` keeps the placement, tempo and duration of the
whole arrangement, including the silence after the selected part.
The renderer uses an explicit tempo when supplied, then the written
tempo, then its current clock. The recorder reads the chosen clock to
measure the take and set the delay taps. Queueing an edit preserves
the running clock. All clock conversions use the validated `Tempo`.

Without a requested length a pattern gets one cycle and a song gets one
pass, including gaps. A stack may have many different periods, so waiting
for all layers to repeat could produce an unexpectedly long recording.
A finite recording can read a phrase beyond the continuous playback
period limit or end before a long arrangement does. A live callback scans
the placement table for every block, so the draft checker and player limit
that table to 128 occurrences. Offline recordings have no callback deadline.
They bound the work of overlapping parts up to the requested cut. The
window ends at the actual sample boundary, including any fractional
frame rounded up by the clock. A part starting there belongs to the
next take. Placement precision and lowering apply to the whole score.
A repeating song must advance at least one sample frame per pass. This
bounds the repetitions in a query.
To keep a release beyond the end of a song, request extra time with
`LetRing` or record a longer interval. Seconds round once at the output
rate. Cycle counts use the same exact transport clock as playback.

Errors identify which argument the caller can change. An unsupported
phrase length yields `InvalidLength` in every unit. An unsupported
extension yields `InvalidEnding`. A default duration or a sum of valid
durations that exceeds the stereo buffer yields `TooLong`.

Audio stops on a whole frame. When a musical cut falls between samples,
the next sample can be a fraction of a frame past the requested endpoint.
The player keeps this difference in transport ticks. The next cycle-based
recording subtracts it before measuring the remaining interval at the
current tempo. Consecutive cuts therefore agree with one continuous
recording, including across tempo changes. At very low rates two cuts can
share a sample. In that case the interval consumes only the saved ticks.
Restarting or advancing in physical frames sets a fresh starting point.
Pause and zero-length requests leave the offset unchanged.

## Rejected notes

A live performance continues after a note is refused. Its count survives
the end of the song until the next reset. A recording compares the count
at both ends of its own interval. If the count increased, the caller gets
`RejectedNotes(count)` even if some voices sounded. This rule applies to
Mini, MoonBit and player capture. A rest succeeds. A capture that reports
refusals has consumed its full interval. An observer error leaves the
clock at the last copied block, including the final fractional cut.

## Partial blocks

The compiled scheduler admits programs for a maximum block length. For
a final prefix it queries only that interval, renders only those frames
and advances by the same count. A rounded onset at the end still belongs
to the next call. Time-varying controls update at multiples of the
configured block size, counted from the start of the performance.
A buffer crossing an update point needs at most two query windows.
Preallocated scratch is reused for both. No read-ahead or saved PCM
is needed when the caller pauses, restarts or edits at a cut.

The offline renderer uses the same control boundaries. It queries the
requested interval once and checks every needed sample before dispatch.
If the interval spans a control update, it mixes up to the update and
samples the active voices before dispatching the next onset. The block
commits only its own queued edit after all control reads have succeeded.

Voice reuse affects the order of floating-point additions. A short read
through the quiet end of a release used to free a voice sooner than a
full-block read. Each graph counts consecutive quiet frames across reads
on both channels. A voice can retire after one configured block of quiet
output with all envelopes idle. Zero padding outside a read is excluded.

## Evidence

[End-to-end tests](../../render/music_test.mbt) compare waveforms from
both representations and check that an independent recording leaves
a live player untouched. [Selection tests](../../render/selection_test.mbt)
check instrument choices, solos, replacements and the final recording
window. [Scheduler tests](../../scheduler/voice_pools_test.mbt) check
that retrying a failed load counts each refusal once.
[Capture tests](../../render/render_test.mbt)
compare irregular cuts with one continuous recording, including onsets,
changing controls, pauses and release tails.
[Recording tests](../../render/recording_test.mbt) cover rejection totals,
tempo-preserving solos and consecutive cycle cuts.
[Clock tests](../../internal/cuts/cuts_test.mbt) compare the endpoints
against an independently advanced transport across sample rates and tempos.
[Ending tests](../../render/ending_test.mbt) cover rounded attacks, gates,
active controls, effects and ducking. The [CLI regression](../../scripts/check-render-endings.py)
compares WAV samples and onset records for a silent phrase followed by a
kick and for an eight-cycle piano loop.
[First-block measurements](../performance/2026-12-17-first-render.md)
motivated decoding only the needed recordings.
