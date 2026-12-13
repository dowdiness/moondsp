// moondsp #458 stage C parts for Sapling's bench: instruments/bench/main.mbt
// at Sapling 38ac873 (examples/knob_synth/dsp_bench_pico2h_backend/main.mbt
// before the reorganization, at 1d61b1d).
// Setup and the list of measurements: docs/performance/float-study/voice-dsp.md,
// "Reproduction" and "Board measurements". Sapling's own `@dsp` is the moondsp it pins, whose
// Double parts are the baseline; these parts import a copy of this
// revision's `dsp` as @voice_dsp and the voice built from it as @hit_voice.
// In `round()`, add
//
//   ..measure(BLOCKS, BLOCK_FRAMES, dsp_voice_parts(), keep=keep_float),
//   ..measure(BLOCKS, BLOCK_FRAMES, dsp_strike_parts(), keep=keep_float),
//
// to `part_costs`, and make `render_costs`
//
//   [
//     ..measure(BLOCKS, 1, renderers(), keep~),
//     ..measure(BLOCKS, 1, dsp_voice_renderers(), keep=keep_float),
//   ]
//
// so `main()` prints them with the others. Every part is one call per
// sample; `us_max_block` is the slowest block of 256 calls.

///|
/// `rate` as this revision's sample rate.
fn voice_rate(rate : @dsp.SampleRate) -> @voice_dsp.SampleRate {
  @voice_dsp.SampleRate(rate.hz()) catch {
    _ => abort("a bench sample rate was refused")
  }
}

///|
/// `dsp`'s voice parts after #458 stage C, each beside the Sapling part it
/// replaces: one sine per sample at 48 kHz and 261.63 Hz, as
/// `oscillator_parts`; a PM pair converting its modulator step on the audio
/// path, as `osc_pm_pair` scales it; the step conversion alone; a moving
/// ramp; a decaying envelope at 32 kHz, as `adsr_decaying`; a sustaining
/// one, as `adsr_sustain` (whose tick does not depend on the rate); and a
/// glide, as `smoother_gliding`.
fn dsp_voice_parts() -> Array[(String, () -> Float)] {
  try {
    let rate = voice_rate(rate())
    let strike_rate = voice_rate(strike_rate())
    let step = @voice_dsp.PhaseStep::from_hz(261.63, rate)
    let float_step = Float::from_double(step.turns())
    let modulator_turns = float_step * 2.0
    let sine = @voice_dsp.Oscillator()
    let carrier = @voice_dsp.Oscillator()
    let modulator = @voice_dsp.Oscillator()
    let mut bent = float_step
    let ramp = @voice_dsp.Ramp(
      0.0,
      duration=@voice_dsp.RampTime::seconds(1.0, rate),
    )
    let mut ramp_calls = 0
    let instant = @voice_dsp.StageTime::seconds(0.0, strike_rate)
    let decaying = @voice_dsp.Adsr(
      attack=instant,
      decay=@voice_dsp.StageTime::seconds(0.3, strike_rate),
      sustain=@voice_dsp.SustainLevel(0.0),
      release=instant,
    )
    let mut adsr_calls = 0
    let sustaining = @voice_dsp.Adsr(
      attack=instant,
      decay=instant,
      sustain=@voice_dsp.SustainLevel(1.0),
      release=@voice_dsp.StageTime::seconds(0.3, strike_rate),
    )
    sustaining.gate_on()
    let low = step
    let high = @voice_dsp.PhaseStep::from_hz(2.0 * 261.63, rate)
    let glide = @voice_dsp.StepSmoother(
      low,
      smoothing=@voice_dsp.SmoothingTime::seconds(0.02, rate),
    )
    let mut toggle = false
    // The steps are kept by comparing them, an integer test: their `turns()`
    // is a `Double` and would time a software conversion.
    [
      ("dsp_osc_sine", () => sine.tick_sine(step~)),
      (
        "dsp_pm_pair",
        () => {
          let modulation = modulator.tick_sine(
            step=@voice_dsp.PhaseStep::from_float_turns(modulator_turns),
          )
          carrier.tick_sine_offset(step~, phase_offset_turns=0.95 * modulation)
        },
      ),
      (
        "dsp_step_from_float",
        () => {
          bent = if bent > 0.4 { float_step } else { bent * 1.001 }
          if @voice_dsp.PhaseStep::from_float_turns(bent) == step {
            1.0
          } else {
            0.0
          }
        },
      ),
      (
        "dsp_ramp_moving",
        () => {
          if ramp_calls % BLOCK_FRAMES == 0 {
            ramp.reset(0.0)
            ramp.set_target(1.0)
          }
          ramp_calls += 1
          ramp.tick()
        },
      ),
      (
        "dsp_adsr_decaying",
        () => {
          if adsr_calls % BLOCK_FRAMES == 0 {
            decaying.gate_on()
          }
          adsr_calls += 1
          decaying.tick()
        },
      ),
      ("dsp_adsr_sustain", () => sustaining.tick()),
      (
        "dsp_glide",
        () => {
          toggle = !toggle
          glide.set_target(if toggle { high } else { low })
          if glide.tick() == high {
            1.0
          } else {
            0.0
          }
        },
      ),
    ]
  } catch {
    _ => abort("a bench setting was refused")
  }
}

