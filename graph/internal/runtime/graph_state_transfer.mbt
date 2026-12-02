///|
pub fn CompiledGraph::copy_compatible_runtime_state_from(
  self : CompiledGraph,
  old_graph : CompiledGraph,
) -> Unit {
  let old_map = old_graph.index_map
  let new_map = self.index_map
  let shared_count = if old_map.length() < new_map.length() {
    old_map.length()
  } else {
    new_map.length()
  }
  for authoring_idx = 0
      authoring_idx < shared_count
      authoring_idx = authoring_idx + 1 {
    let old_compiled = old_map[authoring_idx]
    let new_compiled = new_map[authoring_idx]
    if old_compiled >= 0 &&
      new_compiled >= 0 &&
      old_compiled < old_graph.nodes.length() &&
      new_compiled < self.nodes.length() &&
      old_graph.template[old_compiled].kind() ==
      self.template[new_compiled].kind() {
      self.nodes[new_compiled].continue_from(old_graph.nodes[old_compiled])
      self.self_values[new_compiled] = old_graph.self_values[old_compiled]
      self.self_left_values[new_compiled] = old_graph.self_left_values[old_compiled]
      self.self_right_values[new_compiled] = old_graph.self_right_values[old_compiled]
    }
  }
}
