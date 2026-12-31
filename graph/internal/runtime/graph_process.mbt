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
    step=@dsp.PhaseStep::from_float_turns(freq_hz * period),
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
    step=@dsp.PhaseStep::from_float_turns(freq_hz * period),
    phase_offset_turns~,
  )
  if phase_offset_turns.is_finite() {
    sample
  } else {
    0.0
  }
}

///|
/// Advance stateful channel history with `input`: stay `Shared` while only
/// `Mono` enters, and latch to `Independent` on the first `Stereo` input
/// until `reset_runtime_state()`.
fn ChannelHistory::observe(
  self : ChannelHistory,
  input : Channels,
) -> ChannelHistory {
  match (self, input) {
    (Shared, Mono) => Shared
    _ => Independent
  }
}

///|
fn ChannelHistory::width(self : ChannelHistory) -> Channels {
  match self {
    Shared => Mono
    Independent => Stereo
  }
}

///|
/// Only the first lane of a mono signal is live, even on a two-lane bus.
fn right_lane(active : FixedArray[Channels], input : Int32) -> Int32 {
  if active[input] is Stereo {
    input + 1
  } else {
    input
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
  active : FixedArray[Channels],
  out : Int32,
  from : Int32,
  until : Int32,
  rate : @dsp.SampleRate,
) -> Unit {
  match self {
    Constant(value~) => constant_run(lanes[out], from, until, value)
    Param(value~) =>
      constant_run(lanes[out], from, until, Float::from_double(value))
    GlidingParam(glide~) => glide.run(lanes[out], from, until)
    Ago(input~, time~, loops~, sets_times~, ago~) => {
      if !loops {
        ago.write(lanes[input], from, until)
      }
      if sets_times {
        ago.set_times(lanes[time], from, until)
      }
      ago.read(lanes[out], from, until)
    }
    ControlFrequencyOscillator(
      input~,
      freq_node~,
      phase~,
      feedback~,
      pitch_mod~,
      waveform~,
      osc~,
      ..
    ) as node => {
      // Every block runs its nodes from sample 0, all at once or, in a
      // feedback span, one sample at a time; a block-rate frequency holds
      // for the block, so its step is prepared once, at sample 0.
      if from == 0 {
        let freq = match nodes[freq_node] {
          Param(value~) => value
          GlidingParam(glide~) => glide.goal
          _ => lanes[input].get(0).to_double()
        }
        node.sounding = @dsp.is_finite(freq)
        if node.sounding {
          node.step = @dsp.PhaseStep::assume_valid_hz(freq, rate)
          node.base_turns = Float::from_double(freq / rate.hz)
        }
      }
      let output = lanes[out]
      if !node.sounding {
        constant_run(output, from, until, 0.0)
      } else {
        match (feedback, phase, pitch_mod) {
          (None, None, Some(pm)) if !pm.is_unity() =>
            control_modulated_run(
              osc,
              waveform,
              node.base_turns,
              lanes[pm.lane],
              output,
              from,
              until,
            )
          (None, Some(phase), Some(pm)) if !pm.is_unity() =>
            control_phase_modulated_run(
              osc,
              waveform,
              node.base_turns,
              lanes[pm.lane],
              lanes[phase],
              output,
              from,
              until,
            )
          (None, None, _) =>
            oscillator_run(osc, waveform, node.step, output, from, until)
          (None, Some(phase), _) =>
            control_phase_run(
              osc,
              waveform,
              node.step,
              lanes[phase],
              output,
              from,
              until,
            )
          (Some(fb), None, Some(pm)) if !pm.is_unity() =>
            control_modulated_feedback_run(
              osc,
              waveform,
              node.base_turns,
              lanes[pm.lane],
              lanes[fb],
              output,
              from,
              until,
            )
          (Some(fb), Some(phase), Some(pm)) if !pm.is_unity() =>
            control_phase_modulated_feedback_run(
              osc,
              waveform,
              node.base_turns,
              lanes[pm.lane],
              lanes[phase],
              lanes[fb],
              output,
              from,
              until,
            )
          (Some(fb), None, _) =>
            control_feedback_run(
              osc,
              waveform,
              node.step,
              lanes[fb],
              output,
              from,
              until,
            )
          (Some(fb), Some(phase), _) =>
            control_phase_feedback_run(
              osc,
              waveform,
              node.step,
              lanes[phase],
              lanes[fb],
              output,
              from,
              until,
            )
        }
      }
    }
    SignalFrequencyOscillator(
      input~,
      phase~,
      feedback~,
      pitch_mod~,
      period~,
      waveform~,
      osc~,
    ) =>
      match (feedback, phase, pitch_mod) {
        (None, None, Some(pm)) if !pm.is_unity() =>
          frequency_signal_modulated_run(
            osc,
            waveform,
            lanes[input],
            lanes[pm.lane],
            lanes[out],
            from,
            until,
            period,
          )
        (None, Some(phase), Some(pm)) if !pm.is_unity() =>
          phase_signal_modulated_run(
            osc,
            waveform,
            lanes[input],
            lanes[pm.lane],
            lanes[phase],
            lanes[out],
            from,
            until,
            period,
          )
        (None, None, _) =>
          frequency_signal_run(
            osc,
            waveform,
            lanes[input],
            lanes[out],
            from,
            until,
            period,
          )
        (None, Some(phase), _) =>
          phase_signal_run(
            osc,
            waveform,
            lanes[input],
            lanes[phase],
            lanes[out],
            from,
            until,
            period,
          )
        (Some(fb), None, Some(pm)) if !pm.is_unity() =>
          frequency_signal_modulated_feedback_run(
            osc,
            waveform,
            lanes[input],
            lanes[pm.lane],
            lanes[fb],
            lanes[out],
            from,
            until,
            period,
          )
        (Some(fb), Some(phase), Some(pm)) if !pm.is_unity() =>
          phase_signal_modulated_feedback_run(
            osc,
            waveform,
            lanes[input],
            lanes[pm.lane],
            lanes[phase],
            lanes[fb],
            lanes[out],
            from,
            until,
            period,
          )
        (Some(fb), None, _) =>
          frequency_signal_feedback_run(
            osc,
            waveform,
            lanes[input],
            lanes[fb],
            lanes[out],
            from,
            until,
            period,
          )
        (Some(fb), Some(phase), _) =>
          phase_signal_feedback_run(
            osc,
            waveform,
            lanes[input],
            lanes[phase],
            lanes[fb],
            lanes[out],
            from,
            until,
            period,
          )
      }
    Noise(noise~, ..) => noise_run(noise, lanes[out], from, until)
    SamplePlayer(
      output~,
      number~,
      pitch~,
      speed~,
      begin~,
      end~,
      loop_samples~,
      pitch_mod~,
      player~,
    ) => {
      let pitch_mod_buf : AudioBuffer? = match pitch_mod {
        Some(pm) if !pm.is_unity() => Some(lanes[pm.lane])
        _ => None
      }
      let layout = player.fill(
        output,
        start=from,
        end_frame=until,
        number~,
        pitch~,
        speed~,
        begin~,
        end~,
        loop_samples~,
        pitch_mod?=pitch_mod_buf,
      )
      active[out] = match layout {
        Mono => Mono
        Stereo => Stereo
      }
    }
    Vibrato(vibrato~) => vibrato.fill_ratio(lanes[out], from~, until~)
    Adsr(env~) => adsr_run(env, lanes[out], from, until)
    Shape(shape~) => shape_run(shape, lanes[out], from, until)
    Filter(input~, cutoff~, sample_rate~, mode~, filters~, ..) as node => {
      let next = node.history.observe(active[input])
      if node.history is Shared && next is Independent {
        filters[1].copy_state_from(filters[0])
      }
      node.history = next
      active[out] = next.width()
      filter_run(
        filters[0],
        mode,
        lanes[input],
        lanes[cutoff],
        lanes[out],
        from,
        until,
        sample_rate,
      )
      if next is Independent {
        filter_run(
          filters[1],
          mode,
          lanes[right_lane(active, input)],
          lanes[cutoff],
          lanes[out + 1],
          from,
          until,
          sample_rate,
        )
      }
    }
    Delay(input~, channels~, lines~, ..) as node => {
      delay_run(lines[0], lanes[input], lanes[out], from, until)
      if channels is Stereo {
        // Keep both delay histories warm: a layout change must never copy a delay line.
        let next = node.history.observe(active[input])
        node.history = next
        active[out] = next.width()
        delay_run(
          lines[1],
          lanes[right_lane(active, input)],
          lanes[out + 1],
          from,
          until,
        )
      }
    }
    Gain(input~, amount~) => {
      active[out] = active[input]
      for c in 0..<active[out].width() {
        gain_run(lanes[input + c], lanes[out + c], from, until, amount)
      }
    }
    EnvelopeGain(input~, envelope~, amount~) => {
      active[out] = active[input]
      for c in 0..<active[out].width() {
        envelope_gain_run(
          lanes[input + c],
          lanes[envelope],
          lanes[out + c],
          from,
          until,
          amount,
        )
      }
    }
    Mix(left~, right~, channels~) => {
      mix_run(lanes[left], lanes[right], lanes[out], from, until)
      if channels is Stereo {
        active[out] = if active[left] is Stereo || active[right] is Stereo {
          Stereo
        } else {
          Mono
        }
        if active[out] is Stereo {
          mix_run(
            lanes[right_lane(active, left)],
            lanes[right_lane(active, right)],
            lanes[out + 1],
            from,
            until,
          )
        }
      }
    }
    Calculate(left~, right~, calculation~) =>
      calculation.run(lanes[left], lanes[right], lanes[out], from, until)
    Clip(input~, threshold~) => {
      active[out] = active[input]
      for c in 0..<active[out].width() {
        clip_run(lanes[input + c], lanes[out + c], from, until, threshold)
      }
    }
    Waveshape(input~, amount~, shaper~) =>
      waveshape_run(
        shaper,
        lanes[input],
        lanes[amount],
        lanes[out],
        from,
        until,
      )
    Comb(input~, pitch~, decay~, damp~, comb~) =>
      comb_run(
        comb,
        lanes[input],
        lanes[pitch],
        lanes[decay],
        lanes[damp],
        lanes[out],
        from,
        until,
      )
    SampleHold(input~, rate~, holder~) =>
      sample_hold_run(
        holder,
        lanes[input],
        lanes[rate],
        lanes[out],
        from,
        until,
      )
    Output(input~, channels~) => {
      active[out] = active[input]
      copy_run(lanes[input], lanes[out], from, until)
      if channels is Stereo {
        copy_run(lanes[right_lane(active, input)], lanes[out + 1], from, until)
      }
    }
    Pan(input~, gains~) => {
      active[out] = Stereo
      gain_run(lanes[input], lanes[out], from, until, gains.left)
      gain_run(lanes[input], lanes[out + 1], from, until, gains.right)
    }
    StereoMixDown(input~) =>
      mixdown_run(
        lanes[input],
        lanes[right_lane(active, input)],
        lanes[out],
        from,
        until,
      )
    ExternalInput(channels~, left~, right~) => {
      active[out] = channels
      copy_run(left, lanes[out], from, until)
      if channels is Stereo {
        copy_run(right, lanes[out + 1], from, until)
      }
    }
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
/// A phase-modulated oscillator at a block-rate frequency: the block's
/// step, and the offset read every sample. An offset that is not finite
/// gives 0.0 for its sample.
fn control_phase_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  step : @dsp.PhaseStep,
  offsets : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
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
  period : Float,
) -> Unit {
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
  period : Float,
) -> Unit {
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
fn control_modulated_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  base_turns : Float,
  ratios : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    let turns = base_turns * ratios.get(i)
    let sample : Float = if turns.is_finite() {
      osc.tick_waveform(waveform~, step=@dsp.PhaseStep::from_float_turns(turns))
    } else {
      0.0
    }
    output.set(i, sample)
  }
}

///|
fn control_phase_modulated_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  base_turns : Float,
  ratios : AudioBuffer,
  offsets : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      tick_phase_signal(
        osc,
        waveform,
        base_turns * ratios.get(i),
        offsets.get(i),
        1.0,
      ),
    )
  }
}

