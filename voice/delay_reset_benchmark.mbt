///|
/// Prepared-slot steal cost across Delay capacities.
///
/// `note_on` reuses the slot's prepared voice and calls
/// `reset_runtime_state`, which resets every DelayLine. These rows exist to
/// show that active-slot steal no longer scales with delay capacity.
fn delay_reset_voice_patch(
  max_delay : Double,
) -> @graph.Patch[@control.Control] raise @graph.PatchError {
  let delay = if max_delay < 0.05 { max_delay } else { 0.05 }
  @graph.Patch::build(p => {
    let osc = p.oscillator(
      p.param(@control.Control::Note, default=220.0),
      waveform=Saw,
    )
    let noise = p.noise(seed=42U).gain(0.2, bind=@graph.ParamBind(Gain))
    let mix = osc + noise
    let env = p.adsr(
      attack=0.005,
      decay=0.01,
      sustain=0.6,
      release=0.05,
      gate=p.gate(Gate),
    )
    let amp = mix * env
    let filter = amp.biquad(
      mode=LowPass,
      cutoff_hz=1200.0,
      q=0.707,
      cutoff_bind=@graph.ParamBind(Lpf),
    )
    let trim = filter.gain(0.7, bind=@graph.ParamBind(Room))
    trim.delay(max_delay~, delay~, feedback=0.3)
  })
}

///|
test "bench/voice/prepared_steal_delay_reset" (b : @bench.T) {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  for max_delay in [0.1, 1.0, 10.0] {
    let template = delay_reset_voice_patch(max_delay)
    let pool = VoicePool(template, ctx, max_voices=1)
    let notes : Array[Map[@control.Control, Double]] = Array::makei(64, i => {
      Map::from_array([
        (Note, 220.0 + i.to_double()),
        (Gain, 0.1 + i.to_double() / 1000.0),
        (Lpf, 900.0 + i.to_double() * 10.0),
        (Room, 0.3 + i.to_double() / 1000.0),
      ])
    })
    let start = StartedNote()
    ignore(pool.note_on(notes[0], into=start))
    let mut fi = 0
    b.bench(name="active_steal_cap_\{max_delay}s", fn() {
      ignore(pool.note_on(notes[fi], into=start))
      fi = (fi + 1) % 64
    })
  }
}
