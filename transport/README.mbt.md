# transport

The musical clock of moondsp, and a step sequencer on it that needs no graph,
voice pool or scheduler. `examples/step_hits` drives one voice with it.

## Steps, and editing them while playing

`Steps[T]` is a loop of 1 to 65536 equal steps, each a payload or a rest.
`Steps(table[:])` repeats every clock cycle. `Steps::over_cycles(table[:], cycles=2)`
repeats every two cycles at the same BPM. The cycle count must be positive
and divide the table length exactly.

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
`next_onset()` / `onset_offset()` or `next_step()` / `step_offset()` /
`step_payload()`. Every cursor observes tempo changes, stops, and restarts at
the exact same sample, and shares the same zero-allocation guarantees as
`Sequencer[T]`.

## Observing all steps (including rests) and step phase

To observe every step boundary in a block—including rests (`None`)—for playhead
UIs or LEDs without changing `next_onset` / `onset_offset`, drain the block with
`next_step() -> Int32?`, `step_offset() -> Int32`, and `step_payload() -> T?`.
`next_step` and `next_onset` share the same block cursor and draining contract,
and report identical sample offsets and payloads on every `Some(_)` step.

For realtime recording quantization, query the playhead at the current clock
position with `current_step() -> Int32`, `step_phase() -> Double` (in
`[0.0, 1.0)`), and the exact reduced rational pair `step_phase_num() -> Int64` /
`step_phase_den() -> Int64` (matching `Clock::position_num` / `position_den`).
The step index is relative to the whole loop, not just the current clock cycle.
All queries are zero-allocation, overflow-safe across the full clock range, and
independent of block partition size.
