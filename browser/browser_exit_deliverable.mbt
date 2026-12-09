///|
/// The exit deliverable graph, its slots resolved once.
priv struct ExitDeliverable {
  graph : @moondsp.AudioPatch[String]
  lfo_rate : @moondsp.ControlSlot
  cutoff : @moondsp.ControlSlot
  gain : @moondsp.ControlSlot
}

///|
let exit_deliverable : GraphSlot[ExitDeliverable] = GraphSlot(compile=fn(
  ctx,
) raise {
  let graph = compile_graph(
    try! @moondsp.GraphDocument::of([
      ("lfo_rate", @moondsp.DspNode::constant(2.0)),
      (
        "lfo",
        @moondsp.DspNode::oscillator_from("lfo_rate", @moondsp.Waveform::Sine),
      ),
      ("range_offset", @moondsp.DspNode::constant(1.0)),
      ("lfo_offset", @moondsp.DspNode::mix("lfo", "range_offset")),
      ("range_scale", @moondsp.DspNode::constant(100.0)),
      ("scaled_modulation", @moondsp.DspNode::mul("lfo_offset", "range_scale")),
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
  let lfo_rate = graph.slot("lfo_rate").unwrap()
  let cutoff = graph.slot("filter").unwrap()
  let gain = graph.slot("master_gain").unwrap()
  { graph, lfo_rate, cutoff, gain, }
})

///|
/// Initialize the exit deliverable graph: an LFO-modulated sine carrier
/// through a low-pass filter.
#export_name("init_exit_deliverable_graph")
pub fn init_exit_deliverable_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if exit_deliverable.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error("exit_deliverable.init", exit_deliverable.failure())
  }
}

///|
/// Write `value` to `slot` of `exit`, or report the graph's rejection and
/// leave the graph unchanged.
fn write_exit_deliverable(
  context : String,
  exit : ExitDeliverable,
  slot : @moondsp.ControlSlot,
  value : Double,
) -> Bool {
  if !(exit.graph.set_slot(slot, value) is Applied) {
    return set_browser_control_error(context, exit.graph.last_rejection())
  }
  clear_browser_error()
  true
}

///|
/// Set the LFO rate (Hz) for the exit deliverable.
#export_name("set_exit_deliverable_lfo_rate")
pub fn set_exit_deliverable_lfo_rate(rate : Double) -> Bool {
  guard exit_deliverable.graph.val is Some(exit) else {
    return set_browser_not_initialized("exit_deliverable.lfo")
  }
  write_exit_deliverable("exit_deliverable.lfo", exit, exit.lfo_rate, rate)
}

///|
/// Set the filter cutoff (Hz) for the exit deliverable.
#export_name("set_exit_deliverable_cutoff")
pub fn set_exit_deliverable_cutoff(cutoff : Double) -> Bool {
  guard exit_deliverable.graph.val is Some(exit) else {
    return set_browser_not_initialized("exit_deliverable.cutoff")
  }
  write_exit_deliverable("exit_deliverable.cutoff", exit, exit.cutoff, cutoff)
}

///|
/// Set the master gain for the exit deliverable.
#export_name("set_exit_deliverable_gain")
pub fn set_exit_deliverable_gain(gain : Double) -> Bool {
  guard exit_deliverable.graph.val is Some(exit) else {
    return set_browser_not_initialized("exit_deliverable.gain")
  }
  write_exit_deliverable("exit_deliverable.gain", exit, exit.gain, gain)
}

///|
/// Run one render quantum through the exit deliverable graph.
#export_name("process_exit_deliverable_block")
pub fn process_exit_deliverable_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !exit_deliverable.ensure(sample_rate, block_size) {
    return set_browser_init_error(
      "exit_deliverable.process",
      exit_deliverable.failure(),
    )
  }
  exit_deliverable.graph_val().graph.process(exit_deliverable.ctx_val())
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent exit deliverable output block.
#export_name("exit_deliverable_output_sample")
pub fn exit_deliverable_output_sample(index : Int32) -> Double {
  match exit_deliverable.graph.val {
    Some(exit) => @slot.checked_sample(index, exit.graph.left())
    None => 0.0
  }
}

///|
fn reset_exit_deliverable_graph() -> Unit {
  exit_deliverable.reset()
  clear_browser_error()
}
