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
/// The native audit starts here too, so methods inlined into the audio
/// loop are checked for all four payload types. Keep setup in the caller.
fn[T] play_edits(
  sequencer : @transport.Sequencer[T],
  steps : @transport.Steps[T],
  view : @transport.LoopView[T],
  cue : @transport.Cue[T],
  frames : @meter.BlockFrames,
  sixteenths : @transport.StepRate,
  triplets : @transport.StepRate,
  swung : @transport.Timing,
  pushed : @transport.Timing,
) -> Double {
  let mut checksum = 0
  cue.play()
  for block in 0..<2000 {
    let length = match block % 4 {
      0 => 7
      1 => 0
      2 => 16
      _ => 17
    }
    match steps.set_loop_length(length) {
      Accepted =>
        steps.set_step_rate(if length == 7 { triplets } else { sixteenths })
      TooShort => checksum += 1
      TooLong => checksum += 2
    }
    let pattern = view.read()
    let step = block % pattern.length()
    let value = pattern[step]
    steps[0] = value
    checksum += pattern.length() + steps.step_rate().steps + steps.max_steps()
    let feel = match block % 3 {
      0 => swung
      1 => pushed
      _ => @transport.Timing::straight()
    }
    sequencer.track.set_timing(feel)
    if !sequencer.track.timing().is_straight() {
      checksum += 1
    }
    guard sequencer.begin_block(frames) is Ready else { panic() }
    while sequencer.track.borrow_next_step() is Some(step) {
      if step.payload is Some(_) {
        checksum += 1
      }
      checksum += step.offset + step.index
    }
    let head = sequencer.track.playhead
    checksum += head.index() + head.length() + head.step_rate().steps
    if head.payload() is Some(_) {
      checksum += 1
    }
  }
  checksum.to_double()
}

///|
fn[T] play(
  steps : Array[T?],
  groove : Array[T?],
  weight : (T) -> Double,
) -> Double {
  let (steps, groove) = (
    @transport.Steps::over(steps[:], cycles=1),
    @transport.Steps::over(groove[:], cycles=1),
  ) catch {
    _ => abort("steps")
  }
  let sequencer = @transport.Sequencer(
    steps,
    @meter.Tempo(1000.0),
    sample_rate=@meter.SampleRate(48000.0),
  ) catch {
    _ => abort("sequencer")
  }
  let frames = @meter.BlockFrames(128) catch { _ => abort("frames") }
  let slower = @meter.Tempo(500.0) catch { _ => abort("tempo") }
  let sixteenths = try! @transport.StepRate(steps=16)
  let triplets = try! @transport.StepRate(steps=12)
  let swung = @transport.Timing(swing=0.25, delay=0.05) catch {
    _ => abort("timing")
  }
  let pushed = -swung
  let main = sequencer.track.main
  let view = @transport.LoopView(steps)
  let fill = sequencer.track.cue(groove)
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
      fill.play()
    } else if block % 64 == 0 {
      main.play()
    }
    match sequencer.begin_block(frames) {
      Ready => ()
      BlockUnread => sum = sum + 1.0
      ClockExhausted => sum = sum + 2.0
    }
    if block % 2 == 0 {
      while sequencer.track.next_onset()
            is Step(offset~, payload=Some(payload), ..) {
        sum = sum + weight(payload) * offset.to_double()
        groove[0] = steps[block % 16]
      }
    } else {
      while sequencer.track.next_step() is Step(index~, offset~, payload~) {
        let value = match payload {
          Some(payload) => weight(payload)
          None => 0.5
        }
        sum = sum + (index.to_double() + value) * offset.to_double()
        groove[0] = steps[block % 16]
      }
    }
    let phase = sequencer.track.playhead.phase()
    sum = sum +
      sequencer.track.playhead.index().to_double() +
      phase.to_double() +
      phase.to_double()
  }
  sum +
  play_edits(
    sequencer, steps, view, main, frames, sixteenths, triplets, swung, pushed,
  )
}

