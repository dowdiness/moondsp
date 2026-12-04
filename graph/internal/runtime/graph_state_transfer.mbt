///|
/// Continue each node of `old_graph` in the node of this graph with the same
/// name, kind and channel count.
pub fn CompiledGraph::copy_compatible_runtime_state_from(
  self : CompiledGraph,
  old_graph : CompiledGraph,
) -> Unit {
  for authoring in 0..<self.names.length() {
    let new_compiled = self.index_map[authoring]
    let old_authoring = old_graph.position(self.names[authoring])
    guard new_compiled >= 0 && old_authoring >= 0 else { continue }
    let old_compiled = old_graph.index_map[old_authoring]
    if old_compiled >= 0 &&
      old_graph.template[old_compiled].kind() ==
      self.template[new_compiled].kind() &&
      old_graph.channels[old_compiled] == self.channels[new_compiled] {
      self.nodes[new_compiled].continue_from(old_graph.nodes[old_compiled])
      let new_held = self.held_of(new_compiled)
      let old_held = old_graph.held_of(old_compiled)
      if new_held >= 0 && old_held >= 0 {
        self.held[new_held] = old_graph.held[old_held]
        if self.channels[new_compiled] is Stereo {
          self.held[new_held + 1] = old_graph.held[old_held + 1]
        }
      }
    }
  }
}

///|
/// Where in `held` the tap of node `index` starts, or -1 when no tap has
/// it as its source.
fn CompiledGraph::held_of(self : CompiledGraph, index : Int32) -> Int32 {
  let count = self.nodes.length()
  for t in 0..<self.taps.length() {
    if self.taps[t] == index {
      return self.lane_of[count + t] - self.lane_of[count]
    }
  }
  -1
}
