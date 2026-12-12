// Envelope criteria: a stage ends on its exact end level (1, sustain, 0); a
// whole stage takes its length in ticks, and `Adsr` takes the same within
// one tick; levels within a stage are monotone and stay within one stage
// step (plus 1e-6) of `Adsr`'s; zero-length stages pass in the same tick; a
// stage restarted partway starts from the interrupted level; and a
// normalized level stays within 1e-6 of the ideal line (migration.md).

///|
fn stage_time(ticks : Int32) -> @dsp.StageTime {
  @dsp.StageTime::from_valid(ticks.to_double() / RATE, rate48())
}

///|
fn production_adsr(
  attack : Int32,
  decay : Int32,
  sustain : Double,
  release : Int32,
) -> @dsp.Adsr {
  @dsp.Adsr(
    attack=stage_time(attack),
    decay=stage_time(decay),
    sustain=@dsp.SustainLevel::from_valid(sustain),
    release=stage_time(release),
  )
}

///|
/// An envelope of these lengths in ticks and this sustain level.
fn envelope(
  attack : Int32,
  decay : Int32,
  sustain : Double,
  release : Int32,
) -> @float_voice.Envelope raise @float_voice.InvalidSetting {
  @float_voice.Envelope(
    attack=@float_voice.Ticks::of_count(attack),
    decay=@float_voice.Ticks::of_count(decay),
    sustain=@float_voice.SustainLevel(sustain),
    release=@float_voice.Ticks::of_count(release),
  )
}

///|
/// The levels of the ticks taken in `stage`, in order.
fn in_stage(
  stages : Array[@float_voice.Stage],
  levels : Array[Float],
  stage : @float_voice.Stage,
) -> Array[Float] {
  let picked = []
  for i, value in levels {
    if stages[i] == stage {
      picked.push(value)
    }
  }
  picked
}

///|
fn monotone(levels : Array[Float], rising : Bool) -> Bool {
  levels
  .windows(2)
  .iter()
  .all(pair => if rising { pair[0] <= pair[1] } else { pair[0] >= pair[1] })
}

///|
test "each whole stage takes its length and ends on its exact level, within one tick and one step of Adsr" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (a, d, s, r, h) = input
    let attack = (a % 4800 + 1).reinterpret_as_int()
    let decay = (d % 4800 + 1).reinterpret_as_int()
    let release = (r % 4800 + 1).reinterpret_as_int()
    let sustain = (s % 1000).reinterpret_as_int().to_double() / 1000.0
    let hold = 2 + (h % 100).reinterpret_as_int()
    let level = Float::from_double(sustain)
    let env = envelope(attack, decay, sustain, release)
    let production = production_adsr(attack, decay, sustain, release)
    let stages = []
    let levels = []
    let production_stages = []
    let gaps = []
    let step = () => {
      stages.push(env.stage())
      production_stages.push(production.stage())
      let value = env.tick()
      levels.push(value)
      gaps.push((value.to_double() - production.tick().to_double()).abs())
    }
    env.gate_on()
    production.gate_on()
    for _ in 0..<(attack + decay + hold) {
      step()
    }
    env.gate_off()
    production.gate_off()
    for _ in 0..<(release + 2) {
      step()
    }
    let attack_levels = in_stage(stages, levels, Attack)
    let decay_levels = in_stage(stages, levels, Decay)
    let release_levels = in_stage(stages, levels, Release)
    let production_ticks = (stage : (@dsp.EnvStage) -> Bool) => {
      production_stages.filter(stage).length()
    }
    let largest_step = (1.0 / attack.to_double())
      .max((1.0 - sustain) / decay.to_double())
      .max(sustain / release.to_double())
    attack_levels.length() == attack &&
    decay_levels.length() == decay &&
    release_levels.length() == (if sustain == 0.0 { 0 } else { release }) &&
    (production_ticks(s => s is Attack) - attack).abs() <= 1 &&
    (production_ticks(s => s is Decay) - decay).abs() <= 1 &&
    (production_ticks(s => s is Release) - release_levels.length()).abs() <= 1 &&
    attack_levels.last() == Some(1.0) &&
    decay_levels.last() == Some(level) &&
    (sustain == 0.0 || release_levels.last() == Some(0.0)) &&
    monotone(attack_levels, true) &&
    monotone(decay_levels, false) &&
    monotone(release_levels, false) &&
    gaps.all(gap => gap <= largest_step + 1.0e-6)
  })
}

