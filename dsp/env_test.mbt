///|
fn adsr(
  attack : Double,
  decay : Double,
  sustain : Double,
  release : Double,
) -> @dsp.Adsr raise {
  @dsp.Adsr(
    attack=@dsp.StageLength(attack),
    decay=@dsp.StageLength(decay),
    sustain=@dsp.SustainLevel(sustain),
    release=@dsp.StageLength(release),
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
