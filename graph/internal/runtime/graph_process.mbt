///|
/// One oscillator sample at a frequency that is a graph signal. Graph
/// signals are plain numbers, so the frequency is parsed into a phase step
/// here, every sample: one that is not finite gives 0.0 and leaves the phase
/// unchanged.
fn tick_frequency_signal(
  osc : @dsp.Oscillator,
  waveform : @dsp.Waveform,
  freq_hz : Double,
  sample_rate : @dsp.SampleRate,
) -> Double {
  guard @dsp.is_finite(freq_hz) else { return 0.0 }
  osc.tick_waveform(
    waveform~,
    step=@dsp.PhaseStep::or_zero(freq_hz, sample_rate),
  )
}

///|
fn process_node_block(
  graph : CompiledGraph,
  index : Int32,
  context : DspContext,
  sample_count : Int32,
  pan : Pan,
) -> Unit {
  let buffer = graph.buffers[index]
  let left = graph.left_buffers[index]
  let right = graph.right_buffers[index]
  match graph.nodes[index] {
    Constant(value~) => fill_constant_buffer(buffer, sample_count, value.val)
    OscillatorFrom(input~, waveform~, osc~) => {
      let frequencies = graph.buffers[input]
      let rate = context.sample_rate()
      for i in 0..<sample_count {
        buffer.set(
          i,
          tick_frequency_signal(osc, waveform, frequencies.get(i), rate),
        )
      }
    }
    Oscillator(frequency~, waveform~, osc~) =>
      osc.process_waveform(
        context~,
        output=buffer,
        waveform~,
        step=@dsp.PhaseStep::or_zero(frequency.val, context.sample_rate()),
      )
    Noise(noise) => noise.process(context, buffer)
    SamplePlayer(number~, pitch~, speed~, begin~, end~, player~) =>
      player.process(
        context,
        buffer,
        number=number.val,
        pitch=pitch.val,
        speed=speed.val,
        begin=begin.val,
        end=end.val,
      )
    Adsr(env~, ..) => env.process(context, buffer)
    Biquad(input~, mode~, cutoff~, q~, filter~) => {
      copy_buffer(graph.buffers[input], buffer, sample_count)
      process_graph_biquad(
        filter,
        context,
        buffer,
        mode,
        cutoff_frequency(cutoff, graph.compile_sample_rate),
        @dsp.QFactor::or_abort(q.val),
      )
    }
    Delay(input~, line~, ..) => {
      copy_buffer(graph.buffers[input], buffer, sample_count)
      line.process(context, buffer)
    }
    Gain(input~, amount~) => {
      copy_buffer(graph.buffers[input], buffer, sample_count)
      apply_gain_buffer(buffer, sample_count, amount.val)
    }
    EnvelopeGain(input~, envelope~, amount~) => {
      copy_buffer(graph.buffers[input], buffer, sample_count)
      apply_envelope_gain_buffer(
        buffer,
        graph.buffers[envelope],
        sample_count,
        amount.val,
      )
    }
    Mul(left=a, right=b) =>
      multiply_buffers(graph.buffers[a], graph.buffers[b], buffer, sample_count)
    Mix(left=a, right=b) =>
      mix_buffers(graph.buffers[a], graph.buffers[b], buffer, sample_count)
    Clip(input~, threshold~) => {
      copy_buffer(graph.buffers[input], buffer, sample_count)
      clip_buffer(buffer, sample_count, threshold.val)
    }
    Output(input~) => copy_buffer(graph.buffers[input], buffer, sample_count)
    Pan(input~, position~) =>
      pan.process(
        context~,
        input=graph.buffers[input],
        left_output=left,
        right_output=right,
        position=position.val,
      )
    StereoGain(input~, amount~) => {
      copy_stereo_input(graph, input, left, right, sample_count)
      apply_gain_buffer(left, sample_count, amount.val)
      apply_gain_buffer(right, sample_count, amount.val)
    }
    StereoClip(input~, threshold~) => {
      copy_stereo_input(graph, input, left, right, sample_count)
      clip_buffer(left, sample_count, threshold.val)
      clip_buffer(right, sample_count, threshold.val)
    }
    StereoBiquad(
      input~,
      mode~,
      cutoff~,
      q~,
      left=left_filter,
      right=right_filter,
    ) => {
      copy_stereo_input(graph, input, left, right, sample_count)
      let cutoff = cutoff_frequency(cutoff, graph.compile_sample_rate)
      let q = @dsp.QFactor::or_abort(q.val)
      process_graph_biquad(left_filter, context, left, mode, cutoff, q)
      process_graph_biquad(right_filter, context, right, mode, cutoff, q)
    }
    StereoDelay(input~, left=left_line, right=right_line, ..) => {
      copy_stereo_input(graph, input, left, right, sample_count)
      left_line.process(context, left)
      right_line.process(context, right)
    }
    StereoMixDown(input~) =>
      mixdown_stereo_buffers(
        graph.left_buffers[input],
        graph.right_buffers[input],
        buffer,
        sample_count,
      )
    StereoOutput(input~) =>
      copy_stereo_input(graph, input, left, right, sample_count)
  }
}

