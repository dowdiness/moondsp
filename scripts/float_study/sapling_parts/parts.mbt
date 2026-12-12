// moondsp #458 stage B parts for Sapling's bench: instruments/bench/main.mbt
// at Sapling 38ac873 (examples/knob_synth/dsp_bench_pico2h_backend/main.mbt
// before the reorganization, at 1d61b1d).
// Setup and the list of measurements: docs/performance/float-study/voice.md,
// "Board measurements". It imports the copied candidates as @float_voice and
// the comparison package as @study. In `round()`, add
//
//   ..measure(BLOCKS, BLOCK_FRAMES, float_voice_parts(), keep=keep_float),
//   ..measure(BLOCKS, BLOCK_FRAMES, float_voice_double_parts(), keep~),
//   ..measure(BLOCKS, BLOCK_FRAMES, float_voice_strike_parts(), keep=keep_float),
//
// to `part_costs`, and make `render_costs`
//
//   [
//     ..measure(BLOCKS, 1, renderers(), keep~),
//     ..measure(BLOCKS, 1, float_voice_renderers(), keep=keep_float),
//   ]
//
// so `main()` prints them with the others (in `main_wbtest.mbt`: 41 parts,
// 11 renderers). Every part is one call per sample; `us_max_block` is the
// slowest block of 256 calls.

///|
/// One sine per sample at 48 kHz and 261.63 Hz, as `oscillator_parts`, through
/// each phase representation; then a PM pair converting its modulator step on
/// the audio path as `osc_pm_pair` scales it, the step conversion alone,
/// ramps, envelopes at 32 kHz as `adsr_decaying`, and PhaseStep glides: each
/// candidate beside the comparison variant that changes one thing. The
/// `Double` variants that return `Double` are in `float_voice_double_parts`,
/// so no narrowing is timed with them.
fn float_voice_parts() -> Array[(String, () -> Float)] {
  try {
    let turns = 261.63 / rate().hz()
    let poly = @study.OscDoublePoly()
    let narrow = @study.OscDoubleNarrow()
    let float = @study.OscFloat()
    let float_step = Float::from_double(turns)
    let modulator_turns = float_step * 2.0
    let q32 = @float_voice.OscQ32()
    let step = @float_voice.StepQ32::from_turns(turns)
    let carrier = @float_voice.OscQ32()
    let modulator = @float_voice.OscQ32()
    let mut bent = float_step
    let ticks = @float_voice.Ticks::of_count
    let ramp = @float_voice.Ramp(0.0, length=ticks(48000))
    let mut ramp_calls = 0
    let decay = 0.3 * strike_rate().hz()
    let adsr_double = @study.AdsrDouble(
      attack=0.0,
      decay~,
      sustain=0.0,
      release=0.0,
    )
    let adsr_float = @study.AdsrFloat(
      attack=0.0,
      decay~,
      sustain=0.0,
      release=0.0,
    )
    let silent = @float_voice.SustainLevel(0.0)
    let envelope = @float_voice.Envelope(
      attack=ticks(0),
      decay=@float_voice.Ticks::of_seconds(
        0.3,
        @float_voice.SampleRate(strike_rate().hz()),
      ),
      sustain=silent,
      release=ticks(0),
    )
    let sustaining = @float_voice.Envelope(
      attack=ticks(0),
      decay=ticks(0),
      sustain=@float_voice.SustainLevel(1.0),
      release=ticks(14400),
    )
    sustaining.gate_on()
    let mut adsr_calls = 0
    let low = @float_voice.StepQ32::from_turns(turns)
    let high = @float_voice.StepQ32::from_turns(2.0 * turns)
    let glide = @float_voice.StepSmoother(
      low,
      smoothing=@float_voice.Smoothing::of_seconds(
        0.02,
        @float_voice.SampleRate(rate().hz()),
      ),
    )
    let mut toggle = false
    [
      ("fv_osc_double_poly", () => poly.tick_sine(step=turns)),
      ("fv_osc_double_narrow", () => narrow.tick_sine(step=turns)),
      ("fv_osc_float", () => float.tick_sine(step=float_step)),
      ("fv_osc_q32", () => q32.tick_sine(step~)),
      (
        "fv_pm_pair_q32",
        () => {
          let modulation = modulator.tick_sine(
            step=@float_voice.StepQ32::from_turns_float(modulator_turns),
          )
          carrier.tick_sine_offset(step~, phase_offset_turns=0.95 * modulation)
        },
      ),
      (
        "fv_step_from_float",
        () => {
          bent = if bent > 0.4 { float_step } else { bent * 1.001 }
          Float::from_int(@float_voice.StepQ32::from_turns_float(bent).units())
        },
      ),
      (
        "fv_ramp_moving",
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
        "fv_adsr_double_decaying",
        () => {
          if adsr_calls % BLOCK_FRAMES == 0 {
            adsr_double.gate_on()
          }
          adsr_calls += 1
          adsr_double.tick()
        },
      ),
      (
        "fv_adsr_float_decaying",
        () => {
          if adsr_calls % BLOCK_FRAMES == 0 {
            adsr_float.gate_on()
          }
          adsr_calls += 1
          adsr_float.tick()
        },
      ),
      (
        "fv_envelope_decaying",
        () => {
          if adsr_calls % BLOCK_FRAMES == 0 {
            envelope.gate_on()
          }
          adsr_calls += 1
          envelope.tick()
        },
      ),
      ("fv_envelope_sustain", () => sustaining.tick()),
      (
        "fv_glide_q32",
        () => {
          toggle = !toggle
          glide.set_target(if toggle { high } else { low })
          Float::from_int(glide.tick().units())
        },
      ),
    ]
  } catch {
    _ => abort("a bench setting was refused")
  }
}

