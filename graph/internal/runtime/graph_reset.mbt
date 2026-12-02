///|
/// Reset mutable runtime state and restore compile-time node parameters.
pub fn Dsp::reset_runtime_state(self : Dsp) -> Unit {
  self.0.reset_runtime_state()
}

///|
/// Mark the waveforms this graph's sample players still play in a scan of
/// their store (`SampleStore::begin_scan`, ADR-0026). Allocates nothing.
pub fn Dsp::mark_samples(self : Dsp) -> Unit {
  for runtime in self.0.runtimes {
    match runtime {
      SamplePlayer(player) => player.mark_samples()
      _ => ()
    }
  }
}

///|
fn CompiledGraph::reset_runtime_state(self : CompiledGraph) -> Unit {
  restore_default_nodes(self.nodes, self.default_nodes)
  clear_compiled_buffers(self.buffers)
  clear_compiled_buffers(self.left_buffers)
  clear_compiled_buffers(self.right_buffers)
  for index in 0..<self.runtimes.length() {
    let node = self.nodes[index]
    match self.runtimes[index] {
      Constant
      | Gain
      | Mul
      | Mix
      | Clip
      | Output
      | Pan
      | StereoGain
      | StereoClip
      | StereoMixDown
      | StereoOutput => ()
      Oscillator(osc) => osc.reset()
      Noise(noise) => noise.reset(node.seed())
      SamplePlayer(player) => player.reset()
      Adsr(env) => {
        env.state.set_parameters(
          attack_ms=node.value0(),
          decay_ms=node.value1(),
          sustain=node.value2(),
          release_ms=node.value3(),
        )
        env.state.reset()
        env.gate = PreparedGate::None
      }
      Biquad(biquad) => biquad.reset()
      Delay(delay) => reset_delay_state_to_node(delay, node)
      StereoBiquad(left, right) => {
        left.reset()
        right.reset()
      }
      StereoDelay(left, right) => {
        reset_delay_state_to_node(left, node)
        reset_delay_state_to_node(right, node)
      }
    }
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

///|
fn restore_default_nodes(
  nodes : FixedArray[@model.DspNode],
  defaults : FixedArray[@model.DspNode],
) -> Unit {
  let count = if nodes.length() < defaults.length() {
    nodes.length()
  } else {
    defaults.length()
  }
  for index in 0..<count {
    @model.restore_node_runtime_params(nodes[index], defaults[index])
  }
}

///|
fn reset_delay_state_to_node(delay : DelayLine, node : @model.DspNode) -> Unit {
  delay.set_feedback(node.value0())
  delay.set_delay_samples(node.delay_samples())
  delay.reset()
}