///|
test "with lengths Adsr reaches exactly, every level is within 1e-6 of Adsr's" {
  let env = envelope(128, 1024, 0.25, 512)
  let production = production_adsr(128, 1024, 0.25, 512)
  env.gate_on()
  production.gate_on()
  let mut worst = 0.0
  for i in 0..<3000 {
    if i == 2000 {
      env.gate_off()
      production.gate_off()
    }
    worst = worst.max(
      (env.tick().to_double() - production.tick().to_double()).abs(),
    )
  }
  assert_true(worst <= 1.0e-6)
}

///|
test "zero-length stages pass in the same tick" {
  let env = envelope(0, 0, 0.5, 4)
  let production = production_adsr(0, 0, 0.5, 4)
  env.gate_on()
  production.gate_on()
  assert_eq(env.tick(), production.tick())
  assert_eq(env.stage(), Sustain)
  env.gate_off()
  production.gate_off()
  let levels = Array::makei(5, _ => env.tick())
  assert_eq(levels, Array::makei(5, _ => production.tick()))
  assert_eq(levels, [0.375, 0.25, 0.125, 0.0, 0.0])
  assert_eq(env.stage(), Idle)
}

///|
test "after an attack, a zero-length decay passes in the same tick, as on a gate; Adsr waits one tick" {
  let env = envelope(4, 0, 0.5, 4)
  let production = production_adsr(4, 0, 0.5, 4)
  env.gate_on()
  production.gate_on()
  for _ in 0..<4 {
    assert_eq(env.tick(), production.tick())
  }
  // The attack's last tick played 1 and the envelope is already at the
  // sustain level: that is what it reports, releases from and copies.
  assert_eq(env.stage(), Sustain)
  assert_eq(env.level(), 0.5)
  // `Adsr` still reports 1 in its decay for one more tick, and releases from
  // it.
  assert_true(production.stage() is Decay)
  env.gate_off()
  assert_eq(Array::makei(5, _ => env.tick()), [0.375, 0.25, 0.125, 0.0, 0.0])
}

///|
test "a retrigger starts from the interrupted level, takes the attack's share of its length, within one step of Adsr, and ends on 1" {
  let env = envelope(4, 0, 0.5, 4)
  let production = production_adsr(4, 0, 0.5, 4)
  env.gate_on()
  production.gate_on()
  assert_eq(env.tick(), production.tick())
  env.gate_off()
  production.gate_off()
  for _ in 0..<2 {
    assert_eq(env.tick(), production.tick())
  }
  inspect(env.level(), content="0.125")
  env.gate_on()
  production.gate_on()
  // From 0.125, 7/8 of the attack is left: ⌈3.5⌉ = 4 ticks of 0.875 / 4.
  // Adsr adds 1/4 from 0.125 instead: 0.375, 0.625, 0.875, then 1.
  let levels = Array::makei(5, _ => env.tick())
  let production_levels = Array::makei(5, _ => production.tick())
  assert_eq(levels, [0.34375, 0.5625, 0.78125, 1.0, 0.5])
  assert_true(
    levels.zip(production_levels).all(pair => (pair.0 - pair.1).abs() <= 0.25),
  )
}

