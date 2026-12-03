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
/// Derive the node's per-block state from its parameters: filter
/// coefficients and pan gains. Once per block, so a filter a non-finite
/// sample silenced stays silent until the next block.
fn CompiledNode::prepare_block(
  self : CompiledNode,
  graph : CompiledGraph,
  index : Int32,
) -> Unit {
  match self {
    Biquad(mode~, cutoff~, q~, filter~, ..) =>
      filter.update(mode, cutoff.val, q.val)
    StereoBiquad(mode~, cutoff~, q~, left~, right~, ..) => {
      left.update(mode, cutoff.val, q.val)
      right.update(mode, cutoff.val, q.val)
    }
    Pan(position~, ..) => {
      graph.pan_left_gains[index] = @dsp.pan_left_gain(position.val)
      graph.pan_right_gains[index] = @dsp.pan_right_gain(position.val)
    }
    _ => ()
  }
}

///|
/// Write samples `[from, until)` of node `index`'s lanes from its inputs'
/// lanes over the same samples. A stereo node runs each channel through the
/// mono helper.
fn CompiledNode::run(
  self : CompiledNode,
  graph : CompiledGraph,
  index : Int32,
  from : Int32,
  until : Int32,
  rate : @dsp.SampleRate,
) -> Unit {
  let lanes = graph.buffers
  let lefts = graph.left_buffers
  let rights = graph.right_buffers
  match self {
    Constant(value~) => constant_run(lanes[index], from, until, value.val)
    Oscillator(frequency~, waveform~, osc~) =>
      oscillator_run(
        osc,
        waveform,
        @dsp.PhaseStep::or_zero(frequency.val, rate),
        lanes[index],
        from,
        until,
      )
    OscillatorFrom(input~, waveform~, osc~) =>
      frequency_signal_run(
        osc,
        waveform,
        lanes[input],
        lanes[index],
        from,
        until,
        rate,
      )
    Noise(noise) => noise_run(noise, lanes[index], from, until)
    SamplePlayer(number~, pitch~, speed~, begin~, end~, player~) =>
      sample_player_run(
        player,
        lanes[index],
        from,
        until,
        number.val,
        pitch.val,
        speed.val,
        begin.val,
        end.val,
      )
    Adsr(env~, ..) => adsr_run(env, lanes[index], from, until)
    Biquad(input~, filter~, ..) =>
      biquad_run(filter, lanes[input], lanes[index], from, until)
    Delay(input~, line~, ..) =>
      delay_run(line, lanes[input], lanes[index], from, until)
    Gain(input~, amount~) =>
      gain_run(lanes[input], lanes[index], from, until, amount.val)
    EnvelopeGain(input~, envelope~, amount~) =>
      envelope_gain_run(
        lanes[input],
        lanes[envelope],
        lanes[index],
        from,
        until,
        amount.val,
      )
    Mul(left~, right~) =>
      mul_run(lanes[left], lanes[right], lanes[index], from, until)
    Mix(left~, right~) =>
      mix_run(lanes[left], lanes[right], lanes[index], from, until)
    Clip(input~, threshold~) =>
      clip_run(lanes[input], lanes[index], from, until, threshold.val)
    Output(input~) => copy_run(lanes[input], lanes[index], from, until)
    Pan(input~, ..) => {
      gain_run(
        lanes[input],
        lefts[index],
        from,
        until,
        graph.pan_left_gains[index],
      )
      gain_run(
        lanes[input],
        rights[index],
        from,
        until,
        graph.pan_right_gains[index],
      )
    }
    StereoGain(input~, amount~) => {
      gain_run(lefts[input], lefts[index], from, until, amount.val)
      gain_run(rights[input], rights[index], from, until, amount.val)
    }
    StereoClip(input~, threshold~) => {
      clip_run(lefts[input], lefts[index], from, until, threshold.val)
      clip_run(rights[input], rights[index], from, until, threshold.val)
    }
    StereoBiquad(input~, left~, right~, ..) => {
      biquad_run(left, lefts[input], lefts[index], from, until)
      biquad_run(right, rights[input], rights[index], from, until)
    }
    StereoDelay(input~, left~, right~, ..) => {
      delay_run(left, lefts[input], lefts[index], from, until)
      delay_run(right, rights[input], rights[index], from, until)
    }
    StereoMixDown(input~) =>
      mixdown_run(lefts[input], rights[input], lanes[index], from, until)
    StereoOutput(input~) => {
      copy_run(lefts[input], lefts[index], from, until)
      copy_run(rights[input], rights[index], from, until)
    }
  }
}

