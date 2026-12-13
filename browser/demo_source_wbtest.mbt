///|
fn parse_then_tick(
  osc : @moondsp.Oscillator,
  noise : DemoSource,
  source_id : Int32,
  freq_hz : Double,
  sample_rate : @moondsp.SampleRate,
) -> Float {
  if source_id == 4 {
    return noise.tick_source(source_id=4, freq_hz=440.0)
  }
  let step = @moondsp.PhaseStep::from_hz(freq_hz, sample_rate) catch {
    _ => return 0.0
  }
  let waveforms : FixedArray[@moondsp.Waveform] = [Sine, Saw, Square, Triangle]
  osc.tick_waveform(waveform=waveforms[source_id], step~)
}

///|
test "tick_source plays what PhaseStep gives, and 0.0 where it raises" {
  let rates = [44100.0, 48000.0, 96000.0]
  let freqs = [
    0.0,
    220.0,
    440.0,
    -440.0,
    24000.0,
    0.0 / 0.0,
    1.0 / 0.0,
    -1.0 / 0.0,
  ]
  for rate_hz in rates {
    let sample_rate = try! @moondsp.SampleRate(rate_hz)
    for source_id in 0..<5 {
      for freq_hz in freqs {
        let source = DemoSource(sample_rate)
        let osc = @moondsp.Oscillator()
        let noise = DemoSource(sample_rate)
        assert_eq(
          source.tick_source(source_id~, freq_hz~),
          parse_then_tick(osc, noise, source_id, freq_hz, sample_rate),
        )
        assert_eq(
          source.tick_source(source_id~, freq_hz=440.0),
          parse_then_tick(osc, noise, source_id, 440.0, sample_rate),
        )
      }
    }
  }
}