///|
fn frequency_signal_modulated_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  frequencies : AudioBuffer,
  ratios : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  period : Float,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      tick_frequency_signal(
        osc,
        waveform,
        frequencies.get(i) * ratios.get(i),
        period,
      ),
    )
  }
}

///|
fn phase_signal_modulated_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  frequencies : AudioBuffer,
  ratios : AudioBuffer,
  offsets : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  period : Float,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      tick_phase_signal(
        osc,
        waveform,
        frequencies.get(i) * ratios.get(i),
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
fn shape_run(
  shape : @dsp.Shape,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, shape.tick())
  }
}

///|
fn filter_run(
  filter : @dsp.Svf,
  mode : @dsp.FilterMode,
  input : AudioBuffer,
  cutoff_hz : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  sample_rate : @dsp.SampleRate,
) -> Unit {
  for i in from..<until {
    let cutoff = @dsp.CutoffFrequency::nearest_hz(cutoff_hz.get(i), sample_rate)
    output.set(i, filter.tick_mode(input.get(i), cutoff~, mode~))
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
fn control_feedback_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  step : @dsp.PhaseStep,
  feedback : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      osc.tick_waveform_feedback(
        waveform~,
        step~,
        feedback_turns=feedback.get(i),
      ),
    )
  }
}

///|
fn control_phase_feedback_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  step : @dsp.PhaseStep,
  offsets : AudioBuffer,
  feedback : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    let phase_offset_turns = offsets.get(i)
    let sample = osc.tick_waveform_offset_feedback(
      waveform~,
      step~,
      phase_offset_turns~,
      feedback_turns=feedback.get(i),
    )
    output.set(i, if phase_offset_turns.is_finite() { sample } else { 0.0 })
  }
}

