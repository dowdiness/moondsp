# Scheduler

The scheduler bridges identity-bearing pattern/song snapshots to a set of
instruments, each a bound voice pool. One scheduler owns the clock, the
accepted score, and the active notes for every instrument; it routes each event
to the pool its `@score.Sound` names and mixes all instruments into the caller's buffers. Edit orchestration helpers let UI or authoring code stage a replacement
snapshot, choose how already-sounding voices should be reconciled, and
optionally apply live graph-control changes to matching active voices before the
replacement is accepted at the next block boundary. Normal browser edits keep
sounding voices and defer changed material until its next entry. The explicit
voice-control helpers below are separate operations.

## Architecture context

In moondsp's layered design, `scheduler` translates musical events into
sample-accurate audio voice triggers across block boundaries:

```text
[ mini ] (text notation)
   ↓
[ pattern / song ] (musical time & event streams)
   ↓
[ scheduler ] ← (event-to-voice scheduling & block quantization)
   ↓
[ voice ] (polyphonic voice allocation & mixing)
   ↓
[ graph ] (topology validation & compilation)
   ↓
[ dsp ] (primitive state & buffer processing)
```

- **Upstream consumers**: [`player/`](../player/) drives performances through
  accepted snapshots for the browser host and offline renderers (ADR-0029).
  Custom hosts lower `PatternDoc` values or build `Song` values into playback snapshots;
  queued updates take effect at the next rendered block, while accepted
  snapshots take effect immediately.
- **Downstream dependencies**: [`voice/`](../voice/) receives dispatched note
  events, gates, and controls; [`pattern/`](../pattern/) and [`song/`](../song/)
  supply time intervals and queryable event streams; [`dsp/`](../dsp/) defines
  the sample rate and block capacity.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Scheduler Engine** | `PatternScheduler`, `VoicePools`, `PoolId` | `PatternScheduler(...)`, `VoicePools::add`, `PatternScheduler::render_block`, `PatternScheduler::render_block_with_send` |
| **Playback & Snapshots** | `PatternScheduler`, `PlaybackSnapshot` | `PatternScheduler::queue_playback_snapshot`, `PatternScheduler::queue_pattern_snapshot`, `PatternScheduler::queue_song_snapshot`, `PatternScheduler::accept_playback_snapshot`, `PlaybackSnapshot::pattern`, `PlaybackSnapshot::song`, `PlaybackSnapshot::query` |
| **Snapshot Observation** | `PatternScheduler`, `PlaybackSnapshot` | `PatternScheduler::pending_material_change_count`, `PatternScheduler::skipped_material_change_count` |
| **Timing & Transport** | `PatternScheduler`, `BlockFrame`, `PerformanceTime` | `PatternScheduler::set_tempo`, `PatternScheduler::bpm`, `PatternScheduler::current_block`, `PatternScheduler::sample_at`, `PatternScheduler::sample_counter`, `PatternScheduler::reset_transport` |
| **Voice Scopes & Reconciliation** | `PatternVoiceScope`, `SongVoiceScope`, `ActiveVoiceEffect` | `PatternVoiceScope::node`, `SongVoiceScope::section`, `SongVoiceScope::occurrence`, `PatternScheduler::apply_pattern_voice_effect`, `PatternScheduler::apply_song_voice_effect`, `PatternScheduler::queue_pattern_snapshot_effect`, `PatternScheduler::queue_song_snapshot_effect`, `ActiveVoiceEffectOutcome` |
| **Controls & Notes** | `VoiceControlBatch` | `PatternScheduler::expire_notes`, `PatternScheduler::active_note_count`, `PatternScheduler::rejected_note_count` |

`render_block(left, right)` renders dry stereo from the current snapshot.
`render_block_with_send(left, right, send_left, send_right)` also writes
the post-pan, pre-master-gain stereo effect send. Both accept any queued
replacement at block start through the same implementation and advance one
block on success. Switching between them does not change dry playback.

The caller owns the buffers. Each must hold at least the configured block size,
and their backing storage must not overlap. Neither entry requires pre-cleared
buffers. If the next transport frame cannot be represented, all supplied
outputs are silenced, the queued snapshot remains staged, and
`last_transport_error()` reports the failure.

