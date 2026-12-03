///|
fn CompiledGraph::process_feedback_graph_impl(
  self : CompiledGraph,
  context : DspContext,
  output : AudioBuffer,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
  is_stereo : Bool,
  sample_count : Int32,
) -> Unit {
  clear_compiled_buffers(self.buffers)
  clear_compiled_buffers(self.left_buffers)
  clear_compiled_buffers(self.right_buffers)
  self.prepare_feedback_biquads()
  let sample_values = self.sample_values
  let left_sv = self.left_sample_values
  let right_sv = self.right_sample_values
  for i = 0; i < sample_values.length(); i = i + 1 {
    sample_values[i] = 0.0
    left_sv[i] = 0.0
    right_sv[i] = 0.0
  }
  let sample_rate = context.sample_rate()
  for i = 0; i < self.nodes.length(); i = i + 1 {
    if self.nodes[i] is Pan(position~, ..) {
      self.pan_left_gains[i] = @dsp.pan_left_gain(position.val)
      self.pan_right_gains[i] = @dsp.pan_right_gain(position.val)
    }
  }
  for sample_index = 0
      sample_index < sample_count
      sample_index = sample_index + 1 {
    for node_index = 0
        node_index < self.nodes.length()
        node_index = node_index + 1 {
      let back0 = self.back_edge_input0_source[node_index]
      match self.nodes[node_index] {
        Constant(value~) => {
          sample_values[node_index] = value.val
          self.buffers[node_index].set(sample_index, value.val)
        }
        OscillatorFrom(input~, waveform~, osc~) => {
          let frequency = self_register_input_sample(
            sample_values,
            self.self_values,
            input,
            back0,
          )
          let value = tick_frequency_signal(
            osc, waveform, frequency, sample_rate,
          )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Oscillator(frequency~, waveform~, osc~) => {
          let value = tick_frequency_signal(
            osc,
            waveform,
            frequency.val,
            sample_rate,
          )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Noise(noise) => {
          let value = noise.tick()
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        SamplePlayer(number~, pitch~, speed~, begin~, end~, player~) => {
          let value = player.tick(
            number=number.val,
            pitch=pitch.val,
            speed=speed.val,
            begin=begin.val,
            end=end.val,
          )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Adsr(env~, ..) => {
          let value = env.tick(context)
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Biquad(input~, filter~, ..) => {
          let value = filter.tick(
            self_register_input_sample(
              sample_values,
              self.self_values,
              input,
              back0,
            ),
          )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Delay(input~, line~, ..) => {
          let value = line.tick(
            self_register_input_sample(
              sample_values,
              self.self_values,
              input,
              back0,
            ),
          )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Gain(input~, amount~) => {
          let value = self_register_input_sample(
              sample_values,
              self.self_values,
              input,
              back0,
            ) *
            amount.val
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        EnvelopeGain(input~, envelope~, amount~) => {
          let value = self_register_input_sample(
              sample_values,
              self.self_values,
              input,
              back0,
            ) *
            self_register_input_sample(
              sample_values,
              self.self_values,
              envelope,
              self.back_edge_input1_source[node_index],
            ) *
            amount.val
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Mul(left=a, right=b) => {
          let value = self_register_input_sample(
              sample_values,
              self.self_values,
              a,
              back0,
            ) *
            self_register_input_sample(
              sample_values,
              self.self_values,
              b,
              self.back_edge_input1_source[node_index],
            )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Mix(left=a, right=b) => {
          let value = self_register_input_sample(
              sample_values,
              self.self_values,
              a,
              back0,
            ) +
            self_register_input_sample(
              sample_values,
              self.self_values,
              b,
              self.back_edge_input1_source[node_index],
            )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Clip(input~, threshold~) => {
          let value = clip_feedback_sample(
            self_register_input_sample(
              sample_values,
              self.self_values,
              input,
              back0,
            ),
            threshold.val,
          )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Output(input~) => {
          let value = self_register_input_sample(
            sample_values,
            self.self_values,
            input,
            back0,
          )
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        Pan(input~, ..) => {
          let value = self_register_input_sample(
            sample_values,
            self.self_values,
            input,
            back0,
          )
          let left = value * self.pan_left_gains[node_index]
          let right = value * self.pan_right_gains[node_index]
          left_sv[node_index] = left
          right_sv[node_index] = right
          self.left_buffers[node_index].set(sample_index, left)
          self.right_buffers[node_index].set(sample_index, right)
        }
        StereoGain(input~, amount~) => {
          let left = self_register_stereo_input_left(
              left_sv,
              self.self_left_values,
              input,
              back0,
            ) *
            amount.val
          let right = self_register_stereo_input_right(
              right_sv,
              self.self_right_values,
              input,
              back0,
            ) *
            amount.val
          left_sv[node_index] = left
          right_sv[node_index] = right
          self.left_buffers[node_index].set(sample_index, left)
          self.right_buffers[node_index].set(sample_index, right)
        }
        StereoClip(input~, threshold~) => {
          let left = clip_feedback_sample(
            self_register_stereo_input_left(
              left_sv,
              self.self_left_values,
              input,
              back0,
            ),
            threshold.val,
          )
          let right = clip_feedback_sample(
            self_register_stereo_input_right(
              right_sv,
              self.self_right_values,
              input,
              back0,
            ),
            threshold.val,
          )
          left_sv[node_index] = left
          right_sv[node_index] = right
          self.left_buffers[node_index].set(sample_index, left)
          self.right_buffers[node_index].set(sample_index, right)
        }
        StereoBiquad(input~, left=left_filter, right=right_filter, ..) => {
          let left = left_filter.tick(
            self_register_stereo_input_left(
              left_sv,
              self.self_left_values,
              input,
              back0,
            ),
          )
          let right = right_filter.tick(
            self_register_stereo_input_right(
              right_sv,
              self.self_right_values,
              input,
              back0,
            ),
          )
          left_sv[node_index] = left
          right_sv[node_index] = right
          self.left_buffers[node_index].set(sample_index, left)
          self.right_buffers[node_index].set(sample_index, right)
        }
        StereoDelay(input~, left=left_line, right=right_line, ..) => {
          let left = left_line.tick(
            self_register_stereo_input_left(
              left_sv,
              self.self_left_values,
              input,
              back0,
            ),
          )
          let right = right_line.tick(
            self_register_stereo_input_right(
              right_sv,
              self.self_right_values,
              input,
              back0,
            ),
          )
          left_sv[node_index] = left
          right_sv[node_index] = right
          self.left_buffers[node_index].set(sample_index, left)
          self.right_buffers[node_index].set(sample_index, right)
        }
        StereoMixDown(input~) => {
          let value = (
              self_register_stereo_input_left(
                left_sv,
                self.self_left_values,
                input,
                back0,
              ) +
              self_register_stereo_input_right(
                right_sv,
                self.self_right_values,
                input,
                back0,
              )
            ) *
            0.5
          sample_values[node_index] = value
          self.buffers[node_index].set(sample_index, value)
        }
        StereoOutput(input~) => {
          let left = self_register_stereo_input_left(
            left_sv,
            self.self_left_values,
            input,
            back0,
          )
          let right = self_register_stereo_input_right(
            right_sv,
            self.self_right_values,
            input,
            back0,
          )
          left_sv[node_index] = left
          right_sv[node_index] = right
          self.left_buffers[node_index].set(sample_index, left)
          self.right_buffers[node_index].set(sample_index, right)
        }
      }
      if self.self_enabled[node_index] {
        self.self_values[node_index] = sample_values[node_index]
        self.self_left_values[node_index] = left_sv[node_index]
        self.self_right_values[node_index] = right_sv[node_index]
      }
    }
  }
  if is_stereo {
    copy_stereo_buffers(
      self.left_buffers[self.left_buffers.length() - 1],
      self.right_buffers[self.right_buffers.length() - 1],
      left_output,
      right_output,
      sample_count,
    )
  } else {
    copy_buffer(self.buffers[self.buffers.length() - 1], output, sample_count)
  }
}

///|
fn Dsp::process_feedback_graph(
  self : Dsp,
  context : DspContext,
  output : AudioBuffer,
  sample_count : Int32,
) -> Unit {
  self.0.process_feedback_graph_impl(
    context, output, output, output, false, sample_count,
  )
}

///|
fn StereoDsp::process_feedback_graph(
  self : StereoDsp,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
  sample_count : Int32,
) -> Unit {
  self.0.process_feedback_graph_impl(
    context, left_output, left_output, right_output, true, sample_count,
  )
}

///|
fn process_graph_biquad(
  biquad : Biquad,
  context : DspContext,
  buffer : AudioBuffer,
  mode : BiquadMode,
  cutoff : @dsp.CutoffFrequency,
  q : @dsp.QFactor,
) -> Unit {
  biquad.update(mode, cutoff, q)
  biquad.process(context, buffer)
}

///|
/// The cutoff in `cell`, in its domain at `sample_rate`.
fn cutoff_frequency(
  cell : Ref[Double],
  sample_rate : @dsp.SampleRate,
) -> @dsp.CutoffFrequency {
  @dsp.CutoffFrequency::or_abort(cell.val, sample_rate)
}

///|
fn CompiledGraph::prepare_feedback_biquads(self : CompiledGraph) -> Unit {
  let sample_rate = self.compile_sample_rate
  for node in self.nodes {
    match node {
      Biquad(mode~, cutoff~, q~, filter~, ..) =>
        filter.update(
          mode,
          cutoff_frequency(cutoff, sample_rate),
          @dsp.QFactor::or_abort(q.val),
        )
      StereoBiquad(mode~, cutoff~, q~, left~, right~, ..) => {
        let cutoff = cutoff_frequency(cutoff, sample_rate)
        let q = @dsp.QFactor::or_abort(q.val)
        left.update(mode, cutoff, q)
        right.update(mode, cutoff, q)
      }
      _ => ()
    }
  }
}

///|
fn self_register_input_sample(
  sample_values : FixedArray[Double],
  self_values : FixedArray[Double],
  input_index : Int32,
  back_edge_source : Int32,
) -> Double {
  if back_edge_source >= 0 {
    self_values[back_edge_source]
  } else if input_index >= 0 {
    sample_values[input_index]
  } else {
    0.0
  }
}

///|
fn self_register_stereo_input_left(
  left_sv : FixedArray[Double],
  self_left_values : FixedArray[Double],
  input_index : Int32,
  back_edge_source : Int32,
) -> Double {
  if back_edge_source >= 0 {
    self_left_values[back_edge_source]
  } else if input_index >= 0 {
    left_sv[input_index]
  } else {
    0.0
  }
}

///|
fn self_register_stereo_input_right(
  right_sv : FixedArray[Double],
  self_right_values : FixedArray[Double],
  input_index : Int32,
  back_edge_source : Int32,
) -> Double {
  if back_edge_source >= 0 {
    self_right_values[back_edge_source]
  } else if input_index >= 0 {
    right_sv[input_index]
  } else {
    0.0
  }
}

///|
fn clip_feedback_sample(value : Double, threshold : Double) -> Double {
  if value > threshold {
    threshold
  } else if value < -threshold {
    -threshold
  } else {
    value
  }
}

///|
fn clear_compiled_buffers(buffers : FixedArray[AudioBuffer]) -> Unit {
  for index = 0; index < buffers.length(); index = index + 1 {
    buffers[index].fill(0.0)
  }
}