///|
fn control_modulated_feedback_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  base_turns : Float,
  pitch_mod : AudioBuffer,
  feedback : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    let turns = base_turns * pitch_mod.get(i)
    let sample : Float = if turns.is_finite() {
      osc.tick_waveform_feedback(
        waveform~,
        step=@dsp.PhaseStep::from_float_turns(turns),
        feedback_turns=feedback.get(i),
      )
    } else {
      0.0
    }
    output.set(i, sample)
  }
}

///|
fn control_phase_modulated_feedback_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  base_turns : Float,
  pitch_mod : AudioBuffer,
  offsets : AudioBuffer,
  feedback : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    let turns = base_turns * pitch_mod.get(i)
    let phase_offset_turns = offsets.get(i)
    let sample : Float = if turns.is_finite() {
      let s = osc.tick_waveform_offset_feedback(
        waveform~,
        step=@dsp.PhaseStep::from_float_turns(turns),
        phase_offset_turns~,
        feedback_turns=feedback.get(i),
      )
      if phase_offset_turns.is_finite() {
        s
      } else {
        0.0
      }
    } else {
      0.0
    }
    output.set(i, sample)
  }
}

///|
fn frequency_signal_feedback_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  frequencies : AudioBuffer,
  feedback : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  period : Float,
) -> Unit {
  for i in from..<until {
    let freq_hz = frequencies.get(i)
    let sample : Float = if freq_hz.is_finite() {
      osc.tick_waveform_feedback(
        waveform~,
        step=@dsp.PhaseStep::from_float_turns(freq_hz * period),
        feedback_turns=feedback.get(i),
      )
    } else {
      0.0
    }
    output.set(i, sample)
  }
}

