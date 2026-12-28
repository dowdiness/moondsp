///|
/// Whether `target` takes `value`.
pub fn CompiledGraph::param_accepts(
  self : CompiledGraph,
  target : @model.ParamTarget,
  value : Double,
) -> Bool {
  target.domain.contains(value, self.compile_sample_rate)
}

///|
/// Set `target` to `value`, which lies in its domain.
pub fn CompiledGraph::assign(
  self : CompiledGraph,
  target : @model.ParamTarget,
  value : Double,
) -> Unit {
  self.nodes[self.compiled_of[target.live]].assign(
    target.param,
    value,
    self.compile_sample_rate,
  )
}

///|
/// Open or close the gate of the envelope at optimized position `live`.
/// Closing it releases an `Adsr`, or a `Shape` that has a release, and leaves a
/// `Decay` falling. From then on, loops that would not end by themselves are
/// brought to an end.
pub fn CompiledGraph::gate(
  self : CompiledGraph,
  live : Int32,
  open : Bool,
) -> Unit {
  match self.nodes[self.compiled_of[live]] {
    Adsr(env~) => if open { env.gate_on() } else { env.gate_off() }
    Decay(decay~) => if open { decay.start() }
    Shape(shape~) => if open { shape.gate_on() } else { shape.gate_off() }
    _ => ()
  }
  for each in self.loops {
    if open {
      each.ago.hold()
    } else {
      each.ago.release()
    }
  }
}

///|
/// A voice may retire after one full block of consecutive quiet frames
/// on both channels, with all envelopes idle and nothing on its way that is
/// still to be heard.
pub fn CompiledGraph::is_voice_finished(self : CompiledGraph) -> Bool {
  if self.quiet_frames == 0 ||
    self.quiet_frames < self.compiled_buffer_capacity() {
    return false
  }
  for node in self.nodes {
    match node {
      Adsr(env~) if !(env.stage() is EnvStage::Idle) => return false
      Decay(decay~) if !decay.is_idle() => return false
      Shape(shape~) if !shape.is_idle() => return false
      // A wave can go on in it that an envelope has long silenced.
      Ago(ago~, ..) if !ago.is_silent() && self.quiet_frames < self.patience =>
        return false
      _ => ()
    }
  }
  true
}
