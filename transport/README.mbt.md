# Step sequencing on a shared clock

A `Clock` sets the tempo. A `StepRate` sets the spacing between steps.
The number of entries in `Steps` sets the loop length. Each entry holds
`Some(hit)` or a rest (`None`). A `Track` plays those steps on the clock.

## Play seven sixteenths over a four-beat kick

In 4/4, one clock cycle is one bar. Both instruments advance every 6,000
samples at 48 kHz and 120 BPM. The hi-hat wraps every seven steps. At the
start of bar two the kick is back on step zero and the hi-hat is on step
two. Both return to zero together after 112 steps.

Advance the shared clock once per block. Then open each track and drain
its events before advancing the clock again. The
[step-hits instrument](../examples/step_hits/step_hits.mbt) shows how to
render audio between hits using the sample offsets.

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

- `Sequencer` drives one track with a private clock. It opens the clock
  and the track together. Read events from `player.track`.
- `set_loop_length` returns `Accepted`, `TooShort` below one, or `TooLong`
  above `max_steps()`. A rejected edit leaves all previous edits intact.
- Use `notes[i]` for indices in `0..<notes.length()`. Out-of-range access
  aborts. Outside the audio callback you can use `for i, hit in notes`.
- Each track takes its own copy of the current edits, length and rate
  when it opens a fresh running block. Two tracks can share the same
  `Steps`. To change them together, edit before either opens its block.
- Serialize reads and edits in the host. Keep payloads immutable and
  replace whole entries. Copies of a slot share the object it contains.

## Play a fill and return to the main pattern

Bind the fill once with `track.cue`. Calling `play()` selects a pattern for
the next block. The last selection wins. Both patterns follow the clock
even while silent, so returning to the main pattern preserves its timing.

## Read events and observe the playhead

All three methods advance the same track. Indices count from zero in the
playing loop. Offsets count samples from the beginning of the block.

| Need | Loop condition |
|---|---|
| Audio rendering with preallocated storage | `while track.borrow_next_step() is Some(step)` |
| A value to keep, including rests | `while track.next_step() is Step(index~, offset~, payload~)` |
| Only hits | `while track.next_onset() is Step(offset~, payload=Some(hit), ..)` |

A rest has an empty payload. Only the end of the block returns `End` or,
for a borrowed step, `None`. Read `step.index`, `step.offset` and
`step.payload` before the next read or block change. The track reuses
the same view.

The playhead follows the clock at the exclusive end of the block.
`track.playhead.index()`, `payload()` and the exact fractional `phase()`
in `[0, 1)` are independent of how many events you have consumed.

`BlockUnread` means the current block still needs draining. Opening a
drained block twice never replays it. At the clock limit, a shared
`Clock` returns `Exhausted` and a `Sequencer` returns `ClockExhausted`.
Calling `start()` resets time to zero.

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
reference cannot free memory in the callback. Use `borrow_next_step()`
for audio. Retained events and rational phase values can allocate on WasmGC.

For a display, create a `LoopView` once. Its `read()` returns a read-only
slice of the editable loop without allocating. The slice reflects slot
edits and keeps its original length. Read it again after resizing.
On WasmGC the optional display caches one slice per possible length.
Playback alone needs no such cache.

## Migrate existing step sequencers

| Previous API | Current API |
|---|---|
| `Steps(pattern[:], cycles=2)` | `Steps::over(pattern[:], cycles=2)` |
| `StepLayout(steps_per_cycle=8, cycles=2)` | `StepLayout::per_cycle(steps_per_cycle=8, cycles=2)` |
| `Steps::from_layout(layout, rule)` | `Steps::generate(layout, rule)` |
| `StepCursor(steps, clock)` | `Track(steps, clock)` |
| `sequencer.next_step()` | `sequencer.track.next_step()` |
| `step.is_empty()` | `step is End` |
| `current_step()` and `step_phase()` | `track.playhead.index()` and `track.playhead.phase()` |
| `play(other)` | Bind `fill = track.cue(other)` once and call `fill.play()` |
| `OnsetsUnread` | `BlockUnread` |

Use `layout.loop_length` and `layout.step_rate`. For fixed whole-cycle
drum grids, use `@step_score.GridShape` with its read-only `steps_per_cycle`
and `cycles` fields. Grid validation raises `@step_score.GridError`.
