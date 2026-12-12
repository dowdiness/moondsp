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
/// Ticks `env` takes until it leaves its present stage.
fn ticks_left(env : @float_voice.Envelope) -> Int32 {
  let stage = env.stage()
  let mut ticks = 0
  while env.stage() == stage {
    ignore(env.tick())
    ticks += 1
  }
  ticks
}

///|
/// `bits` as k in 1 to 2ⁿ − 1 for a stage of 2ⁿ ticks, n from 1 to 10: k
/// ticks into it a level is exactly k/2ⁿ from its start, and every product
/// of the share left with a length up to 5000 is exact in binary32.
fn dyadic_point(bits : UInt32) -> (Int32, Int32) {
  let whole = 1 << (mix(bits, 1) % 10 + 1).reinterpret_as_int()
  let k = (mix(bits, 2) % (whole - 1).reinterpret_as_uint() + 1).reinterpret_as_int()
  (whole, k)
}

///|
test "a stage changed partway, by a new length or a copy, takes the share left of its new length rounded up, counted in integers" {
  // An attack, decay or release of 2ⁿ ticks, k ticks in, has (2ⁿ − k)/2ⁿ of
  // its span left; at a new length L it takes ⌈(2ⁿ − k)·L / 2ⁿ⌉ ticks.
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let (whole, k) = dyadic_point(input.0)
    let length = timed_length(input.1)
    let kind = input.2 % 3
    // The stage runs over `whole` ticks; the others take none, or one.
    let lengths = (stage_length : Int32) => {
      match kind {
        0 => (stage_length, 1, 0.0, 1)
        1 => (0, stage_length, 0.0, 1)
        _ => (0, 0, 1.0, stage_length)
      }
    }
    let (a, d, s, r) = lengths(whole)
    let env = envelope(a, d, s, r)
    env.gate_on()
    if kind == 2 {
      env.gate_off()
    }
    let stage = env.stage()
    for _ in 0..<k {
      ignore(env.tick())
    }
    let (a, d, s, r) = lengths(length)
    let changed = if input.2 / 3 % 2 == 0 {
      env.configure(
        attack=@float_voice.Ticks::of_count(a),
        decay=@float_voice.Ticks::of_count(d),
        sustain=@float_voice.SustainLevel(s),
        release=@float_voice.Ticks::of_count(r),
      )
      env
    } else {
      let copy = envelope(a, d, s, r)
      copy.copy_state_from(env)
      copy
    }
    let expected = ((whole - k) * length + whole - 1) / whole
    (changed.stage() == stage && ticks_left(changed) == expected)
    |> @qc.classify(stage is Attack, "attack")
    |> @qc.classify(stage is Decay, "decay")
    |> @qc.classify(stage is Release, "release")
    |> @qc.classify(input.2 / 3 % 2 != 0, "copied")
    |> @qc.classify((whole - k) * length % whole != 0, "a fraction rounded up")
  })
}

///|
/// The settings an envelope was given, kept beside it to state what it
/// should do.
priv struct Settings {
  attack : Int32
  decay : Int32
  sustain : Double
  release : Int32
}

///|
/// Settings drawn from `seed`, with lengths from `length`.
fn settings_of(seed : UInt32, length : (UInt32) -> Int32) -> Settings {
  {
    attack: length(mix(seed, 1)),
    decay: length(mix(seed, 2)),
    sustain: unit_level(mix(seed, 3)),
    release: length(mix(seed, 4)),
  }
}

///|
fn Settings::make(
  self : Settings,
) -> @float_voice.Envelope raise @float_voice.InvalidSetting {
  envelope(self.attack, self.decay, self.sustain, self.release)
}

///|
fn Settings::apply(
  self : Settings,
  env : @float_voice.Envelope,
) -> Unit raise @float_voice.InvalidSetting {
  env.configure(
    attack=@float_voice.Ticks::of_count(self.attack),
    decay=@float_voice.Ticks::of_count(self.decay),
    sustain=@float_voice.SustainLevel(self.sustain),
    release=@float_voice.Ticks::of_count(self.release),
  )
}

