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
      self.self_values[new_compiled] = old_graph.self_values[old_compiled]
      self.self_left_values[new_compiled] = old_graph.self_left_values[old_compiled]
      self.self_right_values[new_compiled] = old_graph.self_right_values[old_compiled]
    }
  }
}
