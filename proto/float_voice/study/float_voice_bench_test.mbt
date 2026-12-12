// Host timings for #458 stage B: each candidate beside the pinned pre-C2
// Double implementation and the comparison variants, 256 calls (one block) per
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
  let production = @study.OscDouble()
  let production_step = @study.step_turns(hz, RATE)
  let poly = @study.OscDoublePoly()
  let narrow = @study.OscDoubleNarrow()
  let float = @study.OscFloat()
  let float_step = Float::from_double(turns)
  let fixed = @float_voice.OscQ32()
  let step = @float_voice.StepQ32::from_turns(turns)
  b.bench(name="osc_production", () => {
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += production.tick_sine(step=production_step)
    }
    b.keep(sum)
  })
  b.bench(name="osc_double_poly", () => {
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += poly.tick_sine(step=turns)
    }
    b.keep(sum)
  })
  b.bench(name="osc_double_narrow", () => {
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += narrow.tick_sine(step=turns)
    }
    b.keep(sum)
  })
  b.bench(name="osc_float", () => {
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += float.tick_sine(step=float_step)
    }
    b.keep(sum)
  })
  b.bench(name="osc_q32", () => {
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += fixed.tick_sine(step~)
    }
    b.keep(sum)
  })
}

///|
test "bench/float_voice/pm_pair" (b : @bench.T) {
  let hz = 261.63
  let production = (@study.OscDouble(), @study.OscDouble())
  let carrier_step = @study.step_turns(hz, RATE)
  let fixed = (@float_voice.OscQ32(), @float_voice.OscQ32())
  let step = @float_voice.StepQ32::from_turns(hz / RATE)
  let modulator_turns = Float::from_double(2.0 * hz / RATE)
  b.bench(name="pm_production", () => {
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      // As pre-C2 `PhaseStep::scale(2.0)` did, every sample.
      let modulation = production.0.tick_sine(
        step=@study.fold_step_turns(carrier_step * 2.0),
      )
      sum += production.1.tick_sine(
        step=carrier_step,
        phase_offset_turns=0.95 * modulation,
      )
    }
    b.keep(sum)
  })
  b.bench(name="pm_q32", () => {
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      let modulation = fixed.0.tick_sine(
        step=@float_voice.StepQ32::from_turns_float(modulator_turns),
      )
      sum += fixed.1.tick_sine_offset(
        step~,
        phase_offset_turns=0.95 * modulation,
      )
    }
    b.keep(sum)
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
    let mut sum : Double = 0.0
    for _ in 0..<BLOCK {
      sum += production.tick().0
    }
    b.keep(sum)
  })
  b.bench(name="ramp_double_countdown", () => {
    wide.reset(0.0)
    wide.set_target(1.0)
    let mut sum : Double = 0.0
    for _ in 0..<BLOCK {
      sum += wide.tick()
    }
    b.keep(sum)
  })
  b.bench(name="ramp_segment", () => {
    ramp.reset(0.0)
    ramp.set_target(1.0)
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += ramp.tick()
    }
    b.keep(sum)
  })
}

///|
test "bench/float_voice/adsr_decaying" (b : @bench.T) {
  let decay = 14400.0
  // `dsp`'s envelope since #458 stage C1, the candidate below in production.
  let samples = @dsp.SampleRate(1.0)
  let production = @dsp.Adsr(
    attack=@dsp.StageTime(0.0, samples),
    decay=@dsp.StageTime(decay, samples),
    sustain=@dsp.SustainLevel(0.0),
    release=@dsp.StageTime(0.0, samples),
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
  b.bench(name="adsr_dsp", () => {
    production.gate_on()
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += production.tick()
    }
    b.keep(sum)
  })
  b.bench(name="adsr_double_precomputed", () => {
    precomputed.gate_on()
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += precomputed.tick()
    }
    b.keep(sum)
  })
  b.bench(name="adsr_float_accumulated", () => {
    float.gate_on()
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += float.tick()
    }
    b.keep(sum)
  })
  b.bench(name="adsr_segment", () => {
    envelope.gate_on()
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += envelope.tick()
    }
    b.keep(sum)
  })
}

///|
/// The pre-C2 `PhaseStep` in turns, with its `Smoothable` impl as it was, so
/// `dsp`'s `ParamSmoother` over it runs the pre-C2 production glide.
#derive(Eq, Compare)
priv struct PreC2Step(Double)

