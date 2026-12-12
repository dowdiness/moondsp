///|
priv struct Accent {
  level : Double
}

///|
priv enum Sound {
  Kick
  Snare
  Hat
}

///|
fn[T] play(
  steps : Array[T?],
  groove : Array[T?],
  weight : (T) -> Double,
) -> Double {
  let (steps, groove) = (
    @transport.Steps(steps[:], cycles=1),
    @transport.Steps(groove[:], cycles=1),
  ) catch {
    _ => abort("steps")
  }
  let sequencer = @transport.Sequencer(
    steps,
    @transport.Tempo(1000.0),
    sample_rate=@transport.SampleRate(48000.0),
  ) catch {
    _ => abort("sequencer")
  }
  let frames = @transport.BlockFrames(128) catch { _ => abort("frames") }
  let slower = @transport.Tempo(500.0) catch { _ => abort("tempo") }
  sequencer.start()
  let mut sum = 0.0
  for block in 0..<1000 {
    if block % 100 == 50 {
      sequencer.stop()
      sequencer.start()
      sequencer.set_tempo(slower)
    }
    steps[block % 16] = groove[block % 16]
    if block % 64 == 32 {
      sequencer.play(groove)
    } else if block % 64 == 0 {
      sequencer.play(steps)
    }
    match sequencer.begin_block(frames) {
      Ready => ()
      OnsetsUnread => sum = sum + 1.0
      ClockExhausted => sum = sum + 2.0
    }
    if block % 2 == 0 {
      while sequencer.next_onset() is { offset, payload: Some(payload), } {
        sum = sum + weight(payload) * offset.to_double()
        groove[0] = steps[block % 16]
      }
    } else {
      while sequencer.next_step() is { status: Step, index, offset, payload, } {
        let value = match payload {
          Some(payload) => weight(payload)
          None => 0.5
        }
        sum = sum + (index.to_double() + value) * offset.to_double()
        groove[0] = steps[block % 16]
      }
    }
    let phase = sequencer.step_phase()
    sum = sum +
      sequencer.current_step().to_double() +
      phase.to_double() +
      phase.num.to_double() / phase.den.to_double()
  }
  sum
}

///|
fn[T] play_shared(
  steps_a : Array[T?],
  steps_b : Array[T?],
  weight : (T) -> Double,
) -> Double {
  let (track_a, track_b, alt_a) = (
    @transport.Steps(steps_a[:], cycles=1),
    @transport.Steps(steps_b[:], cycles=1),
    @transport.Steps(steps_b[:], cycles=2),
  ) catch {
    _ => abort("steps")
  }
  let clock = @transport.Clock::at_start(
    @transport.Tempo(1000.0),
    @transport.SampleRate(48000.0),
  ) catch {
    _ => abort("clock")
  }
  let cursor_a = @transport.StepCursor(track_a, clock)
  let cursor_b = @transport.StepCursor(track_b, clock)
  let frames = @transport.BlockFrames(128) catch { _ => abort("frames") }
  let slower = @transport.Tempo(500.0) catch { _ => abort("tempo") }
  clock.start()
  let mut sum = 0.0
  for block in 0..<1000 {
    if block % 100 == 50 {
      clock.stop()
      if !clock.is_running() {
        clock.start()
      }
      clock.set_tempo(slower)
    }
    track_a[block % 16] = alt_a[block % 16]
    if block % 64 == 32 {
      cursor_a.play(alt_a)
    } else if block % 64 == 0 {
      cursor_a.play(track_a)
    }
    match clock.begin_block(frames) {
      Completed => ()
      Exhausted => sum = sum + 3.0
    }
    match cursor_a.begin_block() {
      Ready => ()
      OnsetsUnread => sum = sum + 1.0
      ClockExhausted => sum = sum + 2.0
    }
    match cursor_b.begin_block() {
      Ready => ()
      OnsetsUnread => sum = sum + 1.0
      ClockExhausted => sum = sum + 2.0
    }
    if block % 2 == 0 {
      while cursor_a.next_onset() is { offset, payload: Some(payload), } {
        sum = sum + weight(payload) * offset.to_double()
      }
      while cursor_b.next_step() is { status: Step, index, offset, payload, } {
        let value = match payload {
          Some(payload) => weight(payload)
          None => 0.5
        }
        sum = sum + (index.to_double() + value) * offset.to_double()
      }
    } else {
      while cursor_a.next_step() is { status: Step, index, offset, payload, } {
        let value = match payload {
          Some(payload) => weight(payload)
          None => 0.5
        }
        sum = sum + (index.to_double() + value) * offset.to_double()
      }
      while cursor_b.next_onset() is { offset, payload: Some(payload), } {
        sum = sum + weight(payload) * offset.to_double()
      }
    }
    let phase_a = cursor_a.step_phase()
    let phase_b = cursor_b.step_phase()
    let pos = clock.position()
    sum = sum +
      cursor_a.current_step().to_double() +
      phase_a.to_double() +
      cursor_b.current_step().to_double() +
      phase_b.to_double() +
      pos.to_double()
  }
  sum
}

