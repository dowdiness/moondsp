///|
/// Prepared-slot steal cost across Delay capacities.
///
/// `note_on` reuses the slot's prepared voice and calls
/// `reset_runtime_state`, which resets every DelayLine. These rows exist to
/// show that active-slot steal no longer scales with delay capacity.
fn delay_reset_voice_nodes(
  max_delay : Double,
) -> @graph.Patch[Unit] raise @graph.PatchError {
  let delay = if max_delay < 0.05 { max_delay } else { 0.05 }
  @graph.Patch([
    ("osc", @graph.Node::oscillator(@dsp.Waveform::Saw, 220.0)),
    ("noise", @graph.Node::noise(42U)),
    ("noise_gain", @graph.Node::gain("noise", 0.2)),
    ("mix", @graph.Node::mix("osc", "noise_gain")),
    (
      "env",
      @graph.Node::adsr(attack=0.005, decay=0.01, sustain=0.6, release=0.05),
    ),
    ("amp", @graph.Node::mul("mix", "env")),
    (
      "filter",
      @graph.Node::biquad(
        input="amp",
        mode=@dsp.BiquadMode::LowPass,
        cutoff_hz=1200.0,
        q=0.707,
      ),
    ),
    ("trim", @graph.Node::gain("filter", 0.7)),
    (
      "delay",
      @graph.Node::delay(input="trim", max_delay~, delay~, feedback=0.3),
    ),
    ("out", @graph.Node::output("delay")),
  ])
}

///|
test "bench/voice/prepared_steal_delay_reset" (b : @bench.T) {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  for max_delay in [0.1, 1.0, 10.0] {
    let template = delay_reset_voice_nodes(max_delay)
    let pool = VoicePool(
      template.with_controls([
        @graph.Binding::param(
          key=@control.Control::Note,
          node="osc",
          param=Frequency,
        ),
        @graph.Binding::param(key=Gain, node="noise_gain", param=Gain),
        @graph.Binding::param(key=Lpf, node="filter", param=Cutoff),
        @graph.Binding::param(key=Room, node="trim", param=Gain),
        @graph.Binding::gate(key=Gate, node="env"),
      ]),
      ctx,
      max_voices=1,
    )
    let notes : Array[Map[@control.Control, Double]] = Array::makei(64, i => {
      Map::from_array([
        (Note, 220.0 + i.to_double()),
        (Gain, 0.1 + i.to_double() / 1000.0),
        (Lpf, 900.0 + i.to_double() * 10.0),
        (Room, 0.3 + i.to_double() / 1000.0),
      ])
    })
    let start = StartedNote()
    ignore(pool.start_note(notes[0], into=start))
    let mut fi = 0
    b.bench(name="active_steal_cap_\{max_delay}s", fn() {
      ignore(pool.start_note(notes[fi], into=start))
      fi = (fi + 1) % 64
    })
  }
}
