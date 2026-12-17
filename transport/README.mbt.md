# transport

The musical clock of moondsp, and a step sequencer on it that needs no graph,
voice pool or scheduler. `examples/step_hits` drives one voice with it.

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

## Steps, and editing them while playing

`Steps[T]` is a loop of 1 to 65536 equal steps, each a payload or a rest.
Reserve enough space with `max_steps`. A written pattern starts with rests
in the spare slots. Shortening the loop hides its tail. Extending the loop
restores those slots, including any earlier edits.

Read and write the table like an array: `steps[i]` and
`steps[i] = Some(payload)` or `None`, and iterate with `for i, step in steps`.
An index outside `0..<steps.length()` aborts, as it does for an array.

A `Sequencer[T]` plays one `Steps` on its clock: `Sequencer(steps, tempo,
sample_rate~)`, and `play(other)` to play another table or loop length. Edits
and `play` may be made at any time and apply from the next block's first
sample: the block being read keeps its table and loop length. A replacement
uses the same clock position and tempo, so it may begin partway through its
loop instead of replaying step zero.

Steps keep the table being edited apart from the one a block reads, and copy
the edits across when a block begins. One `Steps` should be played by one
sequencer or cursor at a time: a second reader that begins a block while the
first is still reading one would copy edits into the table the first is
reading.

An edit stores the `T?` it is given. A `Double?` is a separate object on
wasm-gc and native, so make those options before playing and reuse them, as
`scripts/render_allocations` does. An option of an `Int`, an enum or a struct
is not.

## Sharing one clock across multiple step patterns

When an instrument plays several tracks in lockstep, create one `Clock` with
`Clock::at_start(tempo, sample_rate)` and attach a `StepCursor[T]` per track
with `StepCursor(steps, clock)`. Call `clock.start()`, `clock.stop()`,
`clock.set_tempo(tempo)`, and `clock.begin_block(frames)` once on the shared
clock; then call `cursor.begin_block()` and drain each cursor with
`next_onset() -> NextOnset[T]` or `next_step() -> NextStep[T]`. Every cursor observes tempo changes, stops, and restarts at
the exact same sample, and shares the same zero-allocation guarantees as
`Sequencer[T]`.

## Observing all steps (including rests) and step phase

To observe every step boundary in a block—including rests (`None`)—for playhead
UIs or LEDs, drain the block with `next_step() -> NextStep[T]`, which returns a
`#valtype` struct carrying `status`, `index`, `offset`, and `payload`.
`next_step` and `next_onset` share the same block cursor and draining contract,
and report identical sample offsets and payloads on every `Some(_)` step.

For realtime recording quantization, query the playhead at the current clock
position with `current_step() -> Int32` and `step_phase() -> @time.Rational`
(exact reduced fraction in `[0, 1)`, matching `Clock::position() -> @time.Rational`;
call `.to_double()` for a float phase).
The step index is relative to the whole loop, not just the current clock cycle.
All queries are zero-allocation, overflow-safe across the full clock range, and
independent of block partition size.