///|
fn phase_signal_feedback_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  frequencies : AudioBuffer,
  offsets : AudioBuffer,
  feedback : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  period : Float,
) -> Unit {
  for i in from..<until {
    let freq_hz = frequencies.get(i)
    let phase_offset_turns = offsets.get(i)
    let sample : Float = if freq_hz.is_finite() {
      let s = osc.tick_waveform_offset_feedback(
        waveform~,
        step=@dsp.PhaseStep::from_float_turns(freq_hz * period),
        phase_offset_turns~,
        feedback_turns=feedback.get(i),
      )
      if phase_offset_turns.is_finite() {
        s
      } else {
        0.0
      }
    } else {
      0.0
    }
    output.set(i, sample)
  }
}

///|
fn frequency_signal_modulated_feedback_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  frequencies : AudioBuffer,
  pitch_mod : AudioBuffer,
  feedback : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  period : Float,
) -> Unit {
  for i in from..<until {
    let freq_hz = frequencies.get(i) * pitch_mod.get(i)
    let sample : Float = if freq_hz.is_finite() {
      osc.tick_waveform_feedback(
        waveform~,
        step=@dsp.PhaseStep::from_float_turns(freq_hz * period),
        feedback_turns=feedback.get(i),
      )
    } else {
      0.0
    }
    output.set(i, sample)
  }
}

