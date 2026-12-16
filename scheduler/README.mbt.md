# Scheduler

The scheduler bridges identity-bearing pattern/song snapshots to a set of
instruments, each a bound voice pool. One scheduler owns the clock, the
accepted score, and the active notes for every instrument; it routes each event
to the pool its `@sound.Sound` names and mixes all instruments into the caller's buffers. Edit orchestration helpers let UI or authoring code stage a replacement
snapshot, choose how already-sounding voices should be reconciled, and
optionally apply live graph-control changes to matching active voices before the
replacement is accepted at the next block boundary. The browser Player instead
selects a sealed program. It owns future onsets immediately. Old voices and
carried starts retain their clocks and attribution. Explicit voice-control
helpers below are separate operations.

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
  compiled scores for the browser host and offline renderers (ADR-0029).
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
| **Scheduler Engine** | `OfflineRenderer`, `VoicePools`, `PoolId` | `OfflineRenderer(...)`, `VoicePools::add`, `OfflineRenderer::play`, `OfflineRenderer::replace`, `OfflineRenderer::render` |
| **Playback & Snapshots** | `OfflineRenderer`, `PlaybackSnapshot` | `OfflineRenderer::queue_playback_snapshot`, `OfflineRenderer::accept_playback_snapshot`, `PlaybackSnapshot::pattern`, `PlaybackSnapshot::song`, `PlaybackSnapshot::query` |
| **Timing & Transport** | `OfflineRenderer` | `OfflineRenderer::set_tempo`, `OfflineRenderer::bpm`, `OfflineRenderer::cycle_position`, `OfflineRenderer::sample_at`, `OfflineRenderer::sample_counter`, `OfflineRenderer::reset_transport` |
| **Voice Scopes & Reconciliation** | `PatternVoiceScope`, `SongVoiceScope`, `ActiveVoiceEffect` | `PatternVoiceScope::node`, `SongVoiceScope::section`, `SongVoiceScope::occurrence`, `OfflineRenderer::apply_pattern_voice_effect`, `OfflineRenderer::apply_song_voice_effect`, `OfflineRenderer::queue_pattern_snapshot_effect`, `OfflineRenderer::queue_song_snapshot_effect`, `ActiveVoiceEffectOutcome` |
| **Controls & Notes** | `RetuneBatch` | `OfflineRenderer::active_note_count`, `OfflineRenderer::rejected_note_count` |

`render(output=output.mut_view(), reverb_send?~, delay_send?~)` renders dry stereo from
the current snapshot into `output` and optionally writes post-pan,
pre-master-gain `reverb_send` and `delay_send` stereo buses in the same pass.
It accepts any queued replacement at block start and advances one block on
success; enabling or disabling sends does not change dry playback.

The caller owns the `StereoBuffer` values. Each must hold at least the
configured block size, and their backing storage must not overlap. Buffers do
not need to be pre-cleared. It returns `ClockStatus::Exhausted` when the clock limit silences the
block, if any.

## Transport

The `OfflineRenderer(tempo~, ctx~, pools~, route~)` constructor plays the
voice pools in `pools`, a `VoicePools`, as they are when it is made. `route`
returns the `PoolId` that `VoicePools::add` gave the pool that plays a sound;
an onset routed to a pool the scheduler does not play starts no voice and
counts in `rejected_note_count()`. At note-on the voice reads the event's
controls, and a note's pitch as `Note`. It raises `UnsupportedFormat`
(`UnsupportedSampleRate` or `UnsupportedBlockSize`) for a DSP context the
transport cannot count. Use `sample_at(position)` for conversion
against the current clock; an absolute sample count and a BPM alone cannot describe an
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
upward); `@transport.Tempo(bpm)` raises `TempoOutOfRange` outside that range. Sample
rates must be integral, from 1 through 384000 Hz; block sizes must be
1–65536: `@transport.SampleRate(hz)` raises `InvalidSampleRate` and
`@transport.BlockFrames(frames)` raises `InvalidBlockSize` otherwise.
These are numeric implementation bounds, not musical units.
BPM counts beats, and one source cycle is four beats (a 4/4 bar): 120 BPM
advances 0.5 cycles per second, so a four-step pattern plays quarter notes.


Song tempo edits can continue on the browser's existing playback path.
`Playback::replace` refuses, with `ArrangementChanged`, a Playing/Paused update arranged
differently: other occurrence ids, starts or ends, another repetition, or a
switch between pattern and song (ADR-0033). A Ready/Ended Update may select a
new arrangement without starting it.

