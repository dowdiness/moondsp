///|
/// The authoring position of the node named `name`.
fn CompiledGraph::position(self : CompiledGraph, name : String) -> Int32? {
  @model.name_position(self.names, name)
}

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
/// Open or close the envelope at optimized position `live`, an `Adsr`.
pub fn CompiledGraph::gate(
  self : CompiledGraph,
  live : Int32,
  open : Bool,
) -> Unit {
  if self.nodes[self.compiled_of[live]] is Adsr(env~, ..) {
    if open {
      env.gate_on()
    } else {
      env.gate_off()
    }
  }
}

///|
/// Whether at least one sample was rendered in the last block, every envelope
/// is idle, and the last block's output samples are all within 0.0001 of
/// silence.
pub fn CompiledGraph::is_voice_finished(self : CompiledGraph) -> Bool {
  if self.rendered <= 0 {
    return false
  }
  for node in self.nodes {
    if node is Adsr(env~, ..) && !(env.stage() is EnvStage::Idle) {
      return false
    }
  }
  let count = self.nodes.length()
  let output = self.lane_of[count - 1]
  is_silent(self.lanes[output], self.rendered) &&
  (
    self.channels[count - 1] is Mono ||
    is_silent(self.lanes[output + 1], self.rendered)
  )
}

///|
/// Whether samples `[0, n)` of `lane` are all within 0.0001 of silence.
fn is_silent(lane : AudioBuffer, n : Int32) -> Bool {
  for i in 0..<n {
    if lane.get(i).abs() > 0.0001 {
      return false
    }
  }
  true
}