///|
fn phase_signal_modulated_feedback_run(
  osc : Oscillator,
  waveform : @dsp.Waveform,
  frequencies : AudioBuffer,
  pitch_mod : AudioBuffer,
  offsets : AudioBuffer,
  feedback : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
  period : Float,
) -> Unit {
  for i in from..<until {
    let freq_hz = frequencies.get(i) * pitch_mod.get(i)
    let phase_offset_turns = offsets.get(i)
    let sample : Float = if freq_hz.is_finite() {
      let s = osc.tick_waveform_offset_feedback(
        waveform~,
        step=@dsp.PhaseStep::from_float_turns(freq_hz * period),
        phase_offset_turns~,
        feedback_turns=feedback.get(i),
      )
      if phase_offset_turns.is_finite() {
        s
      } else {
        0.0
      }
    } else {
      0.0
    }
    output.set(i, sample)
  }
}

///|
fn comb_run(
  comb : @dsp.Comb,
  input : AudioBuffer,
  pitch : AudioBuffer,
  decay : AudioBuffer,
  damp : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(
      i,
      comb.tick(
        input.get(i),
        pitch_hz=pitch.get(i),
        decay_s=decay.get(i),
        damp=damp.get(i),
      ),
    )
  }
}

///|
fn sample_hold_run(
  holder : @dsp.SampleHold,
  input : AudioBuffer,
  rates : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, holder.tick(input.get(i), rate=rates.get(i)))
  }
}

