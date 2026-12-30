///|
/// One voice of each wave, whose pitch is computed at every sample.
test "bench/process/waves" (b : @bench.T) {
  for
    name, waveform in {
      "sine": @dsp.Waveform::Sine,
      "saw": Saw,
      "square": Square,
    } {
    let patch : Patch[Unit] = Patch::build(p => {
      let pitch = p.sine(5.0).gain(3.0) + p.constant(440.0)
      p.oscillator(pitch, waveform~)
    })
    let graph = PatchRuntime(
      patch,
      DspContext(sample_rate=SampleRate(48000.0), block_size=128),
    )
    b.bench(name~, () => graph.process())
  }
}
