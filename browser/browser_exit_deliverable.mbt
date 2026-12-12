///|
/// The exit deliverable graph, its slots resolved once.
priv struct ExitDeliverable {
  graph : @moondsp.PatchRuntime[String]
  lfo_rate : @moondsp.ParamHandle[String]
  cutoff : @moondsp.ParamHandle[String]
  gain : @moondsp.ParamHandle[String]
}

///|
let exit_deliverable : GraphSlot[ExitDeliverable] = GraphSlot(compile=fn(
  ctx,
) raise {
  let patch = try! @moondsp.Patch::build(b => {
    let lfo = b.sine(b.param("lfo_rate", default=2.0))
    let carrier_freq = lfo.map_bipolar(min=200.0, max=400.0)
    b
    .sine(carrier_freq)
    .lowpass(cutoff_hz=800.0, q=1.0, cutoff_bind=@moondsp.ParamBind("filter"))
    .gain(0.3, bind=@moondsp.ParamBind("master_gain"))
  })
  let graph = @moondsp.PatchRuntime(patch, ctx, channels=Mono)
  let lfo_rate = graph.control("lfo_rate").unwrap()
  let cutoff = graph.control("filter").unwrap()
  let gain = graph.control("master_gain").unwrap()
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
  if exit_deliverable.ensure(sample_rate, block_size) is Some(_) {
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
  slot : @moondsp.ParamHandle[String],
  value : Double,
) -> Bool {
  if !(exit.graph.set_handle(slot, value) is Applied) {
    return set_browser_control_error(context, exit.graph.last_rejection())
  }
  clear_browser_error()
  true
}

///|
/// Set the LFO rate (Hz) for the exit deliverable.
#export_name("set_exit_deliverable_lfo_rate")
pub fn set_exit_deliverable_lfo_rate(rate : Double) -> Bool {
  guard exit_deliverable.graph() is Some(exit) else {
    return set_browser_not_initialized("exit_deliverable.lfo")
  }
  write_exit_deliverable("exit_deliverable.lfo", exit, exit.lfo_rate, rate)
}

///|
/// Set the filter cutoff (Hz) for the exit deliverable.
#export_name("set_exit_deliverable_cutoff")
pub fn set_exit_deliverable_cutoff(cutoff : Double) -> Bool {
  guard exit_deliverable.graph() is Some(exit) else {
    return set_browser_not_initialized("exit_deliverable.cutoff")
  }
  write_exit_deliverable("exit_deliverable.cutoff", exit, exit.cutoff, cutoff)
}

///|
/// Set the master gain for the exit deliverable.
#export_name("set_exit_deliverable_gain")
pub fn set_exit_deliverable_gain(gain : Double) -> Bool {
  guard exit_deliverable.graph() is Some(exit) else {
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
  guard exit_deliverable.ensure(sample_rate, block_size) is Some(exit) else {
    return set_browser_init_error(
      "exit_deliverable.process",
      exit_deliverable.failure(),
    )
  }
  exit.graph.process()
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent exit deliverable output block.
#export_name("exit_deliverable_output_sample")
pub fn exit_deliverable_output_sample(index : Int32) -> Double {
  match exit_deliverable.graph() {
    Some(exit) => @slot.checked_sample(index, exit.graph.output().left())
    None => 0.0
  }
}

///|
fn reset_exit_deliverable_graph() -> Unit {
  exit_deliverable.reset()
  clear_browser_error()
}
