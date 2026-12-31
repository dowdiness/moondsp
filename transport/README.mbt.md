# Step sequencing on a shared clock

A `Clock` sets the tempo. A `StepRate` sets the spacing between steps.
The number of entries in `Steps` sets the loop length. Each entry holds
`Some(hit)` or a rest (`None`). A `Track` plays those steps on the clock.

## Play seven sixteenths over a four-beat kick

In 4/4, one clock cycle is one bar. Both instruments advance every 6,000
samples at 48 kHz and 120 BPM. The hi-hat wraps every seven steps. At the
start of bar two the kick is back on step zero and the hi-hat is on step
two. Both return to zero together after 112 steps.

```mbt check
///|
test "the hi-hat crosses the bar line" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let sixteenths = @transport.StepRate(steps=16)
  let four_on_the_floor = [
    for i in 0..<16 => if i % 4 == 0 { Some("kick") } else { None }
  ]
  let kick_steps = @transport.Steps(four_on_the_floor[:], sixteenths)
  let hat_steps = @transport.Steps(
    [Some("closed"), None, Some("closed"), None, Some("open"), None, None],
    sixteenths,
  )
  let kick = @transport.Track(kick_steps, clock)
  let hi_hat = @transport.Track(hat_steps, clock)
  let band = [kick, hi_hat]
  let beat = @meter.BlockFrames(24000)
  let mut hits = 0
  clock.start()
  for _ in 0..<4 {
    guard clock.next_block(beat) is Some(block) else { fail("expected block") }
    for track in band {
      while track.next(block) is Some(step) {
        if step.payload is Some(_) {
          hits += 1
        }
      }
    }
  }
  assert_eq(hits, 11) // Four kicks and seven hi-hats.
  assert_eq(kick.playhead.index(), 0)
  assert_eq(hi_hat.playhead.index(), 2)
}
```