///|
/// The length of a moving stage; 0 for a resting one.
fn Settings::length(self : Settings, stage : @float_voice.Stage) -> Int32 {
  match stage {
    Attack => self.attack
    Decay => self.decay
    Release => self.release
    Sustain | Idle => 0
  }
}

///|
/// The level a stage ends on, or rests at.
fn Settings::end(self : Settings, stage : @float_voice.Stage) -> Float {
  match stage {
    Attack => 1.0
    Decay | Sustain => Float::from_double(self.sustain)
    Release | Idle => 0.0
  }
}

///|
fn moving(stage : @float_voice.Stage) -> Bool {
  stage is (Attack | Decay | Release)
}

///|
/// What holds of an envelope at any moment: its level is in [0, 1], idle is
/// 0, sustain is the sustain level, and a moving stage has a length.
fn consistent(env : @float_voice.Envelope, settings : Settings) -> Bool {
  let level = env.level()
  let stage = env.stage()
  level >= 0.0 &&
  level <= 1.0 &&
  (!(stage is (Idle | Sustain)) || level == settings.end(stage)) &&
  (!moving(stage) || settings.length(stage) > 0)
}

///|
/// What holds of one tick taken in `stage` from `level`: it plays a value
/// that moves toward the stage's end without passing it, holds at rest, on
/// a stage's last tick is the stage's end, and becomes the level, unless the
/// envelope passed on to rest (an attack's last 1 before an instant decay).
fn tick_follows(
  env : @float_voice.Envelope,
  settings : Settings,
  stage : @float_voice.Stage,
  level : Float,
  value : Float,
) -> Bool {
  let end = settings.end(stage)
  let toward = match stage {
    Attack => value >= level && value <= end
    Decay | Release => value <= level && value >= end
    Sustain | Idle => value == level
  }
  let now = env.stage()
  toward &&
  (env.level() == value || (now != stage && !moving(now))) &&
  (now == stage || !moving(stage) || value == end)
}

///|
test "through any gates, parameter changes, copies, resets and ticks, an envelope's levels stay consistent, each stage moves toward its end within its length, and an operation that enters a stage starts it from the present level" {
  @qc.quick_check_fn_error(
    (input : (UInt32, UInt32, Array[(UInt32, UInt32)])) => {
      let settings = [
        settings_of(input.0, short_length),
        settings_of(input.1, short_length),
      ]
      let envs = [settings[0].make(), settings[1].make()]
      // Ticks taken in the present stage since it started or was changed.
      let taken = [0, 0]
      let mut ok = true
      let mut retriggered = false
      let mut reconfigured = false
      let mut to_full_sustain = false
      let mut copied = false
      let mut ended = false
      for op in input.2 {
        let (kind, bits) = op
        let i = (bits % 2).reinterpret_as_int()
        let env = envs[i]
        let before = env.level()
        let entered = match kind % 7 {
          0 => {
            retriggered = retriggered || moving(env.stage())
            env.gate_on()
            Some(@float_voice.Stage::Attack)
          }
          1 => {
            env.gate_off()
            Some(@float_voice.Stage::Release)
          }
          2 => {
            let stage = env.stage()
            settings[i] = settings_of(bits, short_length)
            reconfigured = reconfigured || moving(stage)
            to_full_sustain = to_full_sustain ||
              (stage is Decay && settings[i].sustain == 1.0)
            settings[i].apply(env)
            Some(stage)
          }
          3 => {
            copied = copied || moving(envs[1 - i].stage())
            env.copy_state_from(envs[1 - i])
            None
          }
          4 => {
            env.reset()
            None
          }
          _ => None
        }
        taken[i] = 0
        let stage = env.stage()
        // A stage entered and still running starts from the present level and
        // has something to cover; one with nothing to cover takes no tick. (A
        // line of a tiny span may reach its end before its last tick, so this
        // holds after an operation, not between ticks.)
        let operated = kind % 7 < 4
        ok = ok &&
          consistent(env, settings[i]) &&
          (!operated || !moving(stage) || env.level() != settings[i].end(stage)) &&
          (entered != Some(stage) || !moving(stage) || env.level() == before)
        if kind % 7 >= 5 {
          let count = if bits % 8 == 0 { bits / 8 % 5100 } else { bits % 40 }
          for _ in 0U..<count {
            for j in 0..<2 {
              let stage = envs[j].stage()
              let level = envs[j].level()
              let value = envs[j].tick()
              let now = envs[j].stage()
              ended = ended || (moving(stage) && now != stage)
              taken[j] = if moving(now) && now == stage {
                taken[j] + 1
              } else {
                0
              }
              ok = ok &&
                tick_follows(envs[j], settings[j], stage, level, value) &&
                consistent(envs[j], settings[j]) &&
                (!moving(now) || taken[j] < settings[j].length(now))
            }
          }
        }
      }
      ok
      |> @qc.classify(retriggered, "gate on while moving")
      |> @qc.classify(reconfigured, "reconfigured while moving")
      |> @qc.classify(to_full_sustain, "sustain raised to 1 during a decay")
      |> @qc.classify(copied, "copied from a moving envelope")
      |> @qc.classify(ended, "a stage ended on a tick")
    },
    max_success=500,
  )
}

