///|
/// One oscillator sample at a frequency that is a graph signal. Graph
/// signals are plain numbers, so the frequency is turned into a phase step
/// here, every sample, in `Float`: `freq_hz · period` turns, `period` being
/// the sample period. A frequency that is not finite gives 0.0 and leaves
/// the phase unchanged.
fn tick_frequency_signal(
  osc : @dsp.Oscillator,
  waveform : @dsp.Waveform,
  freq_hz : Float,
  period : Float,
) -> Float {
  guard freq_hz.is_finite() else { return 0.0 }
  osc.tick_waveform(
    waveform~,
    step=@dsp.PhaseStep::of_float_turns(freq_hz * period),
  )
}

///|
/// As `tick_frequency_signal`, read `phase_offset_turns` away from the
/// phase. An offset that is not finite gives 0.0; the phase still advances.
fn tick_phase_signal(
  osc : @dsp.Oscillator,
  waveform : @dsp.Waveform,
  freq_hz : Float,
  phase_offset_turns : Float,
  period : Float,
) -> Float {
  guard freq_hz.is_finite() else { return 0.0 }
  let sample = osc.tick_waveform_offset(
    waveform~,
    step=@dsp.PhaseStep::of_float_turns(freq_hz * period),
    phase_offset_turns~,
  )
  if phase_offset_turns.is_finite() {
    sample
  } else {
    0.0
  }
}

///|
/// The sample period of `rate` in seconds, as the per-sample step
/// conversion takes it.
fn sample_period(rate : @dsp.SampleRate) -> Float {
  Float::from_double(1.0 / rate.hz())
}

///|
/// Refresh filter coefficients once per block, so a filter silenced by a
/// non-finite sample stays silent until the next block.
fn CompiledNode::prepare_block(self : CompiledNode) -> Unit {
  match self {
    Biquad(channels~, mode~, cutoff~, q~, filters~, ..) => {
      filters[0].configure(mode, cutoff, q)
      if channels is Stereo {
        filters[1].configure(mode, cutoff, q)
      }
    }
    _ => ()
  }
}

