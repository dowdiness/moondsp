// ADSR criteria for #458 stage B (fixed before comparing): a stage ends on
// its exact end level (1, sustain, 0); a counted stage takes ⌈length⌉ ticks
// from a whole start, within one tick of the production envelope; levels
// within a stage are monotone; zero-length stages pass in the same tick; a
// retrigger starts from the level it interrupts; and a normalized level
// stays within 1e-6 of the ideal line (migration.md).

///|
fn stage_time(samples : Double) -> @dsp.StageTime {
  @dsp.StageTime::from_valid(samples / RATE, rate48())
}

///|
/// The samples `StageTime` holds for `samples`, as the prototypes take them.
fn held(samples : Double) -> Double {
  samples / RATE * RATE
}

///|
fn production_adsr(
  attack : Double,
  decay : Double,
  sustain : Double,
  release : Double,
) -> @dsp.Adsr {
  @dsp.Adsr(
    attack=stage_time(attack),
    decay=stage_time(decay),
    sustain=@dsp.SustainLevel::from_valid(sustain),
    release=stage_time(release),
  )
}

///|
/// A stage length from `bits`: zero, a fraction, a few samples, or up to
/// two seconds.
fn stage_samples(bits : UInt32) -> Double {
  match bits % 4 {
    0 => 0.0
    1 => (bits / 4 % 1000).reinterpret_as_int().to_double() / 1000.0
    2 => (bits / 4 % 64).reinterpret_as_int().to_double()
    _ => (bits / 4 % 96000).reinterpret_as_int().to_double() / 1.5
  }
}

///|
fn sustain_of(bits : UInt32) -> Double {
  match bits % 5 {
    0 => 0.0
    1 => 1.0
    _ => (bits / 5 % 1001).reinterpret_as_int().to_double() / 1000.0
  }
}

///|
test "precomputing the ADSR increments leaves every level the same bits" {
  @qc.quick_check_fn((input : (UInt32, UInt32, UInt32, UInt32, Array[UInt32])) => {
    let (a, d, s, r, events) = input
    let (attack, decay, sustain, release) = (
      stage_samples(a),
      stage_samples(d),
      sustain_of(s),
      stage_samples(r),
    )
    let production = production_adsr(attack, decay, sustain, release)
    let prototype = @float_voice.AdsrDouble(
      attack=held(attack),
      decay=held(decay),
      sustain~,
      release=held(release),
    )
    let mut same = true
    for event in events {
      match event % 8 {
        0 => {
          production.gate_on()
          prototype.gate_on()
        }
        1 => {
          production.gate_off()
          prototype.gate_off()
        }
        2 => {
          let (attack, decay, sustain, release) = (
            stage_samples(event / 8),
            stage_samples(event / 3),
            sustain_of(event / 5),
            stage_samples(event / 7),
          )
          production.configure(
            attack=stage_time(attack),
            decay=stage_time(decay),
            sustain=@dsp.SustainLevel::from_valid(sustain),
            release=stage_time(release),
          )
          prototype.configure(
            attack=held(attack),
            decay=held(decay),
            sustain~,
            release=held(release),
          )
        }
        3 => {
          production.reset()
          prototype.reset()
        }
        _ =>
          for _ in 0..<(event / 8 % 3000).reinterpret_as_int() {
            same = same &&
              production.tick().reinterpret_as_uint() ==
              prototype.tick().reinterpret_as_uint() &&
              production.level().reinterpret_as_uint64() ==
              prototype.level().reinterpret_as_uint64()
          }
      }
    }
    same
  })
}

///|
/// Ticks of `tick` until `stage()` leaves `stage`, with their levels.
fn run_stage(
  stage : () -> @float_voice.Stage,
  from : @float_voice.Stage,
  tick : () -> Float,
) -> Array[Float] {
  let levels = []
  while stage() == from {
    levels.push(tick())
  }
  levels
}

///|
/// Ticks the production envelope spends before leaving `from`.
fn production_ticks(env : @dsp.Adsr, from : (@dsp.EnvStage) -> Bool) -> Int32 {
  let mut ticks = 0
  while from(env.stage()) {
    ignore(env.tick())
    ticks += 1
  }
  ticks
}

///|
fn monotone(levels : Array[Float], rising : Bool) -> Bool {
  levels
  .windows(2)
  .iter()
  .all(pair => if rising { pair[0] <= pair[1] } else { pair[0] >= pair[1] })
}