///|
fn probe_bandlimited_osc() -> Double {
  let sample_rate = @dsp.SampleRate(48000.0) catch { _ => abort("rate") }
  let ctx = @dsp.DspContext(sample_rate~, block_size=128) catch {
    _ => abort("ctx")
  }
  let output = ctx.make_buffer()
  let osc = @dsp.BandLimitedOscillator()
  let backup = @dsp.BandLimitedOscillator()
  let step_fwd = @dsp.PhaseStep(440.0, sample_rate) catch {
    _ => abort("step_fwd")
  }
  let step_rev = @dsp.PhaseStep(-220.0, sample_rate) catch {
    _ => abort("step_rev")
  }
  let waveforms : Array[@dsp.BandLimitedWaveform] = [Saw, Square, Pulse]
  let mut sum = 0.0
  for block in 0..<120 {
    let step = if block % 3 == 0 { step_rev } else { step_fwd }
    let pw = @dsp.PulseWidth::clamped(0.1 + (block % 8).to_double() * 0.1)
    let offset : Float = if block % 4 == 0 { 0.0 } else { 0.125 }
    let samples = osc.tick_saw(step~, phase_offset_turns=offset) +
      osc.tick_square(step~, phase_offset_turns=offset) +
      osc.tick_pulse(step~, pulse_width=pw, phase_offset_turns=offset) +
      osc.tick_waveform(
        waveform=waveforms[block % 3],
        step~,
        pulse_width=pw,
        phase_offset_turns=offset,
      )
    sum = sum + samples.to_double()
    match block % 4 {
      0 => osc.process_saw(output=output.mut_view(), step~)
      1 => osc.process_square(output=output.mut_view(), step~)
      2 => osc.process_pulse(output=output.mut_view(), step~, pulse_width=pw)
      _ =>
        osc.process_waveform(
          output=output.mut_view(),
          waveform=waveforms[block % 3],
          step~,
          pulse_width=pw,
        )
    }
    for i in 0..<output.length() {
      sum = sum + output.get(i).to_double()
    }
    if block % 16 == 8 {
      backup.copy_state_from(osc)
      osc.reset()
      osc.copy_state_from(backup)
    }
    sum = sum + osc.phase()
  }
  sum
}