///|
fn[T] play_shared(
  steps_a : Array[T?],
  steps_b : Array[T?],
  weight : (T) -> Double,
) -> Double {
  let (notes_a, notes_b, alt_a) = (
    @transport.Steps::over(steps_a[:], cycles=1),
    @transport.Steps::over(steps_b[:], cycles=1),
    @transport.Steps::over(steps_b[:], cycles=2),
  ) catch {
    _ => abort("steps")
  }
  let clock = @transport.Clock::at_start(
    @meter.Tempo(1000.0),
    @meter.SampleRate(48000.0),
  ) catch {
    _ => abort("clock")
  }
  let timing_a = @transport.Timing(swing=0.2, delay=0.04) catch {
    _ => abort("timing")
  }
  let timing_b = -timing_a
  let track_a = @transport.Track(notes_a, clock, timing=timing_a)
  let track_b = @transport.Track(notes_b, clock, timing=timing_b)
  let main = track_a.main
  let fill = track_a.cue(alt_a)
  let frames = @meter.BlockFrames(128) catch { _ => abort("frames") }
  let slower = @meter.Tempo(500.0) catch { _ => abort("tempo") }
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
    notes_a[block % 16] = alt_a[block % 16]
    if block % 64 == 32 {
      fill.play()
    } else if block % 64 == 0 {
      main.play()
    }
    match clock.begin_block(frames) {
      Completed => ()
      Exhausted => sum = sum + 3.0
    }
    match track_a.begin_block() {
      Ready => ()
      BlockUnread => sum = sum + 1.0
      ClockExhausted => sum = sum + 2.0
    }
    match track_b.begin_block() {
      Ready => ()
      BlockUnread => sum = sum + 1.0
      ClockExhausted => sum = sum + 2.0
    }
    if block % 2 == 0 {
      while track_a.next_onset() is Step(offset~, payload=Some(payload), ..) {
        sum = sum + weight(payload) * offset.to_double()
      }
      while track_b.next_step() is Step(index~, offset~, payload~) {
        let value = match payload {
          Some(payload) => weight(payload)
          None => 0.5
        }
        sum = sum + (index.to_double() + value) * offset.to_double()
      }
    } else {
      while track_a.next_step() is Step(index~, offset~, payload~) {
        let value = match payload {
          Some(payload) => weight(payload)
          None => 0.5
        }
        sum = sum + (index.to_double() + value) * offset.to_double()
      }
      while track_b.next_onset() is Step(offset~, payload=Some(payload), ..) {
        sum = sum + weight(payload) * offset.to_double()
      }
    }
    let phase_a = track_a.playhead.phase()
    let phase_b = track_b.playhead.phase()
    let pos = clock.position()
    sum = sum +
      track_a.playhead.index().to_double() +
      phase_a.to_double() +
      track_b.playhead.index().to_double() +
      phase_b.to_double() +
      pos.to_double()
  }
  sum
}

