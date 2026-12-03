///|
/// Prepared-slot steal cost across Delay capacities.
///
/// `note_on` reuses the slot's prepared voice and calls
/// `reset_runtime_state`, which resets every DelayLine. These rows exist to
/// show that active-slot steal no longer scales with delay capacity.
fn delay_reset_voice_nodes(
  max_delay : Double,
) -> @graph.GraphDocument raise @graph.GraphDocumentError {
  let delay = if max_delay < 0.05 { max_delay } else { 0.05 }
  @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 220.0)),
    ("noise", @graph.DspNode::noise(42U)),
    ("noise_gain", @graph.DspNode::gain("noise", 0.2)),
    ("mix", @graph.DspNode::mix("osc", "noise_gain")),
    (
      "env",
      @graph.DspNode::adsr(attack=0.005, decay=0.01, sustain=0.6, release=0.05),
    ),
    ("amp", @graph.DspNode::mul("mix", "env")),
    (
      "filter",
      @graph.DspNode::biquad(
        input="amp",
        mode=@dsp.BiquadMode::LowPass,
        cutoff_hz=1200.0,
        q=0.707,
      ),
    ),
    ("trim", @graph.DspNode::gain("filter", 0.7)),
    (
      "delay",
      @graph.DspNode::delay(input="trim", max_delay~, delay~, feedback=0.3),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
}

///|
test "bench/voice/prepared_steal_delay_reset" (b : @bench.T) {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  for max_delay in [0.1, 1.0, 10.0] {
    let template = @graph.AnalyzedGraph::analyze(
      delay_reset_voice_nodes(max_delay),
    )
    let pool = BoundVoicePool(
      @graph.BoundTemplate::of(template, [
        @graph.ControlBinding::graph(
          key=@control.Control::Note,
          node="osc",
          param=Frequency,
        ),
        @graph.ControlBinding::graph(key=Gain, node="noise_gain", param=Amount),
        @graph.ControlBinding::graph(key=Lpf, node="filter", param=Cutoff),
        @graph.ControlBinding::graph(key=Room, node="trim", param=Amount),
        @graph.ControlBinding::gate(key=Note, node="env"),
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
    let handle = Ref(VoiceHandle::from_parts(slot=-1, generation=-1))
    ignore(pool.note_on(notes[0], handle))
    let mut fi = 0
    b.bench(name="active_steal_cap_\{max_delay}s", fn() {
      ignore(pool.note_on(notes[fi], handle))
      fi = (fi + 1) % 64
    })
  }
}