### Migrating tempo and snapshot observation

The Player-owner cutover removes the following APIs without compatibility aliases:

| Removed API | Replacement |
|---|---|
| `normalize_bpm(value)` | `@transport.Tempo(value)` raises `TempoOutOfRange` outside 0.001–1000 BPM; read the normalized value with `Tempo::bpm()` |
| `OfflineRenderer::validate_bpm(value)` | Call `set_tempo(tempo)` with a `@transport.Tempo(value)`; it raises `FitError` and changes nothing on refusal |


`@transport.Tempo(bpm)` validates and normalizes a number, not a running clock's
representability. Do not replace `validate_bpm` with a pure scalar check followed
by separate mutations. The mutating operations preflight clocks and active
deadlines before changing anything. `Playable(scheduler, snapshot, tempo,
material_limit=limit)` checks the incoming snapshot. `start(playable)` plays
it from zero. `replace(playable)` continues the performance or raises
`ReplaceError::ArrangementChanged` without changing playback.

Queued snapshots are adopted at the next render-block boundary.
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

`.gate(n)` sets each event's sounding-duration ratio (`GateRatio`, 0 through 1) without
moving its onset or changing the pattern period. Factors finer than one
billionth are rounded before event arithmetic to keep later-cycle endpoints
representable. The shortened endpoint follows tempo edits. An explicit
`.hold(s)` keeps its physical-seconds behavior and overrides the event-derived
endpoint.

## Pattern edits

The old score owns starts strictly before the cut at the next unrendered
sample. Only the accepted score owns later starts, including starts exactly
at the cut. It cannot retrigger a note already underway. A fractional start
rounded onto the cut dispatches first, even across a paused edit. Voices keep
their original signal clocks through release. Restart discards both voices
and carried starts.

A Loop keeps its position from the beginning of the run. Unchanged members
inherit their entry ticks; changed members restart their fades at the cut.
A Song uses the authored position of each occurrence in its repetition.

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

The Player checks arrangement, tempo, format and control work before changing
playback. Refusal leaves the transport, voices, effects and carry untouched.
The 256-member limit applies to the candidate, including future occurrences.
Older scores supply no future queries. Only live followers and a single batch
of carried onsets can still need their signal data. See the
[Player contract](../docs/technical-reference.md#browser-player-ownership-and-source-updates).

## Explicit voice control

```mbt check
///|
test "edit orchestration stages a replacement and reconciles active voices" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let patch : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    let osc = p.oscillator(p.param(Note, default=440.0), waveform=Sine)
    let env = p.adsr(
      attack=0.00001,
      decay=0.0001,
      sustain=0.7,
      release=0.0003,
      gate=p.gate(Gate),
    )
    osc.shaped_by(env, level=1.0)
  })
  let pool = @moondsp.VoicePool(patch, ctx, max_voices=4, gate_key=Gate)
  let pools = @scheduler.VoicePools::VoicePools()
  let lead_pool = pools.add(pool)
  let sched = try! @scheduler.OfflineRenderer::OfflineRenderer(
    tempo=@transport.Tempo(120.0),
    ctx~,
    pools~,
    route=_ => lead_pool,
  )
  let edited = try! @identity.PatternNodeId::from_string("docs:lead")
  let replacement_root = try! @identity.PatternNodeId::from_string(
    "docs:replacement",
  )
  let lead = @sound.Sound::Note(@sound.Instrument::default(), pitch=60.0)
  let active_doc = @pattern.PatternDoc::atom(
    id=edited,
    value=@score.ScoreEvent(lead),
    content=lead.content(),
  )
  let active_snapshot = try! active_doc.lower()

  let next = @sound.Sound::Note(@sound.Instrument::default(), pitch=67.0)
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
  assert_true(
    sched.render(output=@moondsp.StereoBuffer(left~, right~).mut_view())
    is Completed,
  )
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  let refused = sched.queue_pattern_snapshot_effect(
    @scheduler.PlaybackSnapshot::pattern(replacement.looping().unwrap()),
    @scheduler.PatternVoiceScope::node(edited),
    @scheduler.ActiveVoiceEffect::Release,
    outcome,
  )

  assert_true(refused is Applied)

  assert_eq(outcome.retuned_voice_count, 0)
  assert_eq(outcome.detached_note_count, 1)
  assert_eq(sched.active_note_count(), 0)
}
```