///|
/// The `Double` ramp and glide variants, returning `Double` as `parts()`
/// does: their only change from the candidates is the representation.
fn float_voice_double_parts() -> Array[(String, () -> Double)] {
  let turns = 261.63 / rate().hz()
  let high_turns = 2.0 * turns
  let ramp_double = @study.RampDouble(0.0, length=48000)
  let mut ramp_calls = 0
  let glide_double = @study.StepSmootherDouble(
    turns,
    seconds=0.02,
    sample_rate=rate().hz(),
  )
  let mut toggle = false
  [
    (
      "fv_ramp_double_moving",
      () => {
        if ramp_calls % BLOCK_FRAMES == 0 {
          ramp_double.reset(0.0)
          ramp_double.set_target(1.0)
        }
        ramp_calls += 1
        ramp_double.tick()
      },
    ),
    (
      "fv_glide_double",
      () => {
        toggle = !toggle
        glide_double.set_target(if toggle { high_turns } else { turns })
        glide_double.tick()
      },
    ),
  ]
}

///|
/// STRIKE's settings for `spec` at `sample_rate`, in the prototype voice's
/// units, as `@strike_voice.Tuning` derives them.
fn float_tuning(
  spec : @strike_voice.VoiceSpec,
  sample_rate : @dsp.SampleRate,
) -> @study.HitTuning raise @float_voice.InvalidSetting {
  @study.HitTuning(
    step_turns=spec.frequency_hz / sample_rate.hz(),
    ratio=spec.ratio,
    peak_turns=spec.index_rad / (2.0 * @math.PI),
    decay_s=spec.decay_s,
    depth_decay_share=spec.depth_decay_share,
    pitch_drop_ratio=@math.pow(2.0, spec.pitch_drop_semitones / 12.0),
    pitch_drop_decay_s=0.035,
    drive=spec.drive,
    sample_rate=@float_voice.SampleRate(sample_rate.hz()),
  )
}

///|
/// A prototype voice at `sample_rate` with STRIKE's 3 ms attack and glide.
fn float_hit_voice(
  sample_rate : @dsp.SampleRate,
  tuning : @study.HitTuning,
) -> @study.HitVoice raise @float_voice.InvalidSetting {
  @study.HitVoice(
    attack_s=0.003,
    sample_rate=@float_voice.SampleRate(sample_rate.hz()),
    tuning~,
  )
}

///|
/// `strike_parts()`'s four STRIKE voices, built from the prototypes at 32 kHz:
/// never struck; struck once and ringing (Kick, 60 s decay, no pitch drop);
/// restruck every block with one tuning (pitch drop kept); and struck every
/// block alternating Kick and Snare. The last one's slowest block over 256
/// is the gate's figure.
fn float_voice_strike_parts() -> Array[(String, () -> Float)] {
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
    let kick = float_tuning(kick_spec, strike_rate())
    let snare = float_tuning(patch.voice_spec(Snare), strike_rate())
    let idle = float_hit_voice(strike_rate(), kick)
    let held = float_tuning(ringing_spec(0.0), strike_rate())
    let ringing = float_hit_voice(strike_rate(), held)
    ringing.strike(held)
    let dropping = float_tuning(
      ringing_spec(kick_spec.pitch_drop_semitones),
      strike_rate(),
    )
    let restruck = float_hit_voice(strike_rate(), dropping)
    let mut restruck_calls = 0
    let struck = float_hit_voice(strike_rate(), kick)
    let mut struck_calls = 0
    [
      ("fv_strike_voice_idle", () => idle.tick()),
      ("fv_strike_voice_ringing", () => ringing.tick()),
      (
        "fv_strike_voice_restruck",
        () => {
          if restruck_calls % BLOCK_FRAMES == 0 {
            restruck.strike(dropping)
          }
          restruck_calls += 1
          restruck.tick()
        },
      ),
      (
        "fv_strike_voice_struck",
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
/// Four prototype voices filling a 256-frame block at 48 kHz, each struck
/// every block with alternating tunings, mixed: #327's four-voice target
/// shape with this voice. Then the same at 32 kHz.
fn float_voice_renderers() -> Array[(String, () -> Float)] {
  try {
    let patch = strike_patch()
    let renderer = (sample_rate : @dsp.SampleRate) => {
      let tunings = [
        float_tuning(patch.voice_spec(Kick), sample_rate),
        float_tuning(patch.voice_spec(Snare), sample_rate),
      ]
      let voices = Array::makei(4, i => {
        float_hit_voice(sample_rate, tunings[i % 2])
      })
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
      ("fv_hit_voices=4 rate=48000", renderer(rate())),
      ("fv_hit_voices=4 rate=32000", renderer(strike_rate())),
    ]
  } catch {
    _ => abort("a bench setting was refused")
  }
}