///|
test "an envelope copies the running state and goes on at its own rate" {
  let source = envelope(10, 10, 0.0, 10)
  source.gate_on()
  for _ in 0..<5 {
    ignore(source.tick())
  }
  let copy = envelope(20, 10, 0.0, 10)
  copy.copy_state_from(source)
  assert_eq(copy.level(), source.level())
  // 0.5 to 1 at 1/20 a tick: ten more ticks.
  let rest = []
  while copy.stage() == Attack {
    rest.push(copy.tick())
  }
  assert_eq(rest.length(), 10)
  assert_eq(rest.last(), Some(1.0))
}

///|
test "changing the sustain level while sustaining moves to it at once, as Adsr does" {
  let env = envelope(0, 0, 0.5, 4)
  env.gate_on()
  ignore(env.tick())
  env.configure(
    attack=@float_voice.Ticks::of_count(0),
    decay=@float_voice.Ticks::of_count(0),
    sustain=@float_voice.SustainLevel(0.75),
    release=@float_voice.Ticks::of_count(4),
  )
  assert_eq(env.tick(), 0.75)
}

///|
/// STRIKE's ringing hit: a 60 s decay from 1 to 0 at 32 kHz.
const RINGING_DECAY : Int32 = 1920000

///|
test "a 60 s decay at 32 kHz ends after exactly 1,920,000 ticks on 0, within 1e-6 of the line" {
  let env = envelope(0, RINGING_DECAY, 0.0, 0)
  env.gate_on()
  let mut ticks = 0
  let mut worst = 0.0
  while env.stage() != Sustain {
    let level = env.tick().to_double()
    ticks += 1
    let ideal = 1.0 - ticks.to_double() / RINGING_DECAY.to_double()
    worst = worst.max((level - ideal).abs())
  }
  assert_eq(ticks, RINGING_DECAY)
  assert_eq(env.level(), 0.0)
  assert_true(worst <= 1.0e-6)
}

///|
test "a retrigger starts from the level it was played at, so a release at once starts from it" {
  let env = envelope(4, 0, 0.5, 4)
  env.gate_on()
  ignore(env.tick())
  env.gate_off()
  for _ in 0..<2 {
    ignore(env.tick())
  }
  assert_eq(env.level(), 0.125)
  env.gate_on()
  // The attack's line starts at the level just played.
  assert_eq(env.level(), 0.125)
  env.gate_off()
  assert_true(env.stage() == Release)
  let first = env.tick()
  assert_true(first > 0.0 && first < 0.125)
}

///|
test "a copy into another attack length starts from the copied level" {
  let source = envelope(10, 10, 0.0, 10)
  source.gate_on()
  for _ in 0..<5 {
    ignore(source.tick())
  }
  let copy = envelope(15, 10, 0.0, 10)
  copy.copy_state_from(source)
  assert_eq(copy.level(), 0.5)
  copy.gate_off()
  let first = copy.tick()
  assert_true(first < 0.5 && first > 0.4)
}

///|
test "a gate off while idle leaves the envelope idle at 0" {
  let env = envelope(4, 4, 0.5, 4)
  env.gate_off()
  assert_true(env.stage() is Idle)
  assert_eq(env.tick(), 0.0)
}

///|
test "a gate off while sustaining at 0 is idle at once; Adsr reports a release for one tick" {
  let env = envelope(0, 0, 0.0, 4)
  let production = production_adsr(0, 0, 0.0, 4)
  env.gate_on()
  production.gate_on()
  assert_eq(env.tick(), production.tick())
  assert_eq(env.stage(), Sustain)
  env.gate_off()
  production.gate_off()
  assert_eq(env.stage(), Idle)
  assert_true(production.stage() is Release)
  assert_eq(env.tick(), production.tick())
}

///|
/// An envelope with a release of 4 ticks from 0.5, two ticks in: at 0.25.
fn halfway_released() -> @float_voice.Envelope raise @float_voice.InvalidSetting {
  let env = envelope(0, 0, 0.5, 4)
  env.gate_on()
  ignore(env.tick())
  env.gate_off()
  for _ in 0..<2 {
    ignore(env.tick())
  }
  env
}

