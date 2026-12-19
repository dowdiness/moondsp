///|
/// Mark the waveforms this graph's sample players still play in a scan of
/// their store. Allocates nothing.
pub fn CompiledGraph::mark_samples(self : CompiledGraph) -> Unit {
  for node in self.nodes {
    if node is SamplePlayer(player~, ..) {
      player.mark_samples()
    }
  }
}

///|
/// Clear every lane and history and restore compile-time node parameters.
pub fn CompiledGraph::reset_runtime_state(self : CompiledGraph) -> Unit {
  clear_compiled_buffers(self.lanes)
  self.ext_left.fill(0.0)
  self.ext_right.fill(0.0)
  self.active.fill(Mono)
  self.tap_history.fill(Shared)
  for index in 0..<self.nodes.length() {
    self.nodes[index].reset(self.initial, index, self.compile_sample_rate)
  }
  self.held.fill(0.0)
  self.quiet_frames = 0
  self.last_sanitized_count = 0
}