///|
fn probe_fractional_delay() -> Double {
  let sample_rate = @dsp.SampleRate(48000.0) catch { _ => abort("rate") }
  let ctx = @dsp.DspContext(sample_rate~, block_size=128) catch {
    _ => abort("ctx")
  }
  let buffer = ctx.make_buffer()
  let mod_delays = ctx.make_buffer()
  let init_delay = @dsp.FractionalDelaySamples(4.5, capacity=64) catch {
    _ => abort("delay")
  }
  let alt_delay = @dsp.FractionalDelaySamples(12.25, capacity=64) catch {
    _ => abort("alt_delay")
  }
  let fb_a = @dsp.FeedbackAmount::from_valid(0.35)
  let fb_b = @dsp.FeedbackAmount::from_valid(-0.2)
  let delay = @dsp.FractionalDelayLine(init_delay, feedback=fb_a)
  let backup = @dsp.FractionalDelayLine(alt_delay, feedback=fb_b)
  let mut sum = 0.0
  for block in 0..<120 {
    for i in 0..<buffer.length() {
      let x = ((block * 13 + i) % 31).to_double() * 0.03 - 0.45
      buffer.set(i, Float::from_double(x))
      mod_delays.set(i, 0.25 + Float::from_int(i % 40) * 0.75)
    }
    let tap = delay.read(1.5 + (block % 20).to_double() * 0.5)
    delay.write(tap * 0.5 + 0.1)
    let samples = delay.tick(0.25) +
      delay.tick_with_delay(0.5, 0.0) +
      delay.tick_with_delay(0.5, 0.4) +
      delay.tick_with_delay(0.5, 8.75)
    sum = sum + samples.to_double()
    if block % 2 == 0 {
      delay.process(buffer.mut_view())
    } else {
      delay.process_modulated(buffer.mut_view(), mod_delays.as_view())
    }
    for i in 0..<buffer.length() {
      sum = sum + buffer.get(i).to_double()
    }
    if block % 12 == 6 {
      delay.set_delay_samples(alt_delay)
      delay.set_feedback(fb_b)
      if backup.copy_state_from(delay) {
        sum = sum + 1.0
      }
      delay.reset()
      if delay.copy_state_from(backup) {
        sum = sum + 1.0
      }
    } else if block % 12 == 0 {
      delay.set_delay_samples(init_delay)
      delay.set_feedback(fb_a)
    }
    sum = sum +
      delay.delay_samples() +
      delay.feedback() +
      delay.max_delay_samples().to_double()
  }
  sum
}

///|
fn main {
  let ints : Array[Int32?] = [
    for i in 0..<16 => if i % 3 == 0 { Some(i) } else { None }
  ]
  let int_groove : Array[Int32?] = [
    for i in 0..<16 => if i % 2 == 0 { Some(i + 1) } else { None }
  ]
  let doubles : Array[Double?] = [ for i in 0..<16 => Some(i.to_double()) ]
  let double_groove : Array[Double?] = [
    for i in 0..<16 => if i % 4 == 1 { Some(i.to_double()) } else { None }
  ]
  let accents : Array[Accent?] = [
    for i in 0..<16 => Some({ level: i.to_double(), })
  ]
  let accent_groove : Array[Accent?] = [
    for i in 0..<16 => if i % 5 == 0 { None } else { Some({ level: 1.0, }) }
  ]
  let sounds : Array[Sound?] = [
    for i in 0..<16 => if i % 4 == 0 { Some(Kick) } else { None }
  ]
  let sound_groove : Array[Sound?] = [
    for i in 0..<16 => if i % 2 == 0 { Some(Hat) } else { Some(Snare) }
  ]
  let weight = (sound : Sound) => {
    match sound {
      Kick => 1.0
      Snare => 2.0
      Hat => 3.0
    }
  }
  println(
    play(ints, int_groove, i => i.to_double()) +
    play(sounds, sound_groove, weight) +
    play(doubles, double_groove, d => d) +
    play(accents, accent_groove, a => a.level) +
    play_shared(ints, int_groove, i => i.to_double()) +
    play_shared(sounds, sound_groove, weight) +
    play_shared(doubles, double_groove, d => d) +
    play_shared(accents, accent_groove, a => a.level) +
    probe_bandlimited_osc() +
    probe_fractional_delay() +
    (probe_float_voice() catch { _ => abort("a probe setting was refused") }) +
    probe_double_voice_parts(),
  )
}