///|
fn copy_stereo_input(
  graph : CompiledGraph,
  input : Int32,
  left : AudioBuffer,
  right : AudioBuffer,
  sample_count : Int32,
) -> Unit {
  copy_stereo_buffers(
    graph.left_buffers[input],
    graph.right_buffers[input],
    left,
    right,
    sample_count,
  )
}

///|
fn CompiledGraph::run_node_loop(
  self : CompiledGraph,
  context : DspContext,
  sample_count : Int32,
) -> Unit {
  let pan = @dsp.Pan::Pan()
  for index in 0..<self.nodes.length() {
    process_node_block(self, index, context, sample_count, pan)
  }
}

///|
pub fn Dsp::process(
  self : Dsp,
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  let sample_count = @dsp.effective_sample_count(context, output)
  if sample_count <= 0 || sample_count > self.compiled_buffer_capacity() {
    clear_compiled_buffers(self.0.buffers)
    clear_compiled_buffers(self.0.left_buffers)
    clear_compiled_buffers(self.0.right_buffers)
    output.fill(0.0)
    self.0.last_sanitized_count = 0
    return
  }
  if !self.0.feedback_edges.is_empty() {
    self.process_feedback_graph(context, output, sample_count)
    self.0.last_sanitized_count = @dsp.sanitize_buffer(output, sample_count)
    return
  }
  self.0.run_node_loop(context, sample_count)
  copy_buffer(self.0.buffers[self.0.buffers.length() - 1], output, sample_count)
  self.0.last_sanitized_count = @dsp.sanitize_buffer(output, sample_count)
}

///|
pub fn StereoDsp::process(
  self : StereoDsp,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  let sample_count = compiled_stereo_sample_count(
    context, left_output, right_output,
  )
  if sample_count <= 0 || sample_count > self.compiled_buffer_capacity() {
    clear_compiled_buffers(self.0.buffers)
    clear_compiled_buffers(self.0.left_buffers)
    clear_compiled_buffers(self.0.right_buffers)
    left_output.fill(0.0)
    right_output.fill(0.0)
    self.0.last_sanitized_count = 0
    return
  }
  if !self.0.feedback_edges.is_empty() {
    self.process_feedback_graph(
      context, left_output, right_output, sample_count,
    )
    self.0.last_sanitized_count = @dsp.sanitize_buffer(
        left_output, sample_count,
      ) +
      @dsp.sanitize_buffer(right_output, sample_count)
    return
  }
  self.0.run_node_loop(context, sample_count)
  copy_stereo_buffers(
    self.0.left_buffers[self.0.left_buffers.length() - 1],
    self.0.right_buffers[self.0.right_buffers.length() - 1],
    left_output,
    right_output,
    sample_count,
  )
  self.0.last_sanitized_count = @dsp.sanitize_buffer(left_output, sample_count) +
    @dsp.sanitize_buffer(right_output, sample_count)
}

///|
fn compiled_stereo_sample_count(
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Int32 {
  let output_length = if left_output.length() < right_output.length() {
    left_output.length()
  } else {
    right_output.length()
  }
  if output_length < context.block_size() {
    output_length
  } else {
    context.block_size()
  }
}

///|
