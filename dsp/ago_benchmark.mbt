///|
test "bench/ago" (b : @bench.T) {
  let ago = Ago(
    longest_s=0.3,
    turns=CanGrow,
    block_size=128,
    sample_rate=SampleRate(48000.0),
  )
  let time = AudioBuffer::filled(128, init=0.3)
  let noise = Noise(1)
  let input = AudioBuffer::filled(128)
  for i in 0..<128 {
    input.set(i, noise.tick())
  }
  let output = AudioBuffer::filled(128)
  ago.set_times(time, 0, 128)
  b.bench(name="set_times", fn() { ago.set_times(time, 0, 128) })
  b.bench(name="reach", fn() { b.keep(ago.reach(0, 128)) })
  b.bench(name="read", fn() {
    ago.read(output, 0, 128)
    b.keep(output.get(5))
  })
  b.bench(name="write", fn() { ago.write(input, 0, 128) })
  let filter = Svf(q=QFactor(0.707))
  let cutoff = AudioBuffer::filled(128, init=1500.0)
  let rate = SampleRate(48000.0)
  b.bench(name="svf", fn() {
    for i in 0..<128 {
      output.set(
        i,
        filter.tick_mode(
          input.get(i),
          cutoff=CutoffFrequency::nearest_hz(cutoff.get(i), rate),
          mode=LowPass,
        ),
      )
    }
  })
}