///|
/// The #458 stage B candidates' per-sample and per-event calls
/// (proto/float_voice), the comparison variants and the STRIKE-shaped
/// workload (proto/float_voice/study).
fn probe_float_voice() -> Double raise @float_voice.InvalidSetting {
  let rate = @float_voice.SampleRate(48000.0)
  let tuning = (hz : Double, ratio : Double, drop : Double) => {
    @study.HitTuning(
      step_turns=hz / 48000.0,
      ratio~,
      peak_turns=0.5,
      decay_s=0.3,
      depth_decay_share=0.3,
      pitch_drop_ratio=drop,
      pitch_drop_decay_s=0.035,
      drive=1.5,
      sample_rate=rate,
    )
  }
  let kick = tuning(55.0, 1.5, 2.0)
  let snare = tuning(180.0, 2.3, 1.0)
  let voice = @study.HitVoice(attack_s=0.003, sample_rate=rate, tuning=kick)
  let block = FixedArray::make(128, (0.0 : Float))
  let smoothing = @float_voice.Smoothing::of_seconds(0.02, rate)
  let low = @float_voice.StepQ32::from_turns(220.0 / 48000.0)
  let high = @float_voice.StepQ32::from_turns(440.0 / 48000.0)
  let fixed = @float_voice.OscQ32()
  let float = @study.OscFloat()
  let narrow = @study.OscDoubleNarrow()
  let poly = @study.OscDoublePoly()
  let glide = @float_voice.StepSmoother(low, smoothing~)
  let wide_glide = @study.StepSmootherDouble(
    low.turns(),
    seconds=0.02,
    sample_rate=48000.0,
  )
  let ramp = @float_voice.Ramp(0.0, length=@float_voice.Ticks::of_count(144))
  let wide_ramp = @study.RampDouble(0.0, length=144)
  let ticks = @float_voice.Ticks::of_count
  let env = @float_voice.Envelope(
    attack=ticks(144),
    decay=ticks(4800),
    sustain=@float_voice.SustainLevel(0.5),
    release=ticks(960),
  )
  let quicker = (
    ticks(96),
    ticks(4800),
    @float_voice.SustainLevel(0.25),
    ticks(960),
  )
  let wide_env = @study.AdsrDouble(
    attack=144.0,
    decay=4800.0,
    sustain=0.5,
    release=960.0,
  )
  let float_env = @study.AdsrFloat(
    attack=144.0,
    decay=4800.0,
    sustain=0.5,
    release=960.0,
  )
  let source = @float_voice.OscQ32()
  let double_source = @study.AdsrDouble(
    attack=96.0,
    decay=2400.0,
    sustain=0.4,
    release=480.0,
  )
  let hit = @float_voice.OneShot()
  let mut sum : Float = 0.0
  let mut wide_sum = 0.0
  for b in 0..<200 {
    voice.strike(if b % 2 == 0 { kick } else { snare })
    if b % 20 == 15 {
      hit.reset()
    } else if b % 20 == 5 {
      hit.strike_at_peak(decay=ticks(b % 7 * 96))
    } else if b % 5 == 0 {
      hit.strike(attack=ticks(b % 3 * 48), decay=ticks(b % 7 * 96))
    }
    voice.render(block)
    sum = sum + block[0] + block[127]
    fixed.set_phase_units((b * 7919).reinterpret_as_uint())
    fixed.reset()
    fixed.copy_state_from(source)
    float.set_phase(Float::from_int(b % 17) / 17.0)
    narrow.set_phase((b % 19).to_double() / 19.0)
    poly.set_phase((b % 23).to_double() / 23.0)
    ramp.reset(if b % 2 == 0 { 0.25 } else { -0.25 })
    wide_sum = wide_sum +
      float.phase().to_double() +
      narrow.phase() +
      poly.phase()
    glide.reset(if b % 2 == 0 { high } else { low })
    glide.set_target(if b % 2 == 0 { high } else { low })
    wide_glide.set_target(if b % 2 == 0 { high.turns() } else { low.turns() })
    ramp.set_target(if b % 2 == 0 { 1.0 } else { -1.0 })
    wide_ramp.reset(if b % 2 == 0 { 1.0 } else { -1.0 })
    wide_ramp.set_target(if b % 2 == 0 { 1.0 } else { -1.0 })
    if b % 20 == 0 {
      env.gate_on()
      wide_env.gate_on()
      float_env.gate_on()
      env.configure(
        attack=quicker.0,
        decay=quicker.1,
        sustain=quicker.2,
        release=quicker.3,
      )
      env.copy_state_from(env)
      env.reset()
      float_env.configure(attack=96.0, decay=2400.0, sustain=0.4, release=480.0)
      wide_env.reset()
      wide_env.copy_state_from(double_source)
    } else if b % 20 == 10 {
      env.gate_off()
      wide_env.gate_off()
      float_env.gate_off()
    }
    for i in 0..<128 {
      let offset = block[i] * 1.7
      sum = sum +
        fixed.tick_sine_offset(step=glide.tick(), phase_offset_turns=offset) +
        float.tick_sine(step=0.01, phase_offset_turns=offset) +
        narrow.tick_sine(step=wide_glide.tick(), phase_offset_turns=offset) +
        poly.tick_sine(step=0.01, phase_offset_turns=offset) +
        ramp.tick() +
        env.tick() +
        wide_env.tick() +
        float_env.tick() +
        hit.tick() +
        @study.sine_of_turns(block[i]) +
        Float::from_int(@float_voice.StepQ32::from_turns_float(offset).units())
      let env_stage = match env.stage() {
        Idle => 0.0
        Attack => 1.0
        Decay => 2.0
        Sustain => 3.0
        Release => 4.0
      }
      let float_env_stage = match float_env.stage() {
        Idle => 0.0
        Attack => 1.0
        Decay => 2.0
        Sustain => 3.0
        Release => 4.0
      }
      let wide_env_stage = match wide_env.stage() {
        Idle => 0.0
        Attack => 1.0
        Decay => 2.0
        Sustain => 3.0
        Release => 4.0
      }
      let hit_stage = match hit.stage() {
        Idle => 0.0
        Attack => 1.0
        Decay => 2.0
      }
      wide_sum = wide_sum +
        fixed.phase() +
        fixed.phase_units().to_double() +
        @float_voice.StepQ32::of_units(i).turns() +
        @float_voice.StepQ32::of_units(i).units().to_double() +
        glide.current().turns() +
        glide.target().turns() +
        wide_glide.current() +
        ramp.current().to_double() +
        ramp.target().to_double() +
        wide_ramp.current() +
        wide_ramp.target() +
        env.level().to_double() +
        float_env.level().to_double() +
        wide_env.level() +
        env_stage +
        float_env_stage +
        wide_env_stage +
        hit.level().to_double() +
        hit_stage +
        wide_ramp.tick()
    }
  }
  wide_sum = wide_sum +
    probe_float_voice_accessors(
      fixed, source, float, narrow, poly, glide, wide_glide, ramp, wide_ramp, env,
      wide_env, float_env, double_source, low, high, quicker, hit,
    )
  sum.to_double() + wide_sum
}

