// Host timings for #458 stage B: each candidate beside the unchanged Double
// implementation and the comparison variants, 256 calls (one block) per
// iteration. Host numbers do not predict a Cortex-M33 without a
// double-precision FPU; see docs/performance/float-study/voice.md.
//
//   NEW_MOON_MOD=0 moon bench --target native -p dowdiness/moondsp/proto/float_voice/study

///|
const BLOCK : Int32 = 256

///|
test "bench/float_voice/sine" (b : @bench.T) {
  let hz = 261.63
  let turns = hz / RATE
  let production = @dsp.Oscillator()
  let production_step = @dsp.PhaseStep::from_valid(hz, rate48())
  let poly = @study.OscDoublePoly()
  let narrow = @study.OscDoubleNarrow()
  let float = @study.OscFloat()
  let float_step = Float::from_double(turns)
  let fixed = @float_voice.OscQ32()
  let step = @float_voice.StepQ32::from_turns(turns)
  b.bench(name="osc_production", () => {
    for _ in 0..<BLOCK {
      b.keep(production.tick_sine(step=production_step))
    }
  })
  b.bench(name="osc_double_poly", () => {
    for _ in 0..<BLOCK {
      b.keep(poly.tick_sine(step=turns))
    }
  })
  b.bench(name="osc_double_narrow", () => {
    for _ in 0..<BLOCK {
      b.keep(narrow.tick_sine(step=turns))
    }
  })
  b.bench(name="osc_float", () => {
    for _ in 0..<BLOCK {
      b.keep(float.tick_sine(step=float_step))
    }
  })
  b.bench(name="osc_q32", () => {
    for _ in 0..<BLOCK {
      b.keep(fixed.tick_sine(step~))
    }
  })
}

///|
test "bench/float_voice/pm_pair" (b : @bench.T) {
  let hz = 261.63
  let production = (@dsp.Oscillator(), @dsp.Oscillator())
  let carrier_step = @dsp.PhaseStep::from_valid(hz, rate48())
  let ratio = @dsp.FrequencyRatio::from_valid(2.0)
  let fixed = (@float_voice.OscQ32(), @float_voice.OscQ32())
  let step = @float_voice.StepQ32::from_turns(hz / RATE)
  let modulator_step = @float_voice.StepQ32::from_turns(2.0 * hz / RATE)
  b.bench(name="pm_production", () => {
    for _ in 0..<BLOCK {
      let modulation = production.0.tick_sine(step=carrier_step.scale(ratio))
      b.keep(
        production.1.tick_sine(
          step=carrier_step,
          phase_offset_turns=0.95 * modulation,
        ),
      )
    }
  })
  b.bench(name="pm_q32", () => {
    for _ in 0..<BLOCK {
      let modulation = fixed.0.tick_sine(step=modulator_step)
      b.keep(fixed.1.tick_sine(step~, phase_offset_turns=0.95 * modulation))
    }
  })
}

///|
test "bench/float_voice/ramp_moving" (b : @bench.T) {
  let production = @dsp.ParamRamp(
    Level(0.0),
    duration=@dsp.RampTime::from_valid(1.0, rate48()),
  )
  let wide = @study.RampDouble(0.0, length=48000)
  let ramp = @float_voice.Ramp(0.0, length=@float_voice.Ticks::of_count(48000))
  b.bench(name="ramp_production", () => {
    production.reset(Level(0.0))
    production.set_target(Level(1.0))
    for _ in 0..<BLOCK {
      b.keep(production.tick())
    }
  })
  b.bench(name="ramp_double_countdown", () => {
    wide.reset(0.0)
    wide.set_target(1.0)
    for _ in 0..<BLOCK {
      b.keep(wide.tick())
    }
  })
  b.bench(name="ramp_segment", () => {
    ramp.reset(0.0)
    ramp.set_target(1.0)
    for _ in 0..<BLOCK {
      b.keep(ramp.tick())
    }
  })
}