Take the clock's next block once per audio callback, and read each track
with that block. A track cannot be read without it, so no part reads ahead
of the clock. A part that owns the clock returns the block to the parts
that follow it. The
[step-hits instrument](https://github.com/dowdiness/moondsp/blob/main/examples/step_hits/step_hits.mbt) shows how to
render audio between hits using the sample offsets.

To skip audio between blocks, call `clock.advance(n)` with the number of
samples to skip. Check for `Completed`, then take the next block as usual.
Once time has moved, a block that was open can no longer be read.
If a hit falls between the last skipped sample and the first sample of
that block, it plays at offset zero. Changing tempo before the next block
keeps that boundary intact.

## Choose how long a pattern lasts

| Musical intent | Call |
|---|---|
| Repeat seven steps every seven sixteenths | `Steps(pattern[:], StepRate(steps=16))` |
| Fit all seven steps evenly into one bar | `Steps::over(pattern[:], cycles=1)` |
| Fit seven steps evenly across two bars | `Steps::over(pattern[:], cycles=2)` |
| Play eighth-note triplets | `StepRate(steps=12)` |
| Play dotted eighths | `StepRate(steps=16, cycles=3)` |
| Advance once every two bars | `StepRate(steps=1, cycles=2)` |

Pass an array literal directly or use `pattern[:]` for an existing array.
Both constructors copy the entries. `Steps::over` sets the initial rate
from the pattern length and cycle count. Changing the length later keeps
that rate until you choose another one.

For generated patterns, `StepLayout(loop_length=7, step_rate=sixteenths)`
describes the same timing as the hi-hat above. Use
`StepLayout::per_cycle(steps_per_cycle=8, cycles=2)` for two bars of
eighths. `Steps::generate(layout, max_steps=32, rule)` calls the rule
once for each reserved index, in order, after validation.

## Edit a loop while it plays

Reserve enough space with `max_steps`. A written pattern starts with rests
in the spare slots. Shortening the loop hides its tail. Extending the loop
restores those slots, including any earlier edits.

```mbt check
///|
test "the editor sees the change before the player" {
  let sixteenths = @transport.StepRate(steps=16)
  let triplets = @transport.StepRate(steps=12)
  let notes = @transport.Steps(
    [Some("kick"), None, Some("snare")],
    sixteenths,
    max_steps=16,
  )
  let display = @transport.LoopView(notes)
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let track = @transport.Track(notes, clock)
  let block = @meter.BlockFrames(12001)
  clock.start()
  guard clock.next_block(block) is Some(b0) else { fail("expected b0") }
  assert_true(
    track.next_hit(b0) is Some({ offset: 0, payload: Some("kick"), .. }),
  )
  assert_eq(notes.set_loop_length(5), Accepted)
  notes.set_step_rate(triplets)
  notes[2] = Some("clap")
  assert_eq(display.read().length(), 5)
  assert_eq(track.playhead.length(), 3)
  assert_eq(track.playhead.payload(), Some("snare"))
  assert_true(
    track.next_hit(b0) is Some({ offset: 12000, payload: Some("snare"), .. }),
  )
  assert_true(track.next_hit(b0) is None)
  guard clock.next_block(block) is Some(b1) else { fail("expected b1") }
  assert_true(
    track.next_hit(b1) is Some({ offset: 3999, payload: Some("clap"), .. }),
  )
  assert_true(track.next_hit(b1) is None)
  assert_eq(track.playhead.length(), 5)
  assert_eq(track.playhead.step_rate(), triplets)
}
```

- `set_loop_length` returns `Accepted`, `TooShort` below one, or `TooLong`
  above `max_steps()`. A rejected edit leaves all previous edits intact.
- Use `notes[i]` for indices in `0..<notes.length()`. Out-of-range access
  aborts. Outside the audio callback you can use `for i, hit in notes`.
- Each track takes its own copy of the current edits, length and rate
  at its first read of a block. Two tracks can share the same `Steps`.
  To change them together, edit before either reads the block.
- Serialize reads and edits in the host. Keep payloads immutable and
  replace whole entries. Copies of a slot share the object it contains.

## Play a fill and return to the main pattern

Bind the fill once with `track.cue`. Calling `play()` selects a pattern for
the next block the track reads. The last selection wins. Both patterns
follow the clock even while silent, so returning to the main pattern
preserves its timing.

```mbt check
///|
test "a fill follows the beat already in progress" {
  let rate = @transport.StepRate(steps=16)
  let beat = @transport.Steps([Some("kick"), None, Some("snare")], rate)
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let track = @transport.Track(beat, clock)
  let fill = track.cue(@transport.Steps([Some("high"), Some("low")], rate))
  let frames = @meter.BlockFrames(6000)
  clock.start()
  guard clock.next_block(frames) is Some(b0) else { fail("expected b0") }
  assert_true(track.next(b0) is Some({ index: 0, payload: Some("kick"), .. }))
  assert_true(track.next(b0) is None)
  fill.play()
  guard clock.next_block(frames) is Some(b1) else { fail("expected b1") }
  assert_true(track.next(b1) is Some({ index: 1, payload: Some("low"), .. }))
  assert_true(track.next(b1) is None)
  track.main.play()
  guard clock.next_block(frames) is Some(b2) else { fail("expected b2") }
  assert_true(track.next(b2) is Some({ index: 2, payload: Some("snare"), .. }))
  assert_true(track.next(b2) is None)
}
```

## Read steps and observe the playhead

Both methods advance the same track. Indices count from zero in the
playing loop. Offsets count samples from the beginning of the block.

| Need | Loop condition |
|---|---|
| Every step, rests included | `while track.next(block) is Some(step)` |
| Only hits | `while track.next_hit(block) is Some(step)` |

A rest has an empty payload. `None` ends the block. Read `step.index`,
`step.offset` and `step.payload` before the next read: the track reuses
the same view, so copy what you want to keep.

A step arrives in its own block or not at all. Steps you leave unread
when the clock moves on are dropped, never played late. So are the steps
of a block that a track did not read. A block from an earlier callback
has no steps, and reading a block again after `None` replays nothing.

`next_block` returns `None` while the clock is stopped. At the clock's
limit it also returns `None` and `is_running()` stays true, so check that
if you need to tell the two apart. Calling `start()` resets time to zero.

The playhead is the clock's position in the pattern of the last block the
track read. `track.playhead.index()` and the exact fractional `phase()` in
`[0, 1)` are independent of how many steps you have read. After an edit to
the length, the rate, the cue or the timing, read the block before you
look at the playhead: until then it places the new position in the old
pattern.

### Setup and realtime limits

Invalid requests raise `StepLayoutError`. Match the known cases below
and include `@transport.StepLayoutError::..` for future cases.

| Error | What to check |
|---|---|
| `InvalidRate(steps, cycles)` | Both fields must be positive. Their product after fraction reduction must be at most 65,536. |
| `InvalidLoopLength(length)` | The initial loop needs 1 to 65,536 entries, including rests. |
| `InvalidCapacity(max_steps)` | Reserve 1 to 65,536 slots. |
| `LoopTooLong(length, max_steps)` | Increase the reservation to cover the initial loop. |

Create tracks, cues, rates and any boxed payloads before rendering. On
native, keep them alive until playback finishes so dropping a final
reference cannot free memory in the callback. Reading steps allocates
nothing. Rational phase values can allocate on WasmGC.

For a display, create a `LoopView` once. Its `read()` returns a read-only
slice of the editable loop without allocating. The slice reflects slot
edits and keeps its original length. Read it again after resizing.
On WasmGC the optional display caches one slice per possible length.
Playback alone needs no such cache. See the
[measurements and audit scope](https://github.com/dowdiness/moondsp/blob/main/docs/performance/2026-12-18-transport-polymeter.md).

## Migrate existing step sequencers

| Previous API | Current API |
|---|---|
| `Steps(pattern[:], cycles=2)` | `Steps::over(pattern[:], cycles=2)` |
| `StepLayout(steps_per_cycle=8, cycles=2)` | `StepLayout::per_cycle(steps_per_cycle=8, cycles=2)` |
| `Steps::from_layout(layout, rule)` | `Steps::generate(layout, rule)` |
| `StepCursor(steps, clock)` | `Track(steps, clock)` |
| `Sequencer(steps, tempo, sample_rate~)` | `clock = Clock::at_start(tempo, sample_rate)` and `Track(steps, clock)` |
| `sequencer.start()`, `stop()`, `set_tempo(tempo)` | The same on `clock` |
| `clock.begin_block(frames)`, `sequencer.begin_block(frames)` | `guard clock.next_block(frames) is Some(block) else { … }` |
| `track.begin_block()` | Nothing: the first read of a block opens it |
| `track.borrow_next_step()`, `track.next_step()` | `track.next(block)` |
| `track.next_onset()` | `track.next_hit(block)` |
| `is Step(index~, offset~, payload~)`, `is End` | `is Some({ index, offset, payload })`, `is None` |
| `BlockUnread` | Nothing: unread steps are dropped |
| `ClockExhausted`, `Exhausted` from a block | `None` while `is_running()` |
| `current_step()` and `step_phase()` | `track.playhead.index()` and `track.playhead.phase()` |
| `play(other)` | Bind `fill = track.cue(other)` once and call `fill.play()` |

Use `layout.loop_length` and `layout.step_rate`. For fixed whole-cycle
drum grids, use `@step_score.GridShape` with its read-only `steps_per_cycle`
and `cycles` fields. Grid validation raises `@step_score.GridError`.