///|
fn probe_float_voice_accessors(
  fixed : @float_voice.OscQ32,
  source : @float_voice.OscQ32,
  float : @study.OscFloat,
  narrow : @study.OscDoubleNarrow,
  poly : @study.OscDoublePoly,
  glide : @float_voice.StepSmoother,
  wide_glide : @study.StepSmootherDouble,
  ramp : @float_voice.Ramp,
  wide_ramp : @study.RampDouble,
  env : @float_voice.Envelope,
  wide_env : @study.AdsrDouble,
  float_env : @study.AdsrFloat,
  double_source : @study.AdsrDouble,
  low : @float_voice.StepQ32,
  high : @float_voice.StepQ32,
  quicker : (
    @float_voice.Ticks,
    @float_voice.Ticks,
    @float_voice.SustainLevel,
    @float_voice.Ticks,
  ),
  hit : @float_voice.OneShot,
) -> Double {
  fixed.set_phase_units(7919U)
  fixed.reset()
  fixed.copy_state_from(source)
  float.set_phase(0.25)
  narrow.set_phase(0.25)
  poly.set_phase(0.25)
  glide.reset(low)
  glide.set_target(high)
  wide_glide.set_target(high.turns())
  ramp.reset(0.25)
  ramp.set_target(-0.25)
  wide_ramp.reset(0.25)
  wide_ramp.set_target(-0.25)
  env.gate_on()
  env.configure(
    attack=quicker.0,
    decay=quicker.1,
    sustain=quicker.2,
    release=quicker.3,
  )
  env.copy_state_from(env)
  env.reset()
  wide_env.gate_on()
  wide_env.reset()
  wide_env.copy_state_from(double_source)
  wide_env.gate_off()
  float_env.configure(attack=96.0, decay=2400.0, sustain=0.4, release=480.0)
  float_env.gate_on()
  float_env.gate_off()
  let env_stage = match env.stage() {
    Idle => 0.0
    Attack => 1.0
    Decay => 2.0
    Sustain => 3.0
    Release => 4.0
  }
  let float_env_stage = match float_env.stage() {
    Idle => 0.0
    Attack => 1.0
    Decay => 2.0
    Sustain => 3.0
    Release => 4.0
  }
  let wide_env_stage = match wide_env.stage() {
    Idle => 0.0
    Attack => 1.0
    Decay => 2.0
    Sustain => 3.0
    Release => 4.0
  }
  let hit_stage = match hit.stage() {
    Idle => 0.0
    Attack => 1.0
    Decay => 2.0
  }
  fixed.phase() +
  fixed.phase_units().to_double() +
  @float_voice.StepQ32::of_units(7).turns() +
  @float_voice.StepQ32::of_units(7).units().to_double() +
  glide.current().turns() +
  glide.target().turns() +
  wide_glide.current() +
  ramp.current().to_double() +
  ramp.target().to_double() +
  wide_ramp.current() +
  wide_ramp.target() +
  float.phase().to_double() +
  narrow.phase() +
  poly.phase() +
  env.level().to_double() +
  float_env.level().to_double() +
  wide_env.level() +
  env_stage +
  float_env_stage +
  wide_env_stage +
  hit_stage
}