///|
fn probe_oscillator() -> Double {
  let sample_rate = @dsp.SampleRate(48000.0) catch { _ => abort("rate") }
  let ctx = @dsp.DspContext(sample_rate~, block_size=128) catch {
    _ => abort("ctx")
  }
  let output = ctx.make_buffer()
  let osc = @dsp.Oscillator()
  let backup = @dsp.Oscillator()
  let step_fwd = @dsp.PhaseStep::from_hz(440.0, sample_rate) catch {
    _ => abort("step_fwd")
  }
  let step_rev = @dsp.PhaseStep::from_hz(-220.0, sample_rate) catch {
    _ => abort("step_rev")
  }
  let waveforms : Array[@dsp.Waveform] = [Sine, Saw, Square, Triangle]
  let mut sum = 0.0
  for block in 0..<120 {
    let step = if block % 3 == 0 { step_rev } else { step_fwd }
    let width = @dsp.PulseWidth::clamped(0.1 + (block % 8).to_double() * 0.1)
    let offset : Float = if block % 5 == 0 { 0.0 } else { 0.125 }
    let samples = osc.tick_waveform(waveform=waveforms[(block + 1) % 4], step~) +
      osc.tick_waveform_offset(
        waveform=waveforms[block % 4],
        step~,
        phase_offset_turns=offset,
      ) +
      osc.tick_pulse(step~, width~)
    sum = sum + samples.to_double()
    osc.fill_waveform(output.mut_view(), waveform=waveforms[block % 4], step~)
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
  let init_delay = @dsp.FractionalDelaySamples(samples=4.5, capacity=64) catch {
    _ => abort("delay")
  }
  let alt_delay = @dsp.FractionalDelaySamples(samples=12.25, capacity=64) catch {
    _ => abort("alt_delay")
  }
  let fb_a = @dsp.FeedbackAmount::assume_valid(0.35)
  let fb_b = @dsp.FeedbackAmount::assume_valid(-0.2)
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
      delay.process_in_place(buffer.mut_view())
    } else {
      delay.process_modulated_in_place(
        buffer.mut_view(),
        delays=mod_delays.view(),
      )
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
/// The past of a sound: a loop in runs whose time stands still, moves and jumps, which
/// gets too loud, holds a sample that is no number, is released and is played again.
fn probe_ago() -> Double {
  let sample_rate = @dsp.SampleRate(48000.0) catch { _ => abort("rate") }
  let ctx = @dsp.DspContext(sample_rate~, block_size=128) catch {
    _ => abort("ctx")
  }
  let input = ctx.make_buffer()
  let past = ctx.make_buffer()
  let seconds = ctx.make_buffer()
  let ago = @dsp.Ago(longest_s=0.1, turns=CanGrow, block_size=128, sample_rate~)
  let mut sum = 0.0
  for block in 0..<240 {
    for i in 0..<seconds.length() {
      let moving : Float = if block % 3 == 0 {
        Float::from_int(i) * 0.00001
      } else {
        0.0
      }
      seconds.set(i, (if block % 40 < 20 { 0.001 } else { 0.05 }) + moving)
    }
    if block % 80 == 50 {
      ago.release()
    } else if block % 80 == 79 {
      ago.hold()
    }
    ago.set_times(seconds, 0, 128)
    let mut from = 0
    while from < 128 {
      let until = from + ago.reach(from, 128)
      ago.read(past, from, until)
      for i in from..<until {
        let new : Float = if block % 60 == 59 && i == 3 {
          (1.0 : Float) / 0.0
        } else {
          0.5
        }
        input.set(i, new + past.get(i) * 1.2)
        sum = sum + past.get(i).to_double()
      }
      ago.write(input, from, until)
      from = until
    }
    sum = sum + ago.samples()
    if block == 200 && !ago.is_silent() {
      ago.reset()
    }
  }
  sum
}

///|
/// Every curve and a hold, with amounts and samples of any size, and a new note.
fn probe_waveshaper() -> Double {
  let mut sum = 0.0
  let sample_rate = @dsp.SampleRate(48000.0) catch { _ => abort("rate") }
  for curve in [@dsp.Curve::Warm, Fold, Crush] {
    let shaper = @dsp.Waveshaper(curve)
    for i in 0..<400 {
      let sample = Float::from_int(i % 40 - 20) * 0.1
      sum += shaper
        .tick(sample, amount=Float::from_int(i - 20) * 0.03)
        .to_double()
      if i == 200 {
        shaper.reset()
      }
    }
    sum += shaper.tick((0.0 : Float) / 0.0, amount=1.0).to_double()
  }
  let hold = @dsp.SampleHold(sample_rate)
  for i in 0..<400 {
    let sample = Float::from_int(i % 40 - 20) * 0.1
    sum += hold.tick(sample, rate=Float::from_int(i - 20) * 200.0).to_double()
    if i == 200 {
      hold.reset()
    }
  }
  let comb = @dsp.Comb(sample_rate)
  for i in 0..<400 {
    let exc : Float = if i % 100 == 0 { 1.0 } else { 0.0 }
    sum += comb.tick(exc, pitch_hz=220.0, decay_s=1.0, damp=0.5).to_double()
    if i == 200 {
      comb.reset()
    }
  }
  sum
}

///|
/// Each calculation, with divisors on both sides of 0 and at it.
fn probe_calculation() -> Double {
  let a = @dsp.AudioBuffer::filled(64)
  let b = @dsp.AudioBuffer::filled(64)
  let output = @dsp.AudioBuffer::filled(64)
  for i in 0..<64 {
    a.set(i, Float::from_int(i % 7 - 3))
    b.set(i, Float::from_int(i % 5 - 2) * 0.0006)
  }
  let mut sum = 0.0
  for calculation in [@dsp.Calculation::Multiply, Divide, Max, Min] {
    calculation.run(a, b, output, 0, 64)
    for i in 0..<64 {
      sum += output.get(i).to_double()
    }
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
    probe_oscillator() +
    probe_fractional_delay() +
    probe_ago() +
    probe_waveshaper() +
    probe_calculation() +
    (probe_hit_voice() catch { _ => abort("a probe setting was refused") }) +
    probe_voice_parts() +
    probe_note_changes() +
    probe_euclid_random() +
    probe_rational() +
    probe_score_vm(),
  )
}

///|
/// The STRIKE-shaped voice the #458 measurements time, built from `dsp`'s
/// parts: strikes from silence and while ringing, alternating tunings with
/// and without a pitch drop, ticked and rendered.
fn probe_hit_voice() -> Double raise @dsp.DspValueError {
  let rate = @dsp.SampleRate(48000.0)
  let tuning = (hz : Double, drop : Double) => {
    @hit_voice.HitTuning(
      step_turns=hz / 48000.0,
      ratio=1.5,
      peak_turns=0.5,
      decay_s=0.05,
      depth_decay_share=0.3,
      pitch_drop_ratio=drop,
      pitch_drop_decay_s=0.035,
      drive=1.5,
      sample_rate=rate,
    )
  }
  let tunings = [tuning(55.0, 2.0), tuning(180.0, 1.0)]
  let voice = @hit_voice.HitVoice(
    attack_s=0.003,
    sample_rate=rate,
    tuning=tunings[0],
  )
  let block = FixedArray::make(128, (0.0 : Float))
  let mut sum = 0.0
  for b in 0..<200 {
    // Struck every other block while ringing, and after 40 blocks of rest
    // from silence.
    if b % 2 == 0 && b % 80 < 40 {
      voice.strike(tunings[b / 2 % 2])
    }
    if b % 4 == 0 {
      voice.render(block)
      sum = sum + block[127].to_double()
    } else {
      for _ in 0..<128 {
        sum = sum + voice.tick().to_double()
      }
    }
  }
  sum
}

///|
/// `dsp`'s voice parts after #458 stage C, audited here and in the
/// generated-code check: the `Adsr`'s tick, gates and setters, the Q0.32
/// oscillator's every waveform with and without an offset, a step computed
/// on the audio path, the glide and the ramp.
fn probe_voice_parts() -> Double {
  let rate = @dsp.SampleRate(48000.0) catch { _ => abort("rate") }
  let low = @dsp.PhaseStep::assume_valid_hz(220.0, rate)
  let high = @dsp.PhaseStep::assume_valid_hz(440.0, rate)
  let osc = @dsp.Oscillator()
  let modulator = @dsp.Oscillator()
  let lfo = @dsp.Oscillator()
  let waveforms : FixedArray[@dsp.Waveform] = [Sine, Saw, Square, Triangle]
  // A pitch ramp in `Float` turns, converted to a step every sample.
  let low_turns = Float::from_double(low.turns())
  let high_turns = Float::from_double(high.turns())
  let ramp = @dsp.Ramp(
    low_turns,
    duration=@dsp.RampTime::assume_valid_seconds(0.003, rate),
  )
  let smoother = @dsp.StepSmoother(
    low,
    smoothing=@dsp.SmoothingTime::assume_valid_seconds(0.02, rate),
  )
  let attack = @dsp.StageTime::assume_valid_seconds(0.003, rate)
  let decays = [
    @dsp.StageTime::assume_valid_seconds(0.3, rate),
    @dsp.StageTime::assume_valid_seconds(0.2, rate),
  ]
  let sustain = @dsp.SustainLevel::assume_valid(0.5)
  let release = @dsp.StageTime::assume_valid_seconds(0.1, rate)
  let env = @dsp.Adsr(attack~, decay=decays[0], sustain~, release~)
  let qs = [@dsp.QFactor::assume_valid(0.707), @dsp.QFactor::assume_valid(2.0)]
  let filter_modes = [
    @dsp.FilterMode::LowPass,
    @dsp.FilterMode::HighPass,
    @dsp.FilterMode::BandPass,
  ]
  let swept = @dsp.Svf(q=qs[0])
  let shape_times = [
    @dsp.ShapeTime::assume_valid_seconds(0.02, rate),
    @dsp.ShapeTime::assume_valid_seconds(@dsp.FOREVER, rate),
  ]
  let shape = @dsp.Shape(
    attack~,
    hold=shape_times[0],
    decay=shape_times[0],
    sustain~,
    release=shape_times[0],
    ends_with_note=true,
    sample_rate=rate,
  )
  let mut sum = 0.0
  for b in 0..<200 {
    ramp.set_target(if b % 2 == 0 { high_turns } else { low_turns })
    smoother.set_target(if b % 2 == 0 { low } else { high })
    // Every part ends and does not, in every stage.
    if b % 7 == 0 {
      shape.gate_on()
    } else if b % 7 == 4 {
      shape.gate_off()
    }
    shape.set_attack(attack)
    shape.set_hold(shape_times[b % 2])
    shape.set_decay(shape_times[b / 2 % 2])
    shape.set_sustain(sustain)
    shape.set_release(shape_times[b / 4 % 2])
    if b % 20 == 0 {
      env.gate_on()
    } else if b % 20 == 10 {
      env.gate_off()
    } else if b % 20 == 5 {
      // A decay length changed partway restarts the decay.
      env.set_decay(decays[b / 20 % 2])
    } else if b % 20 == 7 {
      // One setting at a time, as a graph parameter change sets it.
      env.set_decay(decays[(b / 20 + 1) % 2])
      env.set_sustain(sustain)
      env.set_attack(attack)
      env.set_release(release)
      swept.set_q(qs[b % 2])
    } else if b % 20 == 15 {
      // A restrike with a new shape from the level the envelope is at.
      env.gate_on_with(
        attack~,
        decay=decays[(b / 20 + 1) % 2],
        sustain~,
        release~,
      )
    }
    let waveform = waveforms[b % 4]
    for _ in 0..<128 {
      let level = shape.tick()
      let cutoff = @dsp.CutoffFrequency::nearest_hz(
        480.0 + 14400.0 * level,
        rate,
      )
      sum = sum +
        swept.tick_mode(level, cutoff~, mode=filter_modes[b % 3]).to_double()
      let modulation = modulator.tick_sine(
        step=@dsp.PhaseStep::from_float_turns(ramp.tick()),
      )
      let lfo_step = @dsp.PhaseStep::from_float_turns(modulation * 0.01)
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
        swept.tick(env.tick(), cutoff~).low.to_double()
    }
  }
  sum
}

///|
/// A bass line for `note_changes`: the detune and the voice are made here,
/// before the render.
fn probe_note_changes() -> Double {
  let rate = @dsp.SampleRate(22050.0) catch { _ => abort("rate") }
  // Semitones above the root: to the lowest and the highest note and past
  // them, both sides of an octave, and to a note above half the rate.
  let line : FixedArray[Int32] = [
    -30, -24, 0, 11, 12, 23, 24, 45, 102, 103, 200,
  ]
  // Seven cents: a pitch between two notes takes a `pow`, here before the
  // render.
  let detune = @dsp.FrequencyRatio(@pitch.midi_to_hz(69.07) / 440.0) catch {
    _ => abort("ratio")
  }
  let envelope = @dsp.Adsr(
    attack=@dsp.StageTime::assume_valid_seconds(0.003, rate),
    decay=@dsp.StageTime::assume_valid_seconds(0.4, rate),
    sustain=@dsp.SustainLevel::assume_valid(0.0),
    release=@dsp.StageTime::assume_valid_seconds(0.1, rate),
  )
  note_changes(
    line,
    rate,
    detune,
    @dsp.Oscillator(),
    @dsp.Oscillator(),
    envelope,
  )
}

///|
/// The root of the bass line, C1.
const ROOT : Int32 = 24

///|
/// One voice that takes the next step of `line` at every step boundary: the
/// note is made and its step is found in the render. The native audit
/// starts here, and also checks that no `pow` is reached.
#inline(never)
fn note_changes(
  line : FixedArray[Int32],
  rate : @dsp.SampleRate,
  detune : @dsp.FrequencyRatio,
  oscillator : @dsp.Oscillator,
  detuned : @dsp.Oscillator,
  envelope : @dsp.Adsr,
) -> Double {
  let step_frames = 97
  let mut step = @dsp.PhaseStep::from_float_turns(0.0)
  let mut detuned_step = step
  let mut sum = 0.0
  for frame in 0..<(64 * step_frames) {
    if frame % step_frames == 0 {
      let note = @pitch.MidiNote::clamped(
        ROOT + line[frame / step_frames % line.length()],
      )
      step = @dsp.PhaseStep::from_midi(note, rate)
      detuned_step = step.scale(detune)
      envelope.gate_on()
    }
    sum = sum +
      (envelope.tick() *
      (
        oscillator.tick_waveform(waveform=Triangle, step~) +
        detuned.tick_waveform(waveform=Saw, step=detuned_step)
      )).to_double()
  }
  sum
}

///|
/// Exercises `euclid` and `random` hot-path operations for native
/// zero-allocation auditing.
fn probe_euclid_random() -> Double {
  let mask = @rhythm.Rhythm::euclid(pulses=5, steps=16, rotation=1) catch {
    _ => abort("euclid")
  }
  let base_stream = @random.RandomStream(seed=42, channel=0)
  let mut sum = 0.0
  for i in 0..<256 {
    let step = i % 16
    let rot_mask = mask.rotated(i % 7 - 3)
    if mask.hit(step) {
      sum = sum + 1.0
    }
    if mask.rotated(i % 5 - 2)[step] {
      sum = sum + 0.5
    }
    if rot_mask.hit(step) {
      sum = sum + 0.25
    }
    let pos = i.to_int64()
    let ch = base_stream.with_channel(i % 4).with_seed(42 + i % 2)
    sum = sum +
      ch.u53(pos).to_double() * 1.0e-16 +
      ch.unit_double(pos) +
      ch.bipolar_double(pos) +
      ch.unit_float(pos).to_double() +
      ch.bipolar_float(pos).to_double() +
      @random.draw_pair_u53(seed=42, first=(i % 4).to_int64(), second=pos).to_double() *
      1.0e-16
    if ch.passes(pos, probability=0.5) {
      sum = sum + 0.125
    }
  }
  sum
}

///|
/// Exercises `time::Rational` hot-path arithmetic (both 64-bit fast path and
/// 128-bit wide path via `#valtype U128`/`DivMod128` + unit `RationalError`)
/// for native zero-allocation auditing.
fn probe_rational() -> Double {
  let mut acc = @time.Rational(1L, 3L)
  let wide_a = @time.Rational(4000000000000000001L, 15L)
  let wide_b = @time.Rational(4000000000000000001L, 10L)
  let half = @time.Rational(1L, 2L)
  let mut sum = 0.0
  for i in 1..<64 {
    let step = @time.Rational(i.to_int64(), (i + 7).to_int64())
    if i % 8 == 0 {
      acc = half
    }
    let checked = try {
      let x = @time.Rational::checked(i.to_int64(), (i + 7).to_int64())
      x
      .add_checked(half)
      .sub_checked(step)
      .mul_checked(step)
      .div_checked(half)
      .neg_checked()
      .reciprocal_checked()
    } catch {
      _ => half
    }
    sum = sum + checked.to_double()
    let added = acc + step
    let subbed = added - @time.Rational(1L, 5L)
    let mulled = subbed * @time.Rational(3L, 4L)
    let divided = mulled / @time.Rational(5L, 4L)
    let wide_sum = wide_a + wide_b
    let wide_diff = wide_sum - wide_a
    let neg_step = -step
    let abs_step = neg_step.abs()
    let recip = abs_step.reciprocal()
    let common = abs_step.lcm(half) catch { _ => half }
    acc = @time.Rational::from_int(i % 5) + divided
    sum = sum +
      acc.to_double() +
      wide_diff.to_double() +
      recip.to_double() +
      common.to_double() +
      acc.floor().to_double() +
      acc.ceil().to_double() +
      acc.fract().to_double() +
      Compare::compare(acc, half).to_double() +
      Compare::compare(acc, wide_diff).to_double()
    let span = @time.Span(half, acc + @time.Rational::from_int(2))
    let shifted = span.shift(step) catch { _ => span }
    let len = shifted.length() catch { _ => half }
    sum = sum + len.to_double()
    if !shifted.is_empty() && shifted.contains(shifted.start) {
      sum = sum + shifted.start.to_double()
    }
  }
  sum
}

///|
/// Exercises `score::ScoreVM::query` and `SignalBus::sample_at` across
/// all VM opcodes (Sequence, Stack, Weighted, Fast, Slow, Reverse, Iter,
/// LoopCycle, Scramble, Ply, Euclid, Degrade, Every, Jux, Instruments, Slice,
/// SetControl, ModulateControl, Song repeat) for native 0-allocation auditing.
fn probe_score_vm() -> Double {
  let bd = @score.sound("bd").expr() catch { _ => abort("bd") }
  let sd = @score.sound("sd", pitch=64.0).expr() catch { _ => abort("sd") }
  let hh = @score.sound("hh", pitch=72.0).expr() catch { _ => abort("hh") }
  let bd_sound = match bd.kind {
    Play(n) => n.sound
    _ => abort("bd_sound")
  }
  let sd_sound = match sd.kind {
    Play(n) => n.sound
    _ => abort("sd_sound")
  }
  let base = @score.PatternExpr(
    Combine(Sequence(ReadOnlyArray::from_array([bd, sd, hh]))),
  )
  let ts2 = @pattern.TimeScale(@time.Rational(2L, 1L)) catch {
    _ => abort("ts2")
  }
  let prob = @pattern.Probability(0.4) catch { _ => abort("prob") }
  let ply2 = @pattern.PlyCount(2) catch { _ => abort("ply2") }
  let r = @rhythm.Rhythm::euclid(pulses=3, steps=8) catch { _ => abort("r") }
  let c2 = @time.CycleCount(2) catch { _ => abort("c2") }
  let loop1 = @time.CycleLoop(0, cycles=c2) catch { _ => abort("loop1") }
  let scr = @pattern.Scramble(4, probability=prob, seed=7) catch {
    _ => abort("scr")
  }
  let voices : @score.PatternTree[_] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(bd_sound), Leaf(sd_sound)])),
  )
  let ctrl_tree : @score.PatternTree[@score.ControlInput] = Combine(
    Sequence(
      ReadOnlyArray::from_array([
        Leaf(Value(0.5)),
        Leaf(Signal(Sine, low=0.2, high=0.9, rate=ts2)),
      ]),
    ),
  )
  let rich = @score.PatternExpr(
    Control(
      @score.PatternExpr(
        Control(
          @score.PatternExpr(
            Instruments(
              @score.PatternExpr(
                Jux(
                  @score.PatternExpr(
                    Combine(
                      Degrade(
                        @score.PatternExpr(
                          Combine(
                            Euclid(
                              @score.PatternExpr(
                                Combine(
                                  Ply(
                                    @score.PatternExpr(
                                      Combine(
                                        Every(
                                          @score.PatternExpr(
                                            Combine(Scramble(base, scr)),
                                          ),
                                          @score.PatternExpr(
                                            Combine(
                                              Reverse(
                                                @score.PatternExpr(
                                                  Combine(
                                                    LoopCycle(
                                                      @score.PatternExpr(
                                                        Combine(Iter(base, c2)),
                                                      ),
                                                      loop1,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          c2,
                                        ),
                                      ),
                                    ),
                                    ply2,
                                  ),
                                ),
                              ),
                              r,
                            ),
                          ),
                        ),
                        prob,
                        Some(1),
                      ),
                    ),
                  ),
                  @score.PatternExpr(Combine(Fast(base, ts2))),
                ),
              ),
              voices,
            ),
          ),
          Common(Gain),
          ctrl_tree,
        ),
      ),
      Common(LowpassCutoff),
      Leaf(Signal(Ramp, low=200.0, high=2000.0, rate=ts2)),
    ),
  )
  let slice_indices : @score.PatternTree[Int32] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(0), Leaf(1), Leaf(2)])),
  )
  let sliced = @score.PatternExpr(Retrigger(rich, Slice(slice_indices, 3)))
  let struct_rhythm : @score.PatternTree[Unit] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(()), Combine(Silence), Leaf(())])),
  )
  let structured = @score.PatternExpr(Retrigger(rich, Struct(struct_rhythm)))
  let combined = @score.PatternExpr(
    Combine(Stack(ReadOnlyArray::from_array([rich, sliced, structured]))),
  )
  let prog = @score.ScoreProgram::compile_song(
    [
      @score.SongSection::from_expr(
        start=@time.Rational::zero(),
        end=@time.Rational::from_int(2),
        rate=@pattern.TimeScale::unit(),
        root=combined,
      ),
    ],
    duration=@time.Rational::from_int(2),
    repeat=true,
  ) catch {
    _ => abort("compile")
  }
  let vm = @score.ScoreVM()
  let buf = @score.EventBuffer(capacity=256)
  let mut sum = 0.0
  for i in 0..<16 {
    let start = @time.Rational(i.to_int64(), 4L)
    let end = @time.Rational((i + 1).to_int64(), 4L)
    let span = @time.Span(start, end)
    vm.query(prog, during=span, into=buf) catch {
      _ => ()
    }
    for j in 0..<buf.length() {
      let event = buf[j]
      sum = sum + event.pitch() + event.whole().start.to_double()
      for c in 0..<event.control_count() {
        ignore(event.control_key(prog, c))
        sum = sum + event.control_value(c)
      }
    }
  }
  sum
}