Migrate `process_snapshot_block`, `process_song_snapshot_block`, and
`process_playback_snapshot_block` calls to `render_block`.
Migrate `process_playback_snapshot_block_with_send` calls to
`render_block_with_send`, keeping the separate buffer arguments.

## Transport

The `PatternScheduler(tempo~, ctx~, pools~, route~)` constructor plays the
voice pools in `pools`, a `VoicePools`, as they are when it is made. `route`
returns the `PoolId` that `VoicePools::add` gave the pool that plays a sound;
an onset routed to a pool the scheduler does not play starts no voice and
counts in `rejected_note_count()`. At note-on the voice reads the event's
controls, and a note's pitch as `Note`. It validates the DSP context and
raises `TransportError` on rejection. Use `current_block()` to read the next block's sample range and
rational musical span. Use `sample_at(position)` for conversion against the
current clock; an absolute sample count and a BPM alone cannot describe an
edited transport.

A tempo edit takes effect at the next unrendered sample. It preserves the
musical position already reached. Only the remaining distance to musical
onsets and note endings uses the new tempo. Tempo edits neither retrigger voices
nor change their pitch, timbre, or release envelope.

Block rendering splits DSP processing at each onset and gate-off. Boundaries
round upward to the first sample at or after the musical time. A fractional
onset just before a block ends is retained for the next block, including when
a tempo edit occurs there. Scratch buffers and segment contexts are allocated
at scheduler construction. Pattern queries and voice dispatch still allocate;
this change does not establish an allocation-free audio callback.

The clock accepts 0.001–1000 BPM and rounds to the nearest 0.001 BPM (ties
upward). Sample rates must be integral, from 1 through 384000 Hz; block sizes
must be 1–65536, or construction returns `InvalidSampleRate` or
`InvalidBlockSize`. These are numeric implementation bounds, not musical units.
BPM counts beats, and one source cycle is four beats (a 4/4 bar): 120 BPM
advances 0.5 cycles per second, so a four-step pattern plays quarter notes.

Conversions use checked Int64 arithmetic and can return `TimeOutOfRange`,
including when an intermediate rational conversion cannot be represented.
An invalid tempo edit leaves the clock and active deadlines unchanged. Render
conversion errors are available from `last_transport_error()` until transport
reset. An unrepresentable event is skipped; exhaustion of the clock range
silences the block and kills its voices without advancing the clock.

Song tempo edits can continue on the browser's existing playback path. `accept_playback`
refuses, with `ArrangementChanged`, a Playing/Paused update arranged
differently: other occurrence ids, starts or ends, another repetition, or a
switch between pattern and song (ADR-0033). A Ready/Ended Update may select a
new arrangement without starting it.

### Migrating tempo and snapshot observation

The Player-owner cutover removes the following APIs without compatibility aliases:

| Removed API | Replacement |
|---|---|
| `normalize_bpm(value)` | `Tempo::from_bpm(value)` returns `Result[Tempo, TransportError]`; read the normalized value with `Tempo::bpm()` |
| `PatternScheduler::validate_bpm(value)` | Call `set_tempo(tempo)` with a `Tempo::from_bpm(value)` and handle its transactional `Result` |


`Tempo::from_bpm` validates and normalizes a number, not a running clock's
representability. Do not replace `validate_bpm` with a pure scalar check followed
by separate mutations. The mutating operations preflight clocks and active
deadlines before changing anything. `accept_playback(snapshot, tempo,
material_limit=limit)` additionally admits the snapshot against a material
budget in the same transaction. It returns
`PlaybackAdmissionError::MaterialLimit` or `Transport(error)` without changing
anything; `restart=true` prepares against empty retained state.

Queued snapshots are adopted at the next render-block boundary. After adoption,
pending material changes wait for their own entry boundaries. Use
`pending_material_change_count()` and `skipped_material_change_count()` to
observe those changes; they do not indicate whether audio is currently audible.
`rejected_note_count()` counts notes refused at dispatch since the transport
last reset, because an onset value lies outside its domain.

## Note envelopes

