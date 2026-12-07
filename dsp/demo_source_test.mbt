///|
fn parse_then_tick(
  osc : @dsp.Oscillator,
  noise : @dsp.DemoSource,
  source_id : Int32,
  freq_hz : Double,
  sample_rate : @dsp.SampleRate,
) -> Double {
  if source_id == 4 {
    return noise.tick_source(source_id=4, freq_hz=440.0)
  }
  let step = @dsp.PhaseStep(freq_hz, sample_rate) catch { _ => return 0.0 }
  let waveforms : FixedArray[@dsp.Waveform] = [Sine, Saw, Square, Triangle]
  osc.tick_waveform(waveform=waveforms[source_id], step~)
}

///|
test "prop: tick_source plays what PhaseStep gives, and 0.0 where it raises" {
  @qc.quick_check_fn(
    fn(input : (UInt64, UInt64, UInt32)) {
      let (freq_bits, rate_bits, id_bits) = input
      let sample_rate = @dsp.SampleRate(any_double(rate_bits)) catch {
        _ => return true
      }
      let source_id = (id_bits % 5U).reinterpret_as_int()
      let freq_hz = any_double(freq_bits)
      let source = @dsp.DemoSource(sample_rate)
      let osc = @dsp.Oscillator()
      let noise = @dsp.DemoSource(sample_rate)
      source.tick_source(source_id~, freq_hz~) ==
      parse_then_tick(osc, noise, source_id, freq_hz, sample_rate) &&
      source.tick_source(source_id~, freq_hz=440.0) ==
      parse_then_tick(osc, noise, source_id, 440.0, sample_rate)
    },
    max_success=2000,
  )
}
