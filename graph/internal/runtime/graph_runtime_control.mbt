///|
/// The authoring position of the node named `name`, or -1. Allocates nothing.
fn CompiledGraph::position(self : CompiledGraph, name : String) -> Int32 {
  @model.name_position(self.names, name)
}

///|
pub fn Dsp::write(
  self : Dsp,
  target : @model.ParamTarget,
  value : Double,
) -> Unit {
  let graph = self.0
  graph.assign(target, target.domain.project(value, graph.compile_sample_rate))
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
  let index = self.index_map[target.node]
  if @model.node_param(self.sources[index], target.param) is Some(cell) {
    cell.val = value
    self.nodes[index].refresh(target.param, self.compile_sample_rate)
  }
}

///|
/// Open or close the envelope at authoring position `position`, which
/// survived optimization as an `Adsr`.
pub fn CompiledGraph::gate(
  self : CompiledGraph,
  position : Int32,
  open : Bool,
) -> Unit {
  if self.nodes[self.index_map[position]] is Adsr(env~, ..) {
    if open {
      env.gate_on()
    } else {
      env.gate_off()
    }
  }
}

///|
pub fn Dsp::gate_envelopes(self : Dsp, open : Bool) -> Unit {
  for node in self.0.nodes {
    if node is Adsr(env~, ..) {
      if open {
        env.gate_on()
      } else {
        env.gate_off()
      }
    }
  }
}

///|
pub fn Dsp::is_voice_finished(self : Dsp) -> Bool {
  for node in self.0.nodes {
    if node is Adsr(env~, ..) && !(env.stage() is EnvStage::Idle) {
      return false
    }
  }
  let last_index = self.0.nodes.length() - 1
  if last_index < 0 {
    return true
  }
  let output_buf = self.0.buffers[last_index]
  for i = 0; i < output_buf.length(); i = i + 1 {
    if output_buf.get(i).abs() > 0.0001 {
      return false
    }
  }
  true
}
