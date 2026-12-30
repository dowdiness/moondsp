///|
/// Two signals that move, through each calculation, beside their product.
test "bench/process/calculation" (b : @bench.T) {
  let voices : Map[String, (Signal[Unit], Signal[Unit]) -> Signal[Unit]] = {
    "product": (x, y) => x * y,
    "divide": (x, y) => x / y,
    "max": (x, y) => x.max(y),
    "min": (x, y) => x.min(y),
  }
  for name, voice in voices {
    let patch : Patch[Unit] = Patch::build(p => {
      voice(p.sine(440.0), p.sine(5.0) + p.constant(1.5))
    })
    let graph = PatchRuntime(
      patch,
      DspContext(sample_rate=SampleRate(48000.0), block_size=128),
    )
    b.bench(name~, () => graph.process())
  }
}