///|
impl @dsp.Smoothable for PreC2Step with fn toward(current, target, keep) {
  if !@dsp.is_finite(keep) || keep <= 0.0 {
    return target
  }
  if keep >= 1.0 {
    return current
  }
  let raw = keep * current.0 + (1.0 - keep) * target.0
  let lo = if current.0 < target.0 { current.0 } else { target.0 }
  let hi = if current.0 > target.0 { current.0 } else { target.0 }
  PreC2Step(
    if !@dsp.is_finite(raw) {
      target.0
    } else if raw < lo {
      lo
    } else if raw > hi {
      hi
    } else {
      raw
    },
  )
}

///|
test "bench/float_voice/smoother_gliding" (b : @bench.T) {
  let low = @study.step_turns(220.0, RATE)
  let high = @study.step_turns(440.0, RATE)
  let production = @dsp.ParamSmoother(
    PreC2Step(low),
    smoothing=@dsp.SmoothingTime::from_valid(0.02, rate48()),
  )
  let wide = @study.StepSmootherDouble(low, seconds=0.02, sample_rate=RATE)

  let fixed_low = @float_voice.StepQ32::from_turns(low)
  let fixed_high = @float_voice.StepQ32::from_turns(high)
  let glide = @float_voice.StepSmoother(
    fixed_low,
    smoothing=@float_voice.Smoothing::of_seconds(
      0.02,
      @float_voice.SampleRate(RATE),
    ),
  )
  let production_block = FixedArray::make(BLOCK, PreC2Step(low))
  let q32_block = FixedArray::make(BLOCK, fixed_low)
  let mut toggle = false
  b.bench(name="smoother_production", () => {
    for i in 0..<BLOCK {
      toggle = !toggle
      production.set_target(PreC2Step(if toggle { high } else { low }))
      production_block[i] = production.tick()
    }
    b.keep(production_block[0])
  })
  b.bench(name="smoother_double_checked_once", () => {
    let mut sum : Double = 0.0
    for _ in 0..<BLOCK {
      toggle = !toggle
      wide.set_target(if toggle { high } else { low })
      sum += wide.tick()
    }
    b.keep(sum)
  })
  b.bench(name="smoother_q32", () => {
    for i in 0..<BLOCK {
      toggle = !toggle
      glide.set_target(if toggle { fixed_high } else { fixed_low })
      q32_block[i] = glide.tick()
    }
    b.keep(q32_block[0])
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
    let mut sum : Double = 0.0
    for _ in 0..<BLOCK {
      sum += mirror.tick()
    }
    b.keep(sum)
  })
  b.bench(name="voice_float_struck", () => {
    blocks += 1
    voice.strike(tunings[blocks % 2])
    let mut sum : Float = 0.0
    for _ in 0..<BLOCK {
      sum += voice.tick()
    }
    b.keep(sum)
  })
  let four_double = Array::makei(4, i => DoubleHitVoice(hits[i % 2], timing))
  let double_block = FixedArray::make(BLOCK, (0.0 : Double))
  let four = Array::makei(4, i => float_voice(hits[i % 2], timing))
  let block = FixedArray::make(BLOCK, (0.0 : Float))
  b.bench(name="voice_double_4x_struck", () => {
    blocks += 1
    for i, v in four_double {
      v.strike(doubles[(blocks + i) % 2])
      for j in 0..<BLOCK {
        double_block[j] = v.tick()
      }
    }
    b.keep(double_block[0])
  })
  b.bench(name="voice_float_4x_struck", () => {
    blocks += 1
    for i, v in four {
      v.strike(tunings[(blocks + i) % 2])
      v.render(block)
    }
    b.keep(block[0])
  })
  // The same four voices, each tick summed as the single-voice parts are,
  // without `render`.
  b.bench(name="voice_double_4x_summed", () => {
    blocks += 1
    let mut sum : Double = 0.0
    for i, v in four_double {
      v.strike(doubles[(blocks + i) % 2])
      for _ in 0..<BLOCK {
        sum += v.tick()
      }
    }
    b.keep(sum)
  })
  b.bench(name="voice_float_4x_summed", () => {
    blocks += 1
    let mut sum : Float = 0.0
    for i, v in four {
      v.strike(tunings[(blocks + i) % 2])
      for _ in 0..<BLOCK {
        sum += v.tick()
      }
    }
    b.keep(sum)
  })
}
