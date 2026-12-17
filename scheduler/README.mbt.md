# Scheduler

The scheduler places musical onsets and releases on the sample clock,
routes them to voice pools and mixes the resulting blocks. Choose the entry
point according to how the music is represented.

| Input | Entry point | Work during a block |
|---|---|---|
| Mini text or frozen Draft input | [`player.compile(source)`](../player/README.mbt.md), then `cue.start()` and `player.process()` | The player's `PatternScheduler` executes the admitted program in preallocated storage. |
| MoonBit patterns or songs | `renderer.play(music)`, then `renderer.render(output~)` | Queries the authoring model, including callbacks. This path may allocate and raise `OfflineRenderError`. |

Both paths use the same sample clock, placement arithmetic, voice pools and
mixer. The [clock contract](../docs/decisions/0047-exact-playback-clocks.md)
describes what the compiler proves and where a query can fail.

## Offline rendering

For a complete recording with effects and samples, use
[`@render.music(music)`](../render/README.mbt.md). To work one block
at a time, use the standard voices and their routing directly.

```moonbit nocheck
let renderer = @sounds.standard().offline_renderer(ctx)
let output = ctx.make_stereo_buffer()
renderer.play(@score.note(60.0) + @score.hit(Bd))
let status = renderer.render(output=output.mut_view())
```

The block renderer uses the sample store supplied by `ctx`. Pass `catalog`
for a custom sample layout and `load_sample` to install missing waveforms.
The loader returns `Unit` after installation or raises an error. For custom
voice routing, build an `OfflineRenderer(tempo~, ctx~, pools~, route~)` with
`VoicePools`.
Use the `PoolId` returned by `pools.add(pool)` to route each sound. The
constructor raises `SetupError` for unsupported sample rates or block
sizes. An optional `duck_trigger` must belong to those pools or construction
raises `InvalidDuckTrigger`. A route outside that set of pools or an invalid
onset value increments `rejected_note_count()`.

### Play a pattern or song

| What to play | Start from the beginning |
|---|---|
| A pattern, looping each entry at its own period | `renderer.play(pattern)` |
| A song once | `renderer.play(song)` |
| A song on repeat | `renderer.play(song.repeat())` |

`play` rewinds to sample zero. Each call to `render` writes up to one
block of audio. `song.repeat()` includes the opening rest on every pass and leaves
the original song unchanged. For a single pass, `renderer.song_end()`
reports `Reached(sample, position)` once the clock reaches the end of the
arrangement. A repeating song stays `Ahead`.

To inspect events first, capture the music with
`let snapshot = @scheduler.PlaybackSnapshot(song.repeat())`, then call
`snapshot.query(arc)`. Capturing the snapshot always succeeds. Continuous
playback checks the period and timing when you pass it to `play`, `replace`
or `queue`.

Both `play` and `replace` use an explicit `tempo` first, then the song's
written tempo. Without either they keep the current tempo. Queued edits
keep the clock running at its current tempo.

- `play(music, tempo?)` checks the music before rewinding. A pattern entry
  with an unknown period or a period greater than `@pattern.MAX_PERIOD`
  cycles raises `FitError::InvalidLoopPeriod`.
- `replace(music, tempo?)` continues at the next unrendered sample. It
  raises `OfflineEditError::ArrangementChanged` for a different arrangement
  and `Unfit(FitError)` when the music cannot play. A refusal leaves pending
  and running music intact.
- `queue(music)` stages music for the next block. If several changes arrive
  before then, the latest accepted change wins. `queue_pattern_edit` and
  `queue_song_edit` also update selected voices immediately after validation.
- `set_tempo(tempo)` preserves the current musical position. Only the
  remaining distance to musical onsets and releases changes.
- `sample_at(position)` converts against the current clock, including past
  tempo edits. `sample_counter()` reports its sample position.

`render(output=output.mut_view(), reverb_send?~, delay_send?~)` fills the
dry stereo output and optional post-pan, pre-master sends. The caller supplies
non-overlapping views. The output length sets the frame count, up to the
context's block size. Supply at least that much space for each send you
use. Each call clears the views before writing. Use a short view such as
`output.mut_view(end=17)` to stop after 17 frames. Control changes stay
on their original block boundaries across calls.

`Completed` and `Exhausted` are the two `@transport.ClockStatus` outcomes.
Exhaustion means a block or deadline is beyond the clock. A time that a
document query or control trace cannot represent raises
`OfflineRenderError::TimeOverflow`. The renderer checks all layers and
required samples before dispatching onsets. It commits the queued edit
after all control reads succeed. Edits queued by an observer during the
block apply on the next call. A time overflow clears voices and output
and leaves the sample counter and pending edit in place.
`OfflineRenderError::Sample(error)` leaves voices, position and queued edits
intact. `error.sample()` identifies the requested waveform. Check for
`ForeignCatalog`, `Missing`, `NotInstalled` or `LoadFailed(sample, cause)`.
Supply the waveform and retry the same block. An onset rounded to the next
block needs its waveform only when that block starts.

### Trace a note or hit back to the score

Use `doc.lower_tracked()` for a document whose atoms have source IDs.
Each time a tracked event starts, the renderer reports its sample and the
event that produced it. You can use the atom ID to highlight that part of
the score.

```mbt check
///|
pub fn highlight_notes(
  renderer : @scheduler.OfflineRenderer,
  doc : @pattern.PatternDoc[@score.ScoreEvent],
  highlight : (@identity.SourceAtomId) -> Unit,
) -> Unit raise {
  renderer.observe_onsets(Some((_, event) => highlight(event.origin().atom())))
  renderer.play(doc.lower_tracked())
}
```

Use `doc.lower()` to play the same music without source callbacks. Songs
preserve the tracking of their layers. Pass `None` to `observe_onsets` to
stop listening.

## Transport

A cycle lasts four beats. At 120 BPM the clock advances half a cycle per
second. `@transport.Tempo(bpm)` accepts 0.001–1000 BPM and rounds to the
nearest 0.001 BPM with ties upward. Sample rates are whole numbers from
1 through 384000 Hz. Blocks hold 1 through 65536 frames.

DSP processing splits at onsets and gate-offs. Boundaries round up to the
first sample at or after the musical instant. A fractional onset just before
a block ends may belong to the next sample block. It retains the original
score's attribution even across a tempo change or replacement.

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

## Explicit voice control in the offline renderer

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
  sched.queue(active_snapshot)
  assert_true(
    sched.render(output=@moondsp.StereoBuffer(left~, right~).mut_view())
    is Completed,
  )
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  let status = sched.queue_pattern_edit(
    replacement,
    @scheduler.PatternVoiceScope::node(edited),
    @scheduler.ActiveVoiceEffect::Release,
    outcome,
  )

  assert_true(status is Applied)

  assert_eq(outcome.retuned_voice_count, 0)
  assert_eq(outcome.detached_note_count, 1)
  assert_eq(sched.active_note_count(), 0)
}
```
