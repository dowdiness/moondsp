///|
/// A stage length of `samples`: at 1 Hz a second is one sample.
fn samples(samples : Double) -> @dsp.StageLength raise {
  @dsp.StageLength(samples, @dsp.SampleRate(1.0))
}

///|
/// An envelope with stage lengths in samples.
fn adsr(
  attack : Double,
  decay : Double,
  sustain : Double,
  release : Double,
) -> @dsp.Adsr raise {
  @dsp.Adsr(
    attack=samples(attack),
    decay=samples(decay),
    sustain=@dsp.SustainLevel(sustain),
    release=samples(release),
  )
}

///|
test "adsr starts in idle stage" {
  let env = adsr(240.0, 240.0, 0.5, 480.0)
  assert_true(env.stage() is @dsp.EnvStage::Idle)
  assert_true(env.level() == 0.0)
}

///|
test "adsr gate_on triggers attack" {
  let env = adsr(240.0, 240.0, 0.5, 480.0)
  env.gate_on()
  assert_true(env.stage() is @dsp.EnvStage::Attack)
}

///|
test "adsr transitions through all stages" {
  let env = adsr(1.0, 1.0, 0.5, 1.0)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(1000.0), block_size=8)
  let buf = @dsp.AudioBuffer::filled(8)
  env.gate_on()
  env.process(ctx, buf)
  assert_true(env.stage() is @dsp.EnvStage::Sustain)
  env.gate_off()
  assert_true(env.stage() is @dsp.EnvStage::Release)
  env.process(ctx, buf)
  assert_true(env.stage() is @dsp.EnvStage::Idle)
}

///|
test "adsr zero attack reaches peak immediately" {
  let env = adsr(0.0, 240.0, 0.5, 480.0)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=1)
  let buf = @dsp.AudioBuffer::filled(1)
  env.gate_on()
  env.process(ctx, buf)
  assert_true(buf.get(0) >= 0.99)
}

///|
test "adsr reset returns to idle" {
  let env = adsr(240.0, 240.0, 0.5, 480.0)
  env.gate_on()
  assert_true(env.stage() is @dsp.EnvStage::Attack)
  env.reset()
  assert_true(env.stage() is @dsp.EnvStage::Idle)
  assert_true(env.level() == 0.0)
}

///|
test "adsr zero-time attack/decay/release skips via loop not recursion" {
  let env = adsr(0.0, 0.0, 0.5, 0.0)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=1)
  let buf = @dsp.AudioBuffer::filled(1)
  // After gate_on + tick: should skip attack and decay, land on sustain
  env.gate_on()
  env.process(ctx, buf)
  assert_true(env.stage() is @dsp.EnvStage::Sustain)
  assert_true(buf.get(0) == 0.5)
  // After gate_off + tick: should skip release, land on idle
  env.gate_off()
  env.process(ctx, buf)
  assert_true(env.stage() is @dsp.EnvStage::Idle)
  assert_true(buf.get(0) == 0.0)
}

///|
test "prop: adsr output in [0, 1]" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=64)
  @qc.quick_check_fn(
    fn(params : (Double, Double, Double, Double)) {
      let (raw_a, raw_d, raw_s, raw_r) = params
      let attack = raw_a.abs() * 4800.0
      let decay = raw_d.abs() * 4800.0
      let sustain = raw_s.abs()
      let sustain_clamped = if sustain > 1.0 { 1.0 } else { sustain }
      let release = raw_r.abs() * 4800.0
      if attack.is_nan() ||
        decay.is_nan() ||
        release.is_nan() ||
        sustain_clamped.is_nan() {
        return true
      }
      let env = adsr(attack, decay, sustain_clamped, release) catch {
        _ => return false
      }
      let buf = @dsp.AudioBuffer::filled(64)
      env.gate_on()
      env.process(ctx, buf)
      for i = 0; i < 64; i = i + 1 {
        let v = buf.get(i)
        if v < -0.001 || v > 1.001 {
          return false
        }
      }
      env.gate_off()
      env.process(ctx, buf)
      for i = 0; i < 64; i = i + 1 {
        let v = buf.get(i)
        if v < -0.001 || v > 1.001 {
          return false
        }
      }
      true
    },
    max_success=100,
  )
}

///|
test "adsr retrigger during release rises from the release level" {
  let env = adsr(100.0, 100.0, 0.5, 100.0)
  env.gate_on()
  for _ in 0..<300 {
    ignore(env.tick())
  }
  env.gate_off()
  for _ in 0..<20 {
    ignore(env.tick())
  }
  let release_level = env.level()
  assert_true((release_level - 0.4).abs() < 1.0e-12)
  env.gate_on()
  let level = env.tick()
  assert_true(env.stage() is @dsp.EnvStage::Attack)
  assert_true(level >= release_level)
  assert_true((level - (release_level + 0.01)).abs() < 1.0e-12)
}