///|
test "bench/float_voice/adsr_decaying" (b : @bench.T) {
  let decay = 14400.0
  let production = @dsp.Adsr(
    attack=stage_time(0.0),
    decay=stage_time(decay),
    sustain=@dsp.SustainLevel::from_valid(0.0),
    release=stage_time(0.0),
  )
  let precomputed = @study.AdsrDouble(
    attack=0.0,
    decay=held(decay),
    sustain=0.0,
    release=0.0,
  )
  let float = @study.AdsrFloat(
    attack=0.0,
    decay=held(decay),
    sustain=0.0,
    release=0.0,
  )
  let envelope = @float_voice.Envelope(
    attack=@float_voice.Ticks::of_count(0),
    decay=@float_voice.Ticks::of_count(14400),
    sustain=@float_voice.SustainLevel(0.0),
    release=@float_voice.Ticks::of_count(0),
  )
  b.bench(name="adsr_production", () => {
    production.gate_on()
    for _ in 0..<BLOCK {
      b.keep(production.tick())
    }
  })
  b.bench(name="adsr_double_precomputed", () => {
    precomputed.gate_on()
    for _ in 0..<BLOCK {
      b.keep(precomputed.tick())
    }
  })
  b.bench(name="adsr_float_accumulated", () => {
    float.gate_on()
    for _ in 0..<BLOCK {
      b.keep(float.tick())
    }
  })
  b.bench(name="adsr_segment", () => {
    envelope.gate_on()
    for _ in 0..<BLOCK {
      b.keep(envelope.tick())
    }
  })
}

///|
test "bench/float_voice/smoother_gliding" (b : @bench.T) {
  let rate = rate48()
  let low = @dsp.PhaseStep::from_valid(220.0, rate)
  let high = @dsp.PhaseStep::from_valid(440.0, rate)
  let production = @dsp.ParamSmoother(
    low,
    smoothing=@dsp.SmoothingTime::from_valid(0.02, rate),
  )
  let wide = @study.StepSmootherDouble(
    low.turns(),
    seconds=0.02,
    sample_rate=RATE,
  )
  let fixed_low = @float_voice.StepQ32::from_turns(low.turns())
  let fixed_high = @float_voice.StepQ32::from_turns(high.turns())
  let glide = @float_voice.StepSmoother(
    fixed_low,
    smoothing=@float_voice.Smoothing::of_seconds(0.02, RATE).unwrap(),
  )
  let mut toggle = false
  b.bench(name="smoother_production", () => {
    for _ in 0..<BLOCK {
      toggle = !toggle
      production.set_target(if toggle { high } else { low })
      b.keep(production.tick())
    }
  })
  b.bench(name="smoother_double_checked_once", () => {
    for _ in 0..<BLOCK {
      toggle = !toggle
      wide.set_target(if toggle { high.turns() } else { low.turns() })
      b.keep(wide.tick())
    }
  })
  b.bench(name="smoother_q32", () => {
    for _ in 0..<BLOCK {
      toggle = !toggle
      glide.set_target(if toggle { fixed_high } else { fixed_low })
      b.keep(glide.tick())
    }
  })
}

///|
test "bench/float_voice/hit_voice" (b : @bench.T) {
  let timing = strike_timing()
  let hits = [kick(timing), snare(timing)]
  let tunings = hits.map(hit => hit.tuning(timing))
  let doubles = hits.map(hit => hit.double_tuning())
  let mirror = DoubleHitVoice(hits[0], timing)
  let voice = float_voice(hits[0], timing)
  let mut blocks = 0
  b.bench(name="voice_double_struck", () => {
    blocks += 1
    mirror.strike(doubles[blocks % 2])
    for _ in 0..<BLOCK {
      b.keep(mirror.tick())
    }
  })
  b.bench(name="voice_float_struck", () => {
    blocks += 1
    voice.strike(tunings[blocks % 2])
    for _ in 0..<BLOCK {
      b.keep(voice.tick())
    }
  })
  let four = Array::makei(4, i => float_voice(hits[i % 2], timing))
  let block = FixedArray::make(BLOCK, (0.0 : Float))
  b.bench(name="voice_float_4x_struck", () => {
    blocks += 1
    for i, v in four {
      v.strike(tunings[(blocks + i) % 2])
      v.render(block)
    }
    b.keep(block[0])
  })
}