///|
/// Write samples `[from, until)` of the node's lanes, from lane `out`, from
/// its inputs' lanes over the same samples. Each channel runs through the
/// mono helper, the left before the right.
fn CompiledNode::run(
  self : CompiledNode,
  nodes : FixedArray[CompiledNode],
  lanes : FixedArray[AudioBuffer],
  out : Int32,
  from : Int32,
  until : Int32,
  rate : @dsp.SampleRate,
) -> Unit {
  match self {
    Constant(value~) => constant_run(lanes[out], from, until, value)
    Param(value~) =>
      constant_run(lanes[out], from, until, Float::from_double(value))
    Oscillator(step~, waveform~, osc~) =>
      oscillator_run(osc, waveform, step, lanes[out], from, until)
    OscillatorFrom(
      input~,
      freq_node~,
      phase~,
      block_rate_freq=true,
      waveform~,
      osc~,
    ) => {
      let freq = match nodes[freq_node] {
        Param(value~) => value
        _ => lanes[input].get(from).to_double()
      }
      match phase {
        None =>
          control_frequency_run(
            osc,
            waveform,
            freq,
            lanes[out],
            from,
            until,
            rate,
          )
        Some(phase) =>
          control_phase_run(
            osc,
            waveform,
            freq,
            lanes[phase],
            lanes[out],
            from,
            until,
            rate,
          )
      }
    }
    OscillatorFrom(
      input~,
      phase=None,
      block_rate_freq=false,
      waveform~,
      osc~,
      ..
    ) =>
      frequency_signal_run(
        osc,
        waveform,
        lanes[input],
        lanes[out],
        from,
        until,
        rate,
      )
    OscillatorFrom(
      input~,
      phase=Some(phase),
      block_rate_freq=false,
      waveform~,
      osc~,
      ..
    ) =>
      phase_signal_run(
        osc,
        waveform,
        lanes[input],
        lanes[phase],
        lanes[out],
        from,
        until,
        rate,
      )
    Noise(noise~, ..) => noise_run(noise, lanes[out], from, until)
    SamplePlayer(number~, pitch~, speed~, begin~, end~, loop_samples~, player~) =>
      sample_player_run(
        player,
        lanes[out],
        from,
        until,
        number,
        pitch,
        speed,
        begin,
        end,
        loop_samples,
      )
    Adsr(env~, ..) => adsr_run(env, lanes[out], from, until)
    Biquad(input~, channels~, filters~, ..) => {
      biquad_run(filters[0], lanes[input], lanes[out], from, until)
      if channels is Stereo {
        biquad_run(filters[1], lanes[input + 1], lanes[out + 1], from, until)
      }
    }
    Delay(input~, channels~, lines~) => {
      delay_run(lines[0], lanes[input], lanes[out], from, until)
      if channels is Stereo {
        delay_run(lines[1], lanes[input + 1], lanes[out + 1], from, until)
      }
    }
    Gain(input~, channels~, amount~) => {
      gain_run(lanes[input], lanes[out], from, until, amount)
      if channels is Stereo {
        gain_run(lanes[input + 1], lanes[out + 1], from, until, amount)
      }
    }
    EnvelopeGain(input~, envelope~, amount~) =>
      envelope_gain_run(
        lanes[input],
        lanes[envelope],
        lanes[out],
        from,
        until,
        amount,
      )
    Mul(left~, right~) =>
      mul_run(lanes[left], lanes[right], lanes[out], from, until)
    Mix(left~, right~) =>
      mix_run(lanes[left], lanes[right], lanes[out], from, until)
    Clip(input~, channels~, threshold~) => {
      clip_run(lanes[input], lanes[out], from, until, threshold)
      if channels is Stereo {
        clip_run(lanes[input + 1], lanes[out + 1], from, until, threshold)
      }
    }
    Output(input~, channels~) => {
      copy_run(lanes[input], lanes[out], from, until)
      if channels is Stereo {
        copy_run(lanes[input + 1], lanes[out + 1], from, until)
      }
    }
    Pan(input~, left_gain~, right_gain~) => {
      gain_run(lanes[input], lanes[out], from, until, left_gain)
      gain_run(lanes[input], lanes[out + 1], from, until, right_gain)
    }
    StereoMixDown(input~) =>
      mixdown_run(lanes[input], lanes[input + 1], lanes[out], from, until)
  }
}

///|
fn constant_run(
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  value : Float,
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
fn control_frequency_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  freq : Double,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  rate : @dsp.SampleRate,
) -> Unit {
  guard from < until else { return }
  guard @dsp.is_finite(freq) else {
    for i in from..<until {
      output.set(i, 0.0)
    }
    return
  }
  oscillator_run(
    osc,
    waveform,
    @dsp.PhaseStep::from_valid(freq, rate),
    output,
    from,
    until,
  )
}