///|
test "reconfigured with the settings it has, or copied into an envelope with them, an envelope keeps its level and its stage, unless that stage has nothing left to cover, also on lines of up to 2^30 ticks" {
  @qc.quick_check_fn_error(
    (input : (UInt32, Array[(UInt32, UInt32)])) => {
      let settings = settings_of(input.0, any_length)
      let env = settings.make()
      let copy = settings.make()
      let mut ok = true
      let mut long_line = false
      let mut finished_early = false
      for op in input.1 {
        let (kind, bits) = op
        match kind % 4 {
          0 => env.gate_on()
          1 => env.gate_off()
          _ =>
            for _ in 0U..<(bits % 20) {
              ignore(env.tick())
            }
        }
        let stage = env.stage()
        let level = env.level()
        // A line of a tiny span can reach its end before its last tick.
        let done = moving(stage) && level == settings.end(stage)
        long_line = long_line ||
          (moving(stage) && settings.length(stage) >= 16777216)
        finished_early = finished_early || done
        copy.copy_state_from(env)
        settings.apply(env)
        ok = ok &&
          (env.stage() == stage || done) &&
          env.level() == level &&
          (copy.stage() == stage || done) &&
          copy.level() == level
      }
      ok
      |> @qc.classify(long_line, "on a line of 2^24 ticks or more")
      |> @qc.classify(finished_early, "at its end before its last tick")
    },
    max_success=400,
  )
}

///|
/// Lengths of 1 to 5000 ticks, for comparing with `Adsr`, which spends a
/// tick at 1 where an instant decay takes none.
fn timed_length(bits : UInt32) -> Int32 {
  match short_length(bits) {
    0 => 1
    length => length
  }
}

///|
fn Settings::configure_adsr(self : Settings, adsr : @dsp.Adsr) -> Unit {
  adsr.configure(
    attack=stage_time(self.attack),
    decay=stage_time(self.decay),
    sustain=@dsp.SustainLevel::from_valid(self.sustain),
    release=stage_time(self.release),
  )
}

///|
/// `Adsr`'s stage as the envelope's.
fn same_stage(stage : @dsp.EnvStage) -> @float_voice.Stage {
  match stage {
    Idle => Idle
    Attack => Attack
    Decay => Decay
    Sustain => Sustain
    Release => Release
  }
}