///|
fn constant_run(
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  value : Double,
) -> Unit {
  for i in from..<until {
    output.set(i, value)
  }
}

///|
fn oscillator_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  step : @dsp.PhaseStep,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, osc.tick_waveform(waveform~, step~))
  }
}

///|
fn frequency_signal_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  frequencies : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  rate : @dsp.SampleRate,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      tick_frequency_signal(osc, waveform, frequencies.get(i), rate),
    )
  }
}

///|
fn noise_run(
  noise : Noise,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, noise.tick())
  }
}

///|
fn sample_player_run(
  player : @dsp.SamplePlayer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  number : Double,
  pitch : Double,
  speed : Double,
  begin : Double,
  end : Double,
) -> Unit {
  for i in from..<until {
    output.set(i, player.tick(number~, pitch~, speed~, begin~, end~))
  }
}

///|
fn adsr_run(
  env : Adsr,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, env.tick())
  }
}

///|
fn biquad_run(
  filter : Biquad,
  input : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, filter.tick(input.get(i)))
  }
}

///|
fn delay_run(
  line : DelayLine,
  input : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, line.tick(input.get(i)))
  }
}

///|
fn gain_run(
  input : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  amount : Double,
) -> Unit {
  for i in from..<until {
    output.set(i, input.get(i) * amount)
  }
}

///|
fn envelope_gain_run(
  input : AudioBuffer,
  envelope : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  amount : Double,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      @dsp.envelope_gain_sample(input.get(i), envelope.get(i), amount),
    )
  }
}

///|
fn mul_run(
  left : AudioBuffer,
  right : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, left.get(i) * right.get(i))
  }
}

///|
fn mix_run(
  left : AudioBuffer,
  right : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, left.get(i) + right.get(i))
  }
}

///|
fn clip_run(
  input : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  threshold : Double,
) -> Unit {
  for i in from..<until {
    output.set(i, @dsp.clip_sample(input.get(i), threshold))
  }
}

///|
fn mixdown_run(
  left : AudioBuffer,
  right : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, @dsp.mixdown_sample(left.get(i), right.get(i)))
  }
}

///|
fn copy_run(
  input : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, input.get(i))
  }
}