Browser `note()` and `chord()` support `.attack(s)`, `.hold(s)`, and
`.release(s)`. Values are seconds, from 0 to 86400. Omitted attack and release
use the instrument defaults. Without hold, the event end closes the gate,
including during attack. Release starts from the current level.

With hold, the note reaches its peak during attack, stays there for hold,
and fades out during release. Its lifetime is attack + hold + release,
independent of `.slow()` and subsequent tempo changes. Notes overlap within
the voice pool's capacity. Live edits preserve settings on sounding notes;
Stop still stops playback. Drum envelopes are unchanged.

`.gate(n)` shortens each event to a musical fraction from 0 through 1 without
moving its onset or changing the pattern period. Factors finer than one
billionth are rounded before event arithmetic to keep later-cycle endpoints
representable. The shortened endpoint follows tempo edits. An explicit
`.hold(s)` keeps its physical-seconds behavior and overrides the event-derived
endpoint.

## Pattern edits

An edit queued through `queue_playback_snapshot` is accepted at the next render block. Each material finishes its current
source cycle, including notes that have not started yet. The edited material
starts at its next entry. A 3-cycle melody and a 4-cycle melody switch at their
own boundaries; neither waits for a common multiple. DSP rendering splits at
the exact boundary, rounded up to a sample, even inside an audio block.

Later content edits keep their reserved boundary while it remains eligible for
the replacement placement. Moving a waiting finite occurrence behind the
transport invalidates that reservation and classifies the occurrence as skipped.
If current material still has to reach its reserved exit, it finishes there
without installing the skipped incoming occurrence. Invalid input leaves the
last accepted reservation intact. Reverting to active content cancels that
material's reservation. Deletion stops future events at the reserved entry.
Already sounding voices retain their deadlines and release tails.

Changing a material's period starts its new cycle at the reserved old entry.
Content-only edits preserve its origin and cycle count. Tempo changes preserve
the musical reservation; its physical sample position follows the transport.
A changed finite occurrence with no later entry keeps its current phrase. A
newly added finite occurrence whose authored start has already passed is skipped
for the rest of that Play; an internal material-grid entry must not make it join
mid-occurrence. The latest accepted score becomes eligible from the beginning
after Stop then Play. New unbounded Pattern materials still wait for the next
entry of their own source grid, without backfilling earlier notes.

### Material periods and addresses

Mini lowering records authored periods rather than trying to infer
repetition from generated events. Literals have a one-cycle entry period;
`slow` and `fast` scale it. Ordinary stacks keep independent members, including
when gain or filtering wraps the stack. `every` and `jux` form one material with
the input's entry period: their changing values need not repeat every entry.

An entry's address is its document node path: a reference use keeps its
address when siblings are reordered inside the same stack, and repeated uses
of the same name use occurrence order. Members of an anonymous pattern without
a document use positions. Restructuring a stack can therefore create new
addresses. This is not semantic identity inference from text similarity.

### Content comparison

Library callers can use `material()` to make an expression indivisible, and
`PatternDoc` node IDs to address it. Addresses identify edits; content
comparison does not depend on them. Scalar notes, sounds, controls, silence, and their
combinations track content automatically. `same_content` answers whether two
patterns have known equal content without exposing the representation.
Control values do not expose mutable storage: `set` and `merge` return new
values, and `entries` returns an owned copy. Editing an event's exported controls
cannot change its source pattern or invalidate content comparison.

`TimeTransform` describes a known Fast, Slow, or Reverse operation. It can apply
the operation, repeat it with `every`, or create a stereo `jux` expression.
Its execution and identity are owned together. `select_control` selects events
by control presence or exact value; routing adapters need no identity strings.

Arbitrary queries from `Pat::from_query` and ordinary callback-based `filter_map`,
`every`, and `jux` remain supported. Their content is unknown, so edits are
conservatively replaced. Grouping or applying a known transform cannot turn
unknown content into known content. Callers cannot attach a content identifier
to arbitrary code. Generic `Pat::pure` also remains unknown; use the scalar
control constructors for automatically tracked control sources.

These changes require no additional authoring syntax or UI settings. Content
comparison, entry addressing, and event generation remain separate concerns.

### Acceptance and receipts