///|
test "a stage reconfigured or copied partway reaches its end in Adsr's count of ticks at the new length, within two and the gap they already had: it keeps Adsr's rate" {
  // `Adsr` goes on at its new length's rate from wherever it is, so the
  // ticks each takes to the end compare rates. The envelope takes whole
  // ticks (one), the two may differ by a step of the old length before the
  // change (one), and that gap costs as many ticks as it takes at the new
  // rate: a lot when the new rate is much slower, or when a decay toward
  // 1 − 2⁻²⁴ is too fine for binary32 and holds at 1.
  @qc.quick_check_fn_error(
    (input : (UInt32, UInt32, UInt32, UInt32)) => {
      let first = settings_of(input.0, timed_length)
      let second = settings_of(input.1, timed_length)
      let env = first.make()
      let adsr = production_adsr(
        first.attack,
        first.decay,
        first.sustain,
        first.release,
      )
      let both = (n : UInt32, act : () -> Unit) => {
        act()
        for _ in 0U..<n {
          ignore(env.tick())
          ignore(adsr.tick())
        }
      }
      // Mostly into the attack or decay, then often into the release.
      let span = (first.attack + first.decay).reinterpret_as_uint()
      both(input.2 % span, () => {
        env.gate_on()
        adsr.gate_on()
      })
      if input.3 % 2 == 0 {
        both(input.3 / 4 % first.release.reinterpret_as_uint(), () => {
          env.gate_off()
          adsr.gate_off()
        })
      }
      let gap = (env.level().to_double() - adsr.level()).abs()
      let (changed, reference) = if input.3 / 2 % 2 == 0 {
        second.apply(env)
        second.configure_adsr(adsr)
        (env, adsr)
      } else {
        let copy = second.make()
        let reference = production_adsr(
          second.attack,
          second.decay,
          second.sustain,
          second.release,
        )
        copy.copy_state_from(env)
        reference.copy_state_from(adsr)
        (copy, reference)
      }
      let stage = changed.stage()
      // Only where both are in the same moving stage after the change.
      guard moving(stage) && same_stage(reference.stage()) == stage else {
        true |> @qc.classify(true, "not compared: not in one moving stage")
      }
      let mut ticks = 0
      let mut last = changed.level()
      while changed.stage() == stage {
        last = changed.tick()
        ticks += 1
      }
      let start = reference.level()
      ignore(reference.tick())
      let rate = (reference.level() - start).abs()
      let mut reference_ticks = 1
      while same_stage(reference.stage()) == stage && reference_ticks < 20000 {
        ignore(reference.tick())
        reference_ticks += 1
      }
      let allowed = 2 +
        (if rate > 0.0 { (gap / rate).ceil().to_int() } else { 0 })
      (last == second.end(stage) && (ticks - reference_ticks).abs() <= allowed)
      |> @qc.classify(stage is Attack, "attack")
      |> @qc.classify(stage is Decay, "decay")
      |> @qc.classify(stage is Release, "release")
      |> @qc.classify(input.3 / 2 % 2 != 0, "copied")
    },
    max_success=300,
  )
}

///|
test "a gate off releases over the whole release length from any level above 0, at once from 0, and ends on 0" {
  @qc.quick_check_fn_error((input : (UInt32, Array[UInt32])) => {
    let settings = settings_of(input.0, short_length)
    let env = settings.make()
    env.gate_on()
    for bits in input.1 {
      if bits % 3 == 0 {
        env.gate_off()
      } else if bits % 3 == 1 {
        env.gate_on()
      }
      for _ in 0U..<(bits % 50) {
        ignore(env.tick())
      }
    }
    let from = env.level()
    env.gate_off()
    let mut ticks = 0
    let mut last = from
    while env.stage() == Release {
      last = env.tick()
      ticks += 1
    }
    (env.stage() == Idle &&
    env.level() == 0.0 &&
    (ticks == 0 || last == 0.0) &&
    ticks == (if from > 0.0 { settings.release } else { 0 }))
    |> @qc.classify(from > 0.0, "released from above 0")
  })
}