///|
/// STRIKE's settings for `spec` at `sample_rate`, in the voice's units, as
/// `@strike_voice.Tuning` derives them.
fn voice_tuning(
  spec : @strike_voice.VoiceSpec,
  sample_rate : @dsp.SampleRate,
) -> @hit_voice.HitTuning raise @voice_dsp.DspValueError {
  @hit_voice.HitTuning(
    step_turns=spec.frequency_hz / sample_rate.hz(),
    ratio=spec.ratio,
    peak_turns=spec.index_rad / (2.0 * @math.PI),
    decay_s=spec.decay_s,
    depth_decay_share=spec.depth_decay_share,
    pitch_drop_ratio=@math.pow(2.0, spec.pitch_drop_semitones / 12.0),
    pitch_drop_decay_s=0.035,
    drive=spec.drive,
    sample_rate=voice_rate(sample_rate),
  )
}

///|
/// A voice at `sample_rate` with STRIKE's 3 ms attack and glide.
fn hit_voice(
  sample_rate : @dsp.SampleRate,
  tuning : @hit_voice.HitTuning,
) -> @hit_voice.HitVoice raise @voice_dsp.DspValueError {
  @hit_voice.HitVoice(
    attack_s=0.003,
    sample_rate=voice_rate(sample_rate),
    tuning~,
  )
}

///|
/// `strike_parts()`'s four STRIKE voices, built from `dsp`'s parts at 32 kHz:
/// never struck; struck once and ringing (Kick, 60 s decay, no pitch drop);
/// restruck every block with one tuning (pitch drop kept); and struck every
/// block alternating Kick and Snare. The last one's slowest block over 256
/// is the gate's figure.
fn dsp_strike_parts() -> Array[(String, () -> Float)] {
  try {
    let patch = strike_patch()
    let kick_spec = patch.voice_spec(Kick)
    let ringing_spec = (pitch_drop_semitones : Double) => {
      @strike_voice.VoiceSpec(
        frequency_hz=kick_spec.frequency_hz,
        ratio=kick_spec.ratio,
        index_rad=kick_spec.index_rad,
        decay_s=60.0,
        depth_decay_share=kick_spec.depth_decay_share,
        pitch_drop_semitones~,
        drive=kick_spec.drive,
      )
    }
    let kick = voice_tuning(kick_spec, strike_rate())
    let snare = voice_tuning(patch.voice_spec(Snare), strike_rate())
    let idle = hit_voice(strike_rate(), kick)
    let held = voice_tuning(ringing_spec(0.0), strike_rate())
    let ringing = hit_voice(strike_rate(), held)
    ringing.strike(held)
    let dropping = voice_tuning(
      ringing_spec(kick_spec.pitch_drop_semitones),
      strike_rate(),
    )
    let restruck = hit_voice(strike_rate(), dropping)
    let mut restruck_calls = 0
    let struck = hit_voice(strike_rate(), kick)
    let mut struck_calls = 0
    [
      ("dsp_strike_voice_idle", () => idle.tick()),
      ("dsp_strike_voice_ringing", () => ringing.tick()),
      (
        "dsp_strike_voice_restruck",
        () => {
          if restruck_calls % BLOCK_FRAMES == 0 {
            restruck.strike(dropping)
          }
          restruck_calls += 1
          restruck.tick()
        },
      ),
      (
        "dsp_strike_voice_struck",
        () => {
          if struck_calls % BLOCK_FRAMES == 0 {
            struck.strike(
              if struck_calls / BLOCK_FRAMES % 2 == 0 {
                kick
              } else {
                snare
              },
            )
          }
          struck_calls += 1
          struck.tick()
        },
      ),
    ]
  } catch {
    _ => abort("a bench setting was refused")
  }
}

///|
/// Four voices filling a 256-frame block at 48 kHz, each struck every block
/// with alternating tunings, mixed: #327's four-voice target shape with this
/// voice. Then the same at 32 kHz.
fn dsp_voice_renderers() -> Array[(String, () -> Float)] {
  try {
    let patch = strike_patch()
    let renderer = (sample_rate : @dsp.SampleRate) => {
      let tunings = [
        voice_tuning(patch.voice_spec(Kick), sample_rate),
        voice_tuning(patch.voice_spec(Snare), sample_rate),
      ]
      let voices = Array::makei(4, i => hit_voice(sample_rate, tunings[i % 2]))
      let block = FixedArray::make(BLOCK_FRAMES, (0.0 : Float))
      let mix = FixedArray::make(BLOCK_FRAMES, (0.0 : Float))
      let mut blocks = 0
      () => {
        blocks += 1
        mix.fill(0.0)
        for i, voice in voices {
          voice.strike(tunings[(blocks + i) % 2])
          voice.render(block)
          for j in 0..<BLOCK_FRAMES {
            mix[j] = mix[j] + block[j]
          }
        }
        mix[0]
      }
    }
    [
      ("dsp_hit_voices=4 rate=48000", renderer(rate())),
      ("dsp_hit_voices=4 rate=32000", renderer(strike_rate())),
    ]
  } catch {
    _ => abort("a bench setting was refused")
  }
}