///|
/// A phase-modulated oscillator at a block-rate frequency: one step for the
/// block, prepared in `Double`, and the offset read every sample. A
/// frequency that is not finite gives 0.0 and holds the phase; an offset
/// that is not finite gives 0.0 for its sample.
fn control_phase_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  freq : Double,
  offsets : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  rate : @dsp.SampleRate,
) -> Unit {
  guard @dsp.is_finite(freq) else {
    for i in from..<until {
      output.set(i, 0.0)
    }
    return
  }
  let step = @dsp.PhaseStep::from_valid(freq, rate)
  for i in from..<until {
    let phase_offset_turns = offsets.get(i)
    let sample = osc.tick_waveform_offset(waveform~, step~, phase_offset_turns~)
    output.set(i, if phase_offset_turns.is_finite() { sample } else { 0.0 })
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
  let period = sample_period(rate)
  for i in from..<until {
    output.set(
      i,
      tick_frequency_signal(osc, waveform, frequencies.get(i), period),
    )
  }
}

///|
fn phase_signal_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  frequencies : AudioBuffer,
  offsets : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  rate : @dsp.SampleRate,
) -> Unit {
  let period = sample_period(rate)
  for i in from..<until {
    output.set(
      i,
      tick_phase_signal(
        osc,
        waveform,
        frequencies.get(i),
        offsets.get(i),
        period,
      ),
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
  number : @dsp.SampleNumber,
  pitch : Double,
  speed : Double,
  begin : @dsp.SliceFraction,
  end : @dsp.SliceFraction,
  loop_samples : Double,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      player.tick(number~, pitch~, speed~, begin~, end~, loop_samples~),
    )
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
  amount : Float,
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
  amount : Float,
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
  threshold : Float,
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
  n : Int32,
  per_sample_from~ : Int32,
  per_sample_until~ : Int32,
) -> Unit {
  let rate = self.compile_sample_rate
  let nodes = self.nodes
  let lanes = self.lanes
  let lane_of = self.lane_of
  let count = nodes.length()
  for k in 0..<count {
    nodes[k].prepare_block()
  }
  for k in 0..<per_sample_from {
    nodes[k].run(nodes, lanes, lane_of[k], 0, n, rate)
  }
  let held = self.held
  let first_tap_lane = lane_of[count]
  for c in 0..<held.length() {
    lanes[first_tap_lane + c].set(0, held[c])
  }
  if per_sample_from < per_sample_until {
    let taps = self.taps
    let channels = self.channels
    for i in 0..<n {
      // Taps are in source order, as nodes run; each source is in the span.
      let mut k = per_sample_from
      for t in 0..<taps.length() {
        let source = taps[t]
        while k <= source {
          nodes[k].run(nodes, lanes, lane_of[k], i, i + 1, rate)
          k += 1
        }
        let from = lane_of[source]
        let tap = lane_of[count + t]
        lanes[tap].set(i + 1, lanes[from].get(i))
        if channels[source] is Stereo {
          lanes[tap + 1].set(i + 1, lanes[from + 1].get(i))
        }
      }
      while k < per_sample_until {
        nodes[k].run(nodes, lanes, lane_of[k], i, i + 1, rate)
        k += 1
      }
    }
  }
  for c in 0..<held.length() {
    held[c] = lanes[first_tap_lane + c].get(n)
  }
  for k in per_sample_until..<count {
    nodes[k].run(nodes, lanes, lane_of[k], 0, n, rate)
  }
}

///|
/// Render one full block of the compiled buffer capacity into `left` and
/// `right`, replacing non-finite samples with `0.0`. Allocates nothing.
pub fn CompiledGraph::process(self : CompiledGraph) -> Unit {
  ignore(
    self.render_output(
      n=self.compiled_buffer_capacity(),
      per_sample_from=self.cycle_from,
      per_sample_until=self.cycle_until,
    ),
  )
}

///|
/// Render `frames` samples into `left` and `right` (followed by zeros up to
/// the compiled capacity), returning `true` when `0 < frames <= capacity`.
/// Returns `false` and clears the output to silence when `frames` is out of
/// range. Allocates nothing.
pub fn CompiledGraph::process_frames(
  self : CompiledGraph,
  frames : Int32,
) -> Bool {
  self.render_output(
    n=frames,
    per_sample_from=self.cycle_from,
    per_sample_until=self.cycle_until,
  )
}

///|
/// `process`, the nodes from `per_sample_from` up to `per_sample_until`
/// sample by sample, as for `render`.
fn CompiledGraph::render_output(
  self : CompiledGraph,
  n~ : Int32,
  per_sample_from~ : Int32,
  per_sample_until~ : Int32,
) -> Bool {
  if n <= 0 || n > self.compiled_buffer_capacity() {
    clear_compiled_buffers(self.lanes)
    self.rendered = 0
    self.last_sanitized_count = 0
    return false
  }
  self.render(n, per_sample_from~, per_sample_until~)
  let mut sanitized = sanitize_output(self.left, n)
  if !physical_equal(self.left, self.right) {
    sanitized += sanitize_output(self.right, n)
  }
  self.rendered = n
  self.last_sanitized_count = sanitized
  true
}

///|
/// Replace the non-finite samples of `lane` over `[0, n)` with 0.0 and zero
/// the rest; the count replaced.
/// Precondition: `0 < n <= lane.length()` (enforced at `render_output`).
fn sanitize_output(lane : AudioBuffer, n : Int32) -> Int32 {
  let sanitized = @dsp.sanitize_buffer(lane.mut_view(end=n))
  for i in n..<lane.length() {
    lane.set(i, 0.0)
  }
  sanitized
}
