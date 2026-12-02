///|
/// Prepared-slot steal cost across Delay capacities.
///
/// `note_on_params4_id` reuses the compiled voice and calls
/// `reset_runtime_state`, which resets every DelayLine. These rows exist to
/// show that active-slot steal no longer scales with delay capacity.
fn delay_reset_voice_nodes(
  capacity : Int32,
) -> @graph.GraphDocument raise @graph.GraphDocumentError {
  let delay_samples = if capacity < 2400 { capacity } else { 2400 }
  @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 220.0)),
    ("noise", @graph.DspNode::noise(42U)),
    ("noise_gain", @graph.DspNode::gain("noise", 0.2)),
    ("mix", @graph.DspNode::mix("osc", "noise_gain")),
    (
      "env",
      @graph.DspNode::adsr(
        attack_ms=5.0,
        decay_ms=10.0,
        sustain=0.6,
        release_ms=50.0,
      ),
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
      @graph.DspNode::delay(
        input="trim",
        max_delay_samples=capacity,
        delay_samples~,
        feedback=0.3,
      ),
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
  for capacity in [4800, 48000, 480000] {
    let template = @graph.AnalyzedGraph::analyze(
      delay_reset_voice_nodes(capacity),
    )
    let pool = BoundVoicePool(
      template,
      ctx,
      @graph.ControlBindingBuilder(),
      max_voices=1,
    )
    let values = Array::makei(64, i => {
      (
        220.0 + i.to_double(),
        0.1 + i.to_double() / 1000.0,
        900.0 + i.to_double() * 10.0,
        0.3 + i.to_double() / 1000.0,
      )
    })
    let targets = ["osc", "noise_gain", "filter", "trim"].map(node => {
      pool.param_target(node, @graph.GraphParamSlot::Value0).unwrap()
    })
    let note_on = (value : (Double, Double, Double, Double)) => {
      ignore(
        pool.note_on_params4_id(
          targets[0],
          value.0,
          targets[1],
          value.1,
          targets[2],
          value.2,
          targets[3],
          value.3,
          0.0,
        ),
      )
    }
    note_on(values[0])
    let mut fi = 0
    b.bench(name="params4_active_steal_cap_\{capacity}", fn() {
      note_on(values[fi])
      fi = (fi + 1) % 64
    })
  }
}
