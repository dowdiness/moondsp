# transport

The musical clock of moondsp. One cycle is a 4/4 bar; a `Tempo` counts beats
per minute from 0.001 through 1000, to the nearest 0.001. A `Clock` holds an
exact musical position at an integer sample and converts positions to the first
sample at or after them. The scheduler plays patterns on it.

A `Sequencer[T]` plays a repeating cycle of equal steps on its own clock,
without a graph, voice pool or scheduler, for small instruments. Each step is a
payload or a rest. Per block, `begin_block` advances the clock, then
`next_onset` returns each onset's payload in step order and `onset_offset`
where it falls in the block. Neither allocates.

```mbt check
///|
test "four on the floor at 48 kHz and 120 BPM" {
  let steps = [ for i in 0..<16 => if i % 4 == 0 { Some(i) } else { None } ]
  let sequencer = @transport.Sequencer::Sequencer(
    steps,
    @transport.Tempo(120.0),
    sample_rate=48000.0,
  )
  sequencer.start()
  let frames = @transport.BlockFrames::BlockFrames(256)
  let onsets = []
  for block in 0..<300 {
    guard sequencer.begin_block(frames) is None else { fail("out of range") }
    while sequencer.next_onset() is Some(step) {
      onsets.push((block * 256 + sequencer.onset_offset(), step))
    }
  }
  assert_eq(onsets, [(0, 0), (6000 * 4, 4), (6000 * 8, 8), (6000 * 12, 12)])
}
```

Construction and preparation raise; per-block operations return
`TransportError?`. `examples/step_hits` drives one voice with a sequencer.
