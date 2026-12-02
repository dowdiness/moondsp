///|
pub fn Dsp::reset_runtime_state(self : Dsp) -> Unit {
  self.0.reset_runtime_state()
}

///|
pub fn Dsp::mark_samples(self : Dsp) -> Unit {
  for node in self.0.nodes {
    if node is SamplePlayer(player~, ..) {
      player.mark_samples()
    }
  }
}

///|
fn CompiledGraph::reset_runtime_state(self : CompiledGraph) -> Unit {
  clear_compiled_buffers(self.buffers)
  clear_compiled_buffers(self.left_buffers)
  clear_compiled_buffers(self.right_buffers)
  for index in 0..<self.nodes.length() {
    @model.restore_node_params(self.sources[index], self.template[index])
    self.nodes[index].reset(self.template[index], self.compile_sample_rate)
  }
  self.self_values.fill(0.0)
  self.self_left_values.fill(0.0)
  self.self_right_values.fill(0.0)
  self.sample_values.fill(0.0)
  self.left_sample_values.fill(0.0)
  self.right_sample_values.fill(0.0)
  self.pan_left_gains.fill(0.0)
  self.pan_right_gains.fill(0.0)
  self.last_sanitized_count = 0
}
