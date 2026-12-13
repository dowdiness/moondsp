// Main package for docs/performance/float-study/voice-codegen.py: it drives
// the voice's `dsp` parts and the HitVoice built from them, so the generated
// wasm-gc and JS for each can be read, and so native, wasm-gc and JS can be
// checked to print the same sum.

///|
fn main {
  try {
    let rate = @dsp.SampleRate(48000.0)
    let tuning = (hz : Double, drop : Double) => {
      @hit_voice.HitTuning(
        step_turns=hz / 48000.0,
        ratio=1.5,
        peak_turns=0.5,
        decay_s=0.3,
        depth_decay_share=0.3,
        pitch_drop_ratio=drop,
        pitch_drop_decay_s=0.035,
        drive=1.5,
        sample_rate=rate,
      )
    }
    let kick = tuning(55.0, 2.0)
    let snare = tuning(180.0, 1.0)
    let voice = @hit_voice.HitVoice(
      attack_s=0.003,
      sample_rate=rate,
      tuning=kick,
    )
    let low = @dsp.PhaseStep::from_hz(220.0, rate)
    let high = @dsp.PhaseStep::from_hz(440.0, rate)
    let oscillator = @dsp.Oscillator()
    let glide = @dsp.StepSmoother(
      low,
      smoothing=@dsp.SmoothingTime::seconds(0.02, rate),
    )
    let ramp = @dsp.Ramp(0.0, duration=@dsp.RampTime::seconds(0.003, rate))
    let attack = @dsp.StageTime::seconds(0.003, rate)
    let decays = [
      @dsp.StageTime::seconds(0.1, rate),
      @dsp.StageTime::seconds(0.2, rate),
    ]
    let sustain = @dsp.SustainLevel(0.5)
    let release = @dsp.StageTime::seconds(0.02, rate)
    let env = @dsp.Adsr(attack~, decay=decays[0], sustain~, release~)
    let lfo = @dsp.Oscillator()
    let waveforms : FixedArray[@dsp.Waveform] = [Sine, Saw, Square, Triangle]
    let bandlimited = @dsp.BandLimitedOscillator()
    let bandlimited_waveforms : FixedArray[@dsp.BandLimitedWaveform] = [
      Saw,
      Square,
      Pulse,
    ]
    let block = FixedArray::make(128, (0.0 : Float))
    let mut sum : Float = 0.0
    for b in 0..<200 {
      voice.strike(if b % 2 == 0 { kick } else { snare })
      voice.render(block)
      glide.set_target(if b % 2 == 0 { high } else { low })
      ramp.set_target(if b % 2 == 0 { 1.0 } else { -1.0 })
      if b % 20 == 0 {
        env.gate_on()
      } else if b % 20 == 10 {
        env.gate_off()
      } else if b % 20 == 5 {
        env.set_decay(decays[b / 20 % 2])
      } else if b % 20 == 7 {
        env.set_decay(decays[(b / 20 + 1) % 2])
        env.set_sustain(sustain)
        env.set_attack(attack)
        env.set_release(release)
      } else if b % 20 == 15 {
        env.gate_on_with(
          attack~,
          decay=decays[(b / 20 + 1) % 2],
          sustain~,
          release~,
        )
      }
      let waveform = waveforms[b % 4]
      let bandlimited_waveform = bandlimited_waveforms[b % 3]
      for i in 0..<128 {
        let modulation = block[i]
        let lfo_step = @dsp.PhaseStep::from_float_turns(modulation * 0.01)
        sum = sum +
          oscillator.tick_sine_offset(
            step=glide.tick(),
            phase_offset_turns=modulation,
          ) +
          oscillator.tick_sine(step=low) +
          lfo.tick_waveform(waveform~, step=lfo_step) +
          lfo.tick_waveform_offset(
            waveform~,
            step=low,
            phase_offset_turns=modulation,
          ) +
          bandlimited.tick_waveform(waveform=bandlimited_waveform, step=high) +
          bandlimited.tick_waveform_offset(
            waveform=bandlimited_waveform,
            step=low,
            phase_offset_turns=modulation,
          ) +
          ramp.tick() +
          env.tick()
      }
    }
    println(sum)
  } catch {
    _ => abort("a probe setting was refused")
  }
}
