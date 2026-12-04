///|
let exit_lfo_rate : @ref.Ref[Double] = Ref(2.0)

///|
let exit_cutoff : @ref.Ref[Double] = Ref(800.0)

///|
let exit_gain : @ref.Ref[Double] = Ref(0.3)

///|
/// The exit deliverable graph, its slots resolved once.
priv struct ExitDeliverable {
  graph : @moondsp.Dsp[String]
  lfo_rate : @moondsp.ControlSlot
  cutoff : @moondsp.ControlSlot
  gain : @moondsp.ControlSlot
}

///|
let exit_deliverable : GraphSlot[ExitDeliverable, MonoOut] = GraphSlot(
  output=MonoOut(),
  compile=fn(ctx) {
    guard compile_graph(
        try! @moondsp.GraphDocument::of([
          ("lfo_rate", @moondsp.DspNode::constant(2.0)),
          (
            "lfo",
            @moondsp.DspNode::oscillator_from(
              "lfo_rate",
              @moondsp.Waveform::Sine,
            ),
          ),
          ("range_offset", @moondsp.DspNode::constant(1.0)),
          ("lfo_offset", @moondsp.DspNode::mix("lfo", "range_offset")),
          ("range_scale", @moondsp.DspNode::constant(100.0)),
          (
            "scaled_modulation",
            @moondsp.DspNode::mul("lfo_offset", "range_scale"),
          ),
          ("base_frequency", @moondsp.DspNode::constant(200.0)),
          (
            "modulated_frequency",
            @moondsp.DspNode::mix("scaled_modulation", "base_frequency"),
          ),
          (
            "carrier",
            @moondsp.DspNode::oscillator_from(
              "modulated_frequency",
              @moondsp.Waveform::Sine,
            ),
          ),
          (
            "filter",
            @moondsp.DspNode::biquad(
              input="carrier",
              mode=@moondsp.BiquadMode::LowPass,
              cutoff_hz=800.0,
              q=1.0,
            ),
          ),
          ("master_gain", @moondsp.DspNode::gain("filter", 0.3)),
          ("out", @moondsp.DspNode::output("master_gain")),
        ]),
        [("lfo_rate", Value), ("filter", Cutoff), ("master_gain", Amount)],
        ctx,
        Mono,
      )
      is Some(graph) &&
      graph.slot("lfo_rate") is Some(lfo_rate) &&
      graph.slot("filter") is Some(cutoff) &&
      graph.slot("master_gain") is Some(gain) else {
      return None
    }
    Some({ graph, lfo_rate, cutoff, gain, })
  },
)

///|
/// Initialize the exit deliverable graph: an LFO-modulated sine carrier
/// through a low-pass filter.
pub fn init_exit_deliverable_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if exit_deliverable.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error("exit_deliverable.init")
  }
}

///|
/// Set the LFO rate (Hz) for the exit deliverable.
pub fn set_exit_deliverable_lfo_rate(rate : Double) -> Bool {
  if rate.is_nan() || rate.is_inf() {
    return false
  }
  exit_lfo_rate.val = rate
  true
}

///|
/// Set the filter cutoff (Hz) for the exit deliverable.
pub fn set_exit_deliverable_cutoff(cutoff : Double) -> Bool {
  if cutoff.is_nan() || cutoff.is_inf() || cutoff < 0.0 {
    return false
  }
  exit_cutoff.val = cutoff
  true
}

///|
/// Set the master gain for the exit deliverable.
pub fn set_exit_deliverable_gain(gain : Double) -> Bool {
  if gain.is_nan() || gain.is_inf() || gain < 0.0 {
    return false
  }
  exit_gain.val = gain
  true
}

///|
/// Run one render quantum through the exit deliverable graph.
pub fn process_exit_deliverable_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !exit_deliverable.ensure(sample_rate, block_size) {
    return set_browser_init_error("exit_deliverable.process")
  }
  let exit = exit_deliverable.graph_val()
  let graph = exit.graph
  // Apply controls individually — batch is transactional and one failure
  // rejects all. Individual controls are independent.
  if graph.write(exit.lfo_rate, exit_lfo_rate.val) is Some(_) {
    return set_browser_control_error(
      "exit_deliverable.lfo",
      graph.last_rejection(),
    )
  }
  if graph.write(exit.cutoff, exit_cutoff.val) is Some(_) {
    return set_browser_control_error(
      "exit_deliverable.cutoff",
      graph.last_rejection(),
    )
  }
  if graph.write(exit.gain, exit_gain.val) is Some(_) {
    return set_browser_control_error(
      "exit_deliverable.gain",
      graph.last_rejection(),
    )
  }
  graph.process(exit_deliverable.ctx_val(), exit_deliverable.output.outputs())
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent exit deliverable output block.
pub fn exit_deliverable_output_sample(index : Int32) -> Double {
  exit_deliverable.output.sample(index)
}

///|
fn reset_exit_deliverable_graph() -> Unit {
  exit_deliverable.reset()
  exit_lfo_rate.val = 2.0
  exit_cutoff.val = 800.0
  exit_gain.val = 0.3
  clear_browser_error()
}