///|
test "adsr retrigger during sustain or decay rises from the current level" {
  let sustaining = adsr(100.0, 100.0, 0.5, 100.0)
  sustaining.gate_on()
  for _ in 0..<300 {
    ignore(sustaining.tick())
  }
  assert_true(sustaining.stage() is @dsp.EnvStage::Sustain)
  sustaining.gate_on()
  assert_true((sustaining.tick() - 0.51).abs() < 1.0e-12)
  assert_true(sustaining.stage() is @dsp.EnvStage::Attack)

  let decaying = adsr(100.0, 100.0, 0.5, 100.0)
  decaying.gate_on()
  for _ in 0..<110 {
    ignore(decaying.tick())
  }
  assert_true(decaying.stage() is @dsp.EnvStage::Decay)
  assert_true((decaying.level() - 0.95).abs() < 1.0e-12)
  decaying.gate_on()
  assert_true((decaying.tick() - 0.96).abs() < 1.0e-12)
  assert_true(decaying.stage() is @dsp.EnvStage::Attack)
}

///|
test "adsr retrigger with a zero attack reaches full scale at once" {
  let env = adsr(0.0, 100.0, 0.5, 100.0)
  env.gate_on()
  for _ in 0..<200 {
    ignore(env.tick())
  }
  env.gate_off()
  for _ in 0..<20 {
    ignore(env.tick())
  }
  env.gate_on()
  // Full scale at once, then the first decay step in the same sample.
  assert_true((env.tick() - (1.0 - 0.5 / 100.0)).abs() < 1.0e-12)
  assert_true(env.stage() is @dsp.EnvStage::Decay)
}

///|
test "a negative or non-finite stage time is rejected" {
  let rate = @dsp.SampleRate(48000.0)
  for seconds in [-1.0, -1.0 / 0.0, 1.0 / 0.0, 0.0 / 0.0] {
    let result : Result[@dsp.StageLength, Error] = Ok(
      @dsp.StageLength(seconds, rate),
    ) catch {
      e => Err(e)
    }
    assert_true(result is Err(@dsp.InvalidStageTime(_)))
  }
}

///|
test "a sustain level outside 0 to 1 or NaN is rejected" {
  for level in [-0.01, 1.01, -1.0 / 0.0, 1.0 / 0.0, 0.0 / 0.0] {
    let result : Result[@dsp.SustainLevel, Error] = Ok(@dsp.SustainLevel(level)) catch {
      e => Err(e)
    }
    assert_true(result is Err(@dsp.InvalidSustainLevel(_)))
  }
}

///|
test "stage length and sustain level accept their bounds" {
  let env = adsr(0.0, 0.0, 0.0, 0.0)
  env.gate_on()
  assert_eq(env.tick(), 0.0)
  assert_true(env.stage() is @dsp.EnvStage::Sustain)
  let full = adsr(0.0, 0.0, 1.0, 0.0)
  full.gate_on()
  assert_eq(full.tick(), 1.0)
}

///|
test "a stage time that overflows to infinite samples holds its level" {
  // The largest time the graph allows: finite seconds whose product with the
  // sample rate is infinite.
  let rate = @dsp.SampleRate(48000.0)
  let longest = @dsp.StageLength(1.0e308, rate)
  let held = @dsp.Adsr(
    attack=longest,
    decay=samples(0.0),
    sustain=@dsp.SustainLevel(0.5),
    release=longest,
  )
  held.gate_on()
  for _ in 0..<4 {
    assert_eq(held.tick(), 0.0)
  }
  assert_true(held.stage() is @dsp.EnvStage::Attack)

  let releasing = @dsp.Adsr(
    attack=samples(0.0),
    decay=samples(0.0),
    sustain=@dsp.SustainLevel(0.5),
    release=longest,
  )
  releasing.gate_on()
  assert_eq(releasing.tick(), 0.5)
  releasing.gate_off()
  for _ in 0..<4 {
    assert_eq(releasing.tick(), 0.5)
  }
  assert_true(releasing.stage() is @dsp.EnvStage::Release)
  releasing.set_parameters(
    attack=longest,
    decay=longest,
    sustain=@dsp.SustainLevel(0.5),
    release=longest,
  )
  releasing.gate_on()
  assert_eq(releasing.tick(), 0.5)
  assert_false(releasing.level().is_nan())
}
