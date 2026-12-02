///|
fn parse_then_tick(
  osc : @dsp.Oscillator,
  noise : @dsp.DemoSource,
  source_id : Int32,
  freq_hz : Double,
  sample_rate : Double,
) -> Double {
  let sample_rate = @dsp.SampleRate(sample_rate) catch { _ => return 0.0 }
  if source_id == 4 {
    return noise.tick_source(source_id=4, freq_hz=440.0, sample_rate=48000.0)
  }
  let step = @dsp.PhaseStep(freq_hz, sample_rate) catch { _ => return 0.0 }
  let waveforms : FixedArray[@dsp.Waveform] = [Sine, Saw, Square, Triangle]
  osc.tick_waveform(waveform=waveforms[source_id], step~)
}

///|
test "prop: tick_source plays what the raising parsers give, and 0.0 where they raise" {
  @qc.quick_check_fn(
    fn(input : (UInt64, UInt64, UInt32)) {
      let (freq_bits, rate_bits, id_bits) = input
      let source_id = (id_bits % 5U).reinterpret_as_int()
      let freq_hz = any_double(freq_bits)
      let sample_rate = any_double(rate_bits)
      let source = @dsp.DemoSource()
      let osc = @dsp.Oscillator()
      let noise = @dsp.DemoSource()
      source.tick_source(source_id~, freq_hz~, sample_rate~) ==
      parse_then_tick(osc, noise, source_id, freq_hz, sample_rate) &&
      source.tick_source(source_id~, freq_hz=440.0, sample_rate=48000.0) ==
      parse_then_tick(osc, noise, source_id, 440.0, 48000.0)
    },
    max_success=2000,
  )
}