///|
/// `dsp`'s voice parts the #458 prototypes are compared with, so the
/// generated-code check sees both in one program: the Double ramp and
/// smoother, the baseline; since stage C1 the Float `Adsr`, whose tick,
/// gates and `configure` are audited here and in the generated-code check;
/// and since stage C2 the Q0.32 oscillator, every waveform and a step
/// computed on the audio path.
fn probe_double_voice_parts() -> Double {
  let rate = @dsp.SampleRate(48000.0) catch { _ => abort("rate") }
  let low = @dsp.PhaseStep::from_valid(220.0, rate)
  let high = @dsp.PhaseStep::from_valid(440.0, rate)
  let osc = @dsp.Oscillator()
  let modulator = @dsp.Oscillator()
  let lfo = @dsp.Oscillator()
  let waveforms : FixedArray[@dsp.Waveform] = [Sine, Saw, Square, Triangle]
  let ramp = @dsp.ParamRamp(
    low,
    duration=@dsp.RampTime::from_valid(0.003, rate),
  )
  let smoother = @dsp.ParamSmoother(
    low,
    smoothing=@dsp.SmoothingTime::from_valid(0.02, rate),
  )
  let attack = @dsp.StageTime::from_valid(0.003, rate)
  let decays = [
    @dsp.StageTime::from_valid(0.3, rate),
    @dsp.StageTime::from_valid(0.2, rate),
  ]
  let sustain = @dsp.SustainLevel::from_valid(0.5)
  let release = @dsp.StageTime::from_valid(0.1, rate)
  let env = @dsp.Adsr(attack~, decay=decays[0], sustain~, release~)
  let mut sum = 0.0
  for b in 0..<200 {
    ramp.set_target(if b % 2 == 0 { high } else { low })
    smoother.set_target(if b % 2 == 0 { low } else { high })
    if b % 20 == 0 {
      env.gate_on()
    } else if b % 20 == 10 {
      env.gate_off()
    } else if b % 20 == 5 {
      // A decay length changed partway restarts the decay.
      env.configure(attack~, decay=decays[b / 20 % 2], sustain~, release~)
    }
    let waveform = waveforms[b % 4]
    for _ in 0..<128 {
      let modulation = modulator.tick_sine(step=ramp.tick())
      let lfo_step = @dsp.PhaseStep::of_float_turns(modulation * 0.01)
      sum = sum +
        osc
        .tick_sine_offset(step=smoother.tick(), phase_offset_turns=modulation)
        .to_double() +
        lfo.tick_waveform(waveform~, step=lfo_step).to_double() +
        osc
        .tick_waveform_offset(
          waveform~,
          step=low,
          phase_offset_turns=modulation,
        )
        .to_double() +
        env.tick().to_double()
    }
  }
  sum
}
