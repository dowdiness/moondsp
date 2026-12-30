///|
/// One voice whose amount moves, beside the same one without a bend.
test "bench/process/waveshape" (b : @bench.T) {
  let voices : Map[String, (Signal[Unit], Signal[Unit]) -> Signal[Unit]] = {
    "plain": (wave, amount) => wave * amount,
    "warm": (wave, amount) => wave.warm(amount),
    "fold": (wave, amount) => wave.fold(amount),
    "crush": (wave, amount) => wave.crush(amount),
    "rate": (wave, amount) => wave.rate(amount.gain(2000.0)),
  }
  for name, voice in voices {
    let patch : Patch[Unit] = Patch::build(p => {
      let amount = p.sine(5.0).gain(1.5) + p.constant(3.0)
      voice(p.sine(440.0), amount)
    })
    let graph = PatchRuntime(
      patch,
      DspContext(sample_rate=SampleRate(48000.0), block_size=128),
    )
    b.bench(name~, () => graph.process())
  }
}
