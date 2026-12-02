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
      old_graph.nodes[old_compiled].kind() == self.nodes[new_compiled].kind() {
      match (old_graph.runtimes[old_compiled], self.runtimes[new_compiled]) {
        (Oscillator(old), Oscillator(new)) => new.copy_state_from(old)
        (Noise(old), Noise(new)) => new.copy_state_from(old)
        (SamplePlayer(old), SamplePlayer(new)) => new.copy_state_from(old)
        (Adsr(old), Adsr(new)) => new.state.copy_state_from(old.state)
        (Biquad(old), Biquad(new)) => new.copy_state_from(old)
        (Delay(old), Delay(new)) => ignore(new.copy_state_from(old))
        (StereoBiquad(old_left, old_right), StereoBiquad(new_left, new_right)) => {
          new_left.copy_state_from(old_left)
          new_right.copy_state_from(old_right)
        }
        (StereoDelay(old_left, old_right), StereoDelay(new_left, new_right)) => {
          ignore(new_left.copy_state_from(old_left))
          ignore(new_right.copy_state_from(old_right))
        }
        // Stateless nodes; kinds already match.
        _ => ()
      }
      self.self_values[new_compiled] = old_graph.self_values[old_compiled]
      self.self_left_values[new_compiled] = old_graph.self_left_values[old_compiled]
      self.self_right_values[new_compiled] = old_graph.self_right_values[old_compiled]
    }
  }
}
