///|
/// A stage length of `samples`: at 1 Hz a second is one sample.
fn samples(count : Double) -> @dsp.StageLength raise {
  @dsp.StageLength(count, @dsp.SampleRate(1.0))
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
test "prop: a stage time is accepted exactly when finite and at least 0" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let seconds = any_double(input.0)
      let finite_non_negative = seconds >= 0.0 && seconds < 1.0 / 0.0
      match (Ok(@dsp.StageLength(seconds, rate)) catch { e => Err(e) }) {
        Ok(_) => finite_non_negative
        Err(@dsp.InvalidStageTime(rejected)) =>
          !finite_non_negative && rejected.to_string() == seconds.to_string()
        Err(_) => false
      }
    },
    max_success=1000,
  )
}

///|
test "prop: a sustain level is accepted exactly from 0 to 1" {
  @qc.quick_check_fn(
    (bits : UInt64) => {
      let level = match bits % 3UL {
        0UL => any_double(bits >> 2)
        1UL => ((bits >> 2) % 1001UL).to_double() / 1000.0
        _ => ((bits >> 2) % 3001UL).to_double() / 1000.0 - 1.0
      }
      let in_range = level >= 0.0 && level <= 1.0
      match (Ok(@dsp.SustainLevel(level)) catch { e => Err(e) }) {
        Ok(_) => in_range
        Err(@dsp.InvalidSustainLevel(_)) => !in_range
        Err(_) => false
      }
    },
    max_success=1000,
  )
}

///|
/// A stage time in seconds: often a few samples at `rate`, otherwise any
/// double, including ones whose length overflows.
fn stage_seconds(bits : UInt64, rate : @dsp.SampleRate) -> Double {
  if bits % 2UL == 0UL {
    ((bits >> 1) % 40UL).to_double() / rate.hz()
  } else {
    any_double(bits >> 1).abs()
  }
}

///|
test "prop: an envelope stays within 0 to 1 and a gate-on rises from its level" {
  @qc.quick_check_fn(
    (input : (((UInt64, UInt64), (UInt64, UInt64, UInt64)), Array[UInt32])) => {
      let (
        ((rate_bits, attack_bits), (decay_bits, sustain_bits, release_bits)),
        ops,
      ) = input
      let rate = @dsp.SampleRate(any_double(rate_bits).abs()) catch {
        _ => return true
      }
      let attack = stage_seconds(attack_bits, rate)
      let make = () => {
        @dsp.Adsr(
          attack=@dsp.StageLength(attack, rate),
          decay=@dsp.StageLength(stage_seconds(decay_bits, rate), rate),
          sustain=@dsp.SustainLevel(
            (sustain_bits % 1001UL).to_double() / 1000.0,
          ),
          release=@dsp.StageLength(stage_seconds(release_bits, rate), rate),
        )
      }
      let env = make() catch { _ => return true }
      let attack_samples = attack * rate.hz()
      let mut rising_from : Double? = None
      for op in ops {
        match op % 3U {
          0U => {
            rising_from = Some(env.level())
            env.gate_on()
          }
          1U => {
            rising_from = None
            env.gate_off()
          }
          _ =>
            for _ in 0U..<(op / 3U % 64U) {
              let value = env.tick()
              guard value >= 0.0 &&
                value <= 1.0 &&
                value == Float::from_double(env.level()) else {
                return false
              }
              if rising_from is Some(level) {
                rising_from = None
                let expected = if attack_samples == 0.0 {
                  let fresh = make() catch { _ => return false }
                  fresh.gate_on()
                  ignore(fresh.tick())
                  fresh.level()
                } else {
                  (level + 1.0 / attack_samples).min(1.0)
                }
                guard env.level() == expected else { return false }
              }
            }
        }
      }
      true
    },
    max_success=1000,
  )
}