///|
fn waveshape_run(
  shaper : @dsp.Waveshaper,
  input : AudioBuffer,
  amounts : AudioBuffer,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  for i in from..<until {
    output.set(i, shaper.tick(input.get(i), amount=amounts.get(i)))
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
/// of the one before. Where only `Ago` closes loops, those between run in
/// pieces that are as long as the loops allow.
fn CompiledGraph::render(
  self : CompiledGraph,
  n : Int32,
  per_sample_from~ : Int32,
  per_sample_until~ : Int32,
) -> Unit {
  let rate = self.compile_sample_rate
  let nodes = self.nodes
  let lanes = self.lanes
  let active = self.active
  let lane_of = self.lane_of
  let count = nodes.length()
  for k in 0..<per_sample_from {
    nodes[k].run(nodes, lanes, active, lane_of[k], 0, n, rate)
  }
  let held = self.held
  let first_tap_lane = lane_of[count]
  for c in 0..<held.length() {
    lanes[first_tap_lane + c].set(0, held[c])
  }
  if self.runs {
    // Every loop goes through an `Ago` whose times are computed by now.
    let loops = self.loops
    for each in loops {
      each.ago.set_times(lanes[each.time], 0, n)
    }
    let mut from = 0
    while from < n {
      let mut until = n
      for each in loops {
        until = from + each.ago.reach(from, until)
      }
      for k in per_sample_from..<per_sample_until {
        nodes[k].run(nodes, lanes, active, lane_of[k], from, until, rate)
      }
      for each in loops {
        each.ago.write(lanes[each.input], from, until)
      }
      from = until
    }
  } else if per_sample_from < per_sample_until {
    let taps = self.taps
    let tap_history = self.tap_history
    let channels = self.channels
    for i in 0..<n {
      // Taps are in source order, as nodes run; each source is in the span.
      let mut k = per_sample_from
      for t in 0..<taps.length() {
        let source = taps[t]
        while k <= source {
          nodes[k].run(nodes, lanes, active, lane_of[k], i, i + 1, rate)
          k += 1
        }
        let from = lane_of[source]
        let tap = lane_of[count + t]
        lanes[tap].set(i + 1, lanes[from].get(i))
        if channels[source] is Stereo {
          let next = tap_history[t].observe(active[from])
          tap_history[t] = next
          active[tap] = next.width()
          if next is Independent {
            lanes[tap + 1].set(i + 1, lanes[right_lane(active, from)].get(i))
          }
        }
      }
      while k < per_sample_until {
        nodes[k].run(nodes, lanes, active, lane_of[k], i, i + 1, rate)
        k += 1
      }
      for each in self.loops {
        each.ago.write(lanes[each.input], i, i + 1)
      }
    }
  }
  for c in 0..<held.length() {
    held[c] = lanes[first_tap_lane + c].get(n)
  }
  for k in per_sample_until..<count {
    nodes[k].run(nodes, lanes, active, lane_of[k], 0, n, rate)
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
    self.quiet_frames = 0
    self.last_sanitized_count = 0
    return false
  }
  self.render(n, per_sample_from~, per_sample_until~)
  let mut sanitized = sanitize_output(self.left, n)
  if !physical_equal(self.left, self.right) {
    sanitized += sanitize_output(self.right, n)
  }
  self.quiet_frames = self.silent_tail(n)
  self.last_sanitized_count = sanitized
  true
}

///|
/// A read can end partway through a release. Only rendered samples
/// count toward retirement. The unused part of a lane is zero padding. What
/// goes in counts as well as what comes out: it may be heard later.
fn CompiledGraph::silent_tail(self : CompiledGraph, n : Int32) -> Int32 {
  let mut quiet = silent_end(self.left, self.right, n)
  if self.ext_left.length() > 0 {
    quiet = quiet.min(silent_end(self.ext_left, self.ext_right, n))
  }
  if quiet < n {
    quiet
  } else {
    n + self.quiet_frames.min(self.patience - n)
  }
}

///|
/// How many of the last samples before `n` are silent.
fn silent_end(left : AudioBuffer, right : AudioBuffer, n : Int32) -> Int32 {
  for i = n - 1; i >= 0; i = i - 1 {
    if left.get(i).abs() > 0.0001 || right.get(i).abs() > 0.0001 {
      return n - 1 - i
    }
  }
  n
}

///|
/// Replace the non-finite samples of `lane` over `[0, n)` with 0.0 and zero
/// the rest; the count replaced.
/// Precondition: `0 < n <= lane.length()` (enforced at `render_output`).
fn sanitize_output(lane : AudioBuffer, n : Int32) -> Int32 {
  // A sliced mutable view here creates a Wasm GC object per output lane.
  let mut sanitized = 0
  for i in 0..<n {
    if !lane.get(i).is_finite() {
      lane.set(i, 0.0)
      sanitized += 1
    }
  }
  for i in n..<lane.length() {
    lane.set(i, 0.0)
  }
  sanitized
}