///|
test "a counted envelope ends each stage on its exact level after ⌈length⌉ ticks, within one tick of production" {
  @qc.quick_check_fn((input : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (a, d, s, r, when) = input
    let attack = 1.0 + stage_samples(a / 4 * 4 + 3)
    let decay = 1.0 + stage_samples(d / 4 * 4 + 3)
    let release = 1.0 + stage_samples(r / 4 * 4 + 3)
    let sustain = (s % 1000).reinterpret_as_int().to_double() / 1000.0
    let env = @float_voice.AdsrCount(
      attack=held(attack),
      decay=held(decay),
      sustain~,
      release=held(release),
    )
    let production = production_adsr(attack, decay, sustain, release)
    let level = Float::from_double(sustain)
    env.gate_on()
    production.gate_on()
    let attack_levels = run_stage(() => env.stage(), Attack, () => env.tick())
    let attack_production = production_ticks(production, s => s is Attack)
    let decay_levels = run_stage(() => env.stage(), Decay, () => env.tick())
    let decay_production = production_ticks(production, s => s is Decay)
    // Release partway through a sustained note.
    for _ in 0..<(when % 100).reinterpret_as_int() {
      ignore(env.tick())
      ignore(production.tick())
    }
    env.gate_off()
    production.gate_off()
    let release_levels = run_stage(() => env.stage(), Release, () => env.tick())
    let release_production = production_ticks(production, s => s is Release)
    let ceil = (samples : Double) => @math.ceil(held(samples)).to_int().max(1)
    attack_levels.length() == ceil(attack) &&
    decay_levels.length() == ceil(decay) &&
    release_levels.length() == (if sustain == 0.0 { 1 } else { ceil(release) }) &&
    (attack_levels.length() - attack_production).abs() <= 1 &&
    (decay_levels.length() - decay_production).abs() <= 1 &&
    (release_levels.length() - release_production).abs() <= 1 &&
    attack_levels.last() == Some(1.0) &&
    decay_levels.last() == Some(level) &&
    release_levels.last() == Some(0.0) &&
    monotone(attack_levels, true) &&
    monotone(decay_levels, false) &&
    monotone(release_levels, false) &&
    attack_levels.all(l => l >= 0.0 && l <= 1.0) &&
    decay_levels.all(l => l >= level && l <= 1.0) &&
    release_levels.all(l => l >= 0.0 && l <= level)
  })
}

///|
test "zero-length stages pass in the same tick, and a retrigger starts from the interrupted level" {
  let env = @float_voice.AdsrCount(
    attack=0.0,
    decay=0.0,
    sustain=0.5,
    release=4.0,
  )
  let production = production_adsr(0.0, 0.0, 0.5, 4.0)
  env.gate_on()
  production.gate_on()
  assert_eq(env.tick(), production.tick())
  assert_eq(env.stage(), Sustain)
  env.gate_off()
  production.gate_off()
  for _ in 0..<2 {
    assert_eq(env.tick(), production.tick())
  }
  // Retrigger at 0.25 with a 4-sample attack: 0.5, 0.75, 1.0, then decay.
  env.configure(attack=4.0, decay=0.0, sustain=0.5, release=4.0)
  production.configure(
    attack=stage_time(4.0),
    decay=stage_time(0.0),
    sustain=@dsp.SustainLevel::from_valid(0.5),
    release=stage_time(4.0),
  )
  env.gate_on()
  production.gate_on()
  let levels = Array::makei(4, _ => env.tick())
  let production_levels = Array::makei(4, _ => production.tick())
  assert_eq(levels, [0.5, 0.75, 1.0, 0.5])
  assert_eq(levels, production_levels)
}

///|
test "a counted envelope copies the running state and goes on at its own rate" {
  let source = @float_voice.AdsrCount(
    attack=10.0,
    decay=10.0,
    sustain=0.0,
    release=10.0,
  )
  source.gate_on()
  for _ in 0..<5 {
    ignore(source.tick())
  }
  let copy = @float_voice.AdsrCount(
    attack=20.0,
    decay=10.0,
    sustain=0.0,
    release=10.0,
  )
  copy.copy_state_from(source)
  assert_eq(copy.level(), source.level())
  // 0.5 to 1 at 1/20 per tick: ten more ticks.
  let rest = run_stage(() => copy.stage(), Attack, () => copy.tick())
  inspect(rest.length(), content="10")
  assert_eq(rest.last(), Some(1.0))
}

///|
/// STRIKE's ringing hit: a 60 s decay from 1 to 0 at 32 kHz.
const RINGING_DECAY : Double = 1920000.0

///|
test "a 60 s counted decay at 32 kHz ends after exactly 1,920,000 ticks, within 1e-6 of the line" {
  let env = @float_voice.AdsrCount(
    attack=0.0,
    decay=RINGING_DECAY,
    sustain=0.0,
    release=0.0,
  )
  env.gate_on()
  let mut ticks = 0
  let mut worst = 0.0
  while env.stage() != Sustain {
    let level = env.tick().to_double()
    ticks += 1
    worst = worst.max(
      (level - (1.0 - ticks.to_double() / RINGING_DECAY)).max(0.0) +
      ((1.0 - ticks.to_double() / RINGING_DECAY).max(0.0) - level).max(0.0),
    )
  }
  // The zero-length attack's tick is the decay's first.
  inspect(ticks, content="1920000")
  inspect(env.level(), content="0")
  assert_true(worst <= 1.0e-6)
}

///|
test "measured: an accumulating Float decay of 60 s at 32 kHz ends early or late" {
  let ticks_of = (env : @float_voice.AdsrFloat) => {
    env.gate_on()
    let mut ticks = 0
    while env.stage() != Sustain {
      ignore(env.tick())
      ticks += 1
    }
    ticks
  }
  let accumulating = @float_voice.AdsrFloat(
    attack=0.0,
    decay=RINGING_DECAY,
    sustain=0.0,
    release=0.0,
  )
  let production = @dsp.Adsr(
    attack=@dsp.StageTime::from_valid(0.0, rate32()),
    decay=@dsp.StageTime::from_valid(60.0, rate32()),
    sustain=@dsp.SustainLevel::from_valid(0.0),
    release=@dsp.StageTime::from_valid(0.0, rate32()),
  )
  production.gate_on()
  let mut production_ticks = 0
  while !(production.stage() is Sustain) {
    ignore(production.tick())
    production_ticks += 1
  }
  // The exact count is 1,920,000, as `AdsrCount` takes.
  inspect(
    production_ticks,
    content=(
      #|1920000
    ),
  )
  inspect(
    ticks_of(accumulating),
    content=(
      #|1904915
    ),
  )
}