///|
test "a gate off during the release starts the whole release again from the present level, as Adsr does" {
  let env = halfway_released()
  let production = production_adsr(0, 0, 0.5, 4)
  production.gate_on()
  ignore(production.tick())
  production.gate_off()
  for _ in 0..<2 {
    ignore(production.tick())
  }
  env.gate_off()
  production.gate_off()
  let levels = Array::makei(5, _ => env.tick())
  assert_eq(levels, [0.1875, 0.125, 0.0625, 0.0, 0.0])
  assert_eq(levels, Array::makei(5, _ => production.tick()))
}

///|
test "a release reconfigured or copied partway goes on from the present level at the new length's rate" {
  // Half of the release from 0.5 is left: ⌈0.5 · 8⌉ = 4 ticks of 0.0625,
  // `Adsr`'s rate of 0.5 / 8.
  let expected : Array[Float] = [0.1875, 0.125, 0.0625, 0.0, 0.0]
  let env = halfway_released()
  env.configure(
    attack=@float_voice.Ticks::of_count(0),
    decay=@float_voice.Ticks::of_count(0),
    sustain=@float_voice.SustainLevel(0.5),
    release=@float_voice.Ticks::of_count(8),
  )
  assert_eq(Array::makei(5, _ => env.tick()), expected)
  let copy = envelope(0, 0, 0.5, 8)
  copy.copy_state_from(halfway_released())
  assert_eq(copy.stage(), Release)
  assert_eq(Array::makei(5, _ => copy.tick()), expected)
}

///|
test "a sustain level outside [0, 1] is refused as out of range, NaN or an infinity as not finite" {
  let sustain = (level : Double) => {
    refusal(() => ignore(@float_voice.SustainLevel(level)))
  }
  assert_eq(sustain(-0.1), Some(OutOfRange))
  assert_eq(sustain(1.5), Some(OutOfRange))
  assert_eq(sustain(@double.not_a_number), Some(NotFinite))
  assert_eq(sustain(@double.infinity), Some(NotFinite))
  assert_eq(sustain(@double.neg_infinity), Some(NotFinite))
  assert_eq(sustain(0.0), None)
  assert_eq(sustain(1.0), None)
}

///|
test "a sustain level raised to 1 during the decay is reached at once, as one just below it is, also by a copy" {
  for sustain in [0.999, 1.0] {
    let env = envelope(4, 8, 0.5, 4)
    env.gate_on()
    // Four attack ticks and two of the decay: at 0.875.
    for _ in 0..<6 {
      ignore(env.tick())
    }
    env.configure(
      attack=@float_voice.Ticks::of_count(4),
      decay=@float_voice.Ticks::of_count(8),
      sustain=@float_voice.SustainLevel(sustain),
      release=@float_voice.Ticks::of_count(4),
    )
    assert_eq(env.stage(), Sustain)
    assert_eq(env.tick(), Float::from_double(sustain))
  }
  let source = envelope(4, 8, 0.5, 4)
  source.gate_on()
  for _ in 0..<6 {
    ignore(source.tick())
  }
  let copy = envelope(4, 8, 1.0, 4)
  copy.copy_state_from(source)
  assert_eq(copy.stage(), Sustain)
  assert_eq(copy.tick(), 1.0)
}

///|
test "a release of 24,000,000 ticks reconfigured after a tick goes on, though its first value rounds past its start" {
  // Beyond about 2²⁴ ticks the line's first values can round past where the
  // stage started, so the share left is just above 1; the stage still runs.
  let env = envelope(0, 0, 0.227, 24000000)
  env.gate_on()
  ignore(env.tick())
  env.gate_off()
  ignore(env.tick())
  env.configure(
    attack=@float_voice.Ticks::of_count(0),
    decay=@float_voice.Ticks::of_count(0),
    sustain=@float_voice.SustainLevel(0.227),
    release=@float_voice.Ticks::of_count(24000000),
  )
  assert_eq(env.stage(), Release)
}