The browser Player prepares a complete source, its tempo/deadline plan,
and reconciled material states before changing Current song. Rejection preserves the previous song, transport,
and material reservations. Accepted plans are installed once; the owner does
not expose preparation tokens to its clients. See the
[Player contract](../docs/technical-reference.md#browser-player-ownership-and-source-updates).

Queued snapshots are adopted at the next render-block boundary; accepted
snapshots take effect immediately. A snapshot revision does not imply that all
changed materials are audible. `pending_material_change_count()` reports
changes waiting for a reserved entry, and `skipped_material_change_count()`
reports finite changes that cannot enter during this Play. These queries do
not describe transport activity or whether audio is audible.

The browser owner limits the score to 256 source and retained material entries.
`PlaybackSnapshot::material_count()` counts all source entries, including future
song occurrences, independently of the current play position. The atomic
`accept_playback` operation also counts old entries waiting for replacement
or removal. Capacity returns at their boundaries, or through Restart after the
new source passes admission. Other scheduler entry points remain unbounded.

Worklet receipts report command acceptance and an owner projection immediately,
not after a rendered block. The UI shows Play/Pause, a separate Restart command,
and nonzero Pending/Skipped material counts. Owner acceptance is distinct from
audible material replacement.

Reconciliation and event selection are deterministic functions. The playback
owner installs their returned states; the scheduler owns clocks and voice
lifetimes. Parsing, metadata construction, and event queries still allocate.

Lowering constructs prepared snapshots whose timing, identity, and source
metadata are already valid. Reconciliation parses each prepared entry and the
transport position into one exclusive runtime state. Rendering consumes that
state directly: it does not repeat validation, interpret a missing boundary, or
turn a rejected combination into a no-op.

## Explicit voice control

```mbt check
///|
test "edit orchestration stages a replacement and reconciles active voices" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let pool = @moondsp.VoicePool(
    @moondsp.BoundTemplate::of(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
          (
            "env",
            @moondsp.DspNode::adsr(
              attack=0.00001,
              decay=0.0001,
              sustain=0.7,
              release=0.0003,
            ),
          ),
          (
            "amp",
            @moondsp.DspNode::envelope_gain(
              input="osc",
              envelope="env",
              amount=1.0,
            ),
          ),
          ("out", @moondsp.DspNode::output("amp")),
        ]),
      ),
      [
        @moondsp.ControlBinding::graph(
          key=@moondsp.Control::Note,
          node="osc",
          param=@moondsp.GraphParam::Frequency,
        ),
        @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
      ],
    ),
    ctx,
    max_voices=4,
  )
  let pools = @scheduler.VoicePools::VoicePools()
  let lead_pool = pools.add(pool)
  let sched = try! @scheduler.PatternScheduler::PatternScheduler(
    tempo=@scheduler.Tempo::from_bpm(120.0).unwrap(),
    ctx~,
    pools~,
    route=_ => lead_pool,
  )
  let edited = try! @identity.PatternNodeId::from_string("docs:lead")
  let replacement_root = try! @identity.PatternNodeId::from_string(
    "docs:replacement",
  )
  let lead = @score.Sound::Note(@score.Instrument::default(), pitch=60.0)
  let active_doc = @pattern.PatternDoc::atom(
    id=edited,
    value=@score.ScoreEvent(lead),
    content=lead.content(),
  )
  let active_snapshot = try! active_doc.lower()

  let next = @score.Sound::Note(@score.Instrument::default(), pitch=67.0)
  let replacement_doc = @pattern.PatternDoc::atom(
    id=replacement_root,
    value=@score.ScoreEvent(next),
    content=next.content(),
  )
  let replacement = try! replacement_doc.lower()
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(active_snapshot.looping().unwrap()),
  )
  sched.render_block(left, right)
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  let refused = sched.queue_pattern_snapshot_effect(
    @scheduler.PlaybackSnapshot::pattern(replacement.looping().unwrap()),
    @scheduler.PatternVoiceScope::node(edited),
    @scheduler.ActiveVoiceEffect::Release,
    outcome,
  )

  assert_true(refused is None)

  assert_eq(outcome.retuned_voice_count, 0)
  assert_eq(outcome.detached_note_count, 1)
  assert_eq(sched.active_note_count(), 0)
}
```