///|
/// Run every node over samples `[0, n)`, `n` at most the lanes' capacity:
/// the nodes before `per_sample_from` each over all of them in turn, then
/// those up to `per_sample_until` every one at a sample before the next,
/// then the rest each over all of them. Every node that reads a tap lane
/// and every tap source runs sample by sample: a tap lane holds its source
/// one sample late, so it starts each block with the source's last sample
/// of the one before.
fn CompiledGraph::render(
  self : CompiledGraph,
  context : DspContext,
  n : Int32,
  per_sample_from~ : Int32,
  per_sample_until~ : Int32,
) -> Unit {
  let rate = context.sample_rate()
  let count = self.nodes.length()
  for k in 0..<count {
    self.nodes[k].prepare_block(self, k)
  }
  for k in 0..<per_sample_from {
    self.nodes[k].run(self, k, 0, n, rate)
  }
  let taps = self.taps
  for t in 0..<taps.length() {
    let source = taps[t]
    if self.channels[source] is Mono {
      self.buffers[count + t].set(0, self.self_values[source])
    } else {
      self.left_buffers[count + t].set(0, self.self_left_values[source])
      self.right_buffers[count + t].set(0, self.self_right_values[source])
    }
  }
  if per_sample_from < per_sample_until {
    for i in 0..<n {
      // Taps are in source order, as nodes run. Each holds its source's
      // channels.
      let mut t = 0
      for k in per_sample_from..<per_sample_until {
        self.nodes[k].run(self, k, i, i + 1, rate)
        if t < taps.length() && taps[t] == k {
          let lane = count + t
          if self.channels[k] is Mono {
            self.buffers[lane].set(i + 1, self.buffers[k].get(i))
          } else {
            self.left_buffers[lane].set(i + 1, self.left_buffers[k].get(i))
            self.right_buffers[lane].set(i + 1, self.right_buffers[k].get(i))
          }
          t += 1
        }
      }
    }
  }
  for t in 0..<taps.length() {
    let source = taps[t]
    if self.channels[source] is Mono {
      self.self_values[source] = self.buffers[count + t].get(n)
    } else {
      self.self_left_values[source] = self.left_buffers[count + t].get(n)
      self.self_right_values[source] = self.right_buffers[count + t].get(n)
    }
  }
  for k in per_sample_until..<count {
    self.nodes[k].run(self, k, 0, n, rate)
  }
  // `Dsp::is_voice_finished` reads the output's whole lane.
  let output = self.buffers[count - 1]
  for i in n..<output.length() {
    output.set(i, 0.0)
  }
}

///|
pub fn Dsp::process(
  self : Dsp,
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  self.0.process_mono(
    context,
    output,
    per_sample_from=self.0.cycle_from,
    per_sample_until=self.0.cycle_until,
  )
}

///|
/// Render one block into `output`, the nodes from `per_sample_from` up to
/// `per_sample_until` sample by sample, as for `render`.
fn CompiledGraph::process_mono(
  self : CompiledGraph,
  context : DspContext,
  output : AudioBuffer,
  per_sample_from~ : Int32,
  per_sample_until~ : Int32,
) -> Unit {
  let sample_count = @dsp.effective_sample_count(context, output)
  if sample_count <= 0 || sample_count > self.compiled_buffer_capacity() {
    clear_compiled_buffers(self.buffers)
    clear_compiled_buffers(self.left_buffers)
    clear_compiled_buffers(self.right_buffers)
    output.fill(0.0)
    self.last_sanitized_count = 0
    return
  }
  self.render(context, sample_count, per_sample_from~, per_sample_until~)
  copy_buffer(self.buffers[self.nodes.length() - 1], output, sample_count)
  self.last_sanitized_count = @dsp.sanitize_buffer(output, sample_count)
}

///|
pub fn StereoDsp::process(
  self : StereoDsp,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  self.0.process_stereo(
    context,
    left_output,
    right_output,
    per_sample_from=self.0.cycle_from,
    per_sample_until=self.0.cycle_until,
  )
}

///|
/// Render one block into `left_output` and `right_output`, the nodes from
/// `per_sample_from` up to `per_sample_until` sample by sample, as for
/// `render`.
fn CompiledGraph::process_stereo(
  self : CompiledGraph,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
  per_sample_from~ : Int32,
  per_sample_until~ : Int32,
) -> Unit {
  let sample_count = compiled_stereo_sample_count(
    context, left_output, right_output,
  )
  if sample_count <= 0 || sample_count > self.compiled_buffer_capacity() {
    clear_compiled_buffers(self.buffers)
    clear_compiled_buffers(self.left_buffers)
    clear_compiled_buffers(self.right_buffers)
    left_output.fill(0.0)
    right_output.fill(0.0)
    self.last_sanitized_count = 0
    return
  }
  self.render(context, sample_count, per_sample_from~, per_sample_until~)
  let output = self.nodes.length() - 1
  copy_stereo_buffers(
    self.left_buffers[output],
    self.right_buffers[output],
    left_output,
    right_output,
    sample_count,
  )
  self.last_sanitized_count = @dsp.sanitize_buffer(left_output, sample_count) +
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
