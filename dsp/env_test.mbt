// Adsr's contract (ADR-0044 decision 4): a whole stage takes its length in
// samples and ends on its exact level (1, sustain, 0); levels within a stage
// are monotone and move toward its end; a stage with nothing to cover takes
// no sample; a stage started or changed partway starts from the present
// level and takes the share left of its length, rounded up.

///|
/// `count` samples: at 1 Hz a second is one sample.
fn samples(count : Int32) -> @dsp.StageTime raise {
  @dsp.StageTime(count.to_double(), @dsp.SampleRate(1.0))
}

///|
/// An envelope with stage lengths in samples.
fn envelope(
  attack : Int32,
  decay : Int32,
  sustain : Double,
  release : Int32,
) -> @dsp.Adsr raise {
  @dsp.Adsr(
    attack=samples(attack),
    decay=samples(decay),
    sustain=@dsp.SustainLevel(sustain),
    release=samples(release),
  )
}

///|
/// Bits for the `salt`-th independent choice drawn from `seed`, so one
/// generated number can describe a whole setting (a 32-bit integer hash).
fn mix(seed : UInt32, salt : UInt32) -> UInt32 {
  let mut x = seed ^ (salt * 0x9E3779B9U)
  x = (x ^ (x >> 16)) * 0x85EBCA6BU
  x = (x ^ (x >> 13)) * 0xC2B2AE35U
  x ^ (x >> 16)
}

///|
/// A stage length in samples from `bits`: none, 1 to 8, up to 300 or up to
/// 5000.
fn short_length(bits : UInt32) -> Int32 {
  match bits % 4 {
    0 => 0
    1 => (bits / 4 % 8 + 1).reinterpret_as_int()
    2 => (bits / 4 % 300 + 1).reinterpret_as_int()
    _ => (bits / 4 % 5000 + 1).reinterpret_as_int()
  }
}

///|
/// A length from `bits` that is a quarter of the time from 2²² to 2³⁰
/// samples, past the range where a line provably stays between its ends.
fn any_length(bits : UInt32) -> Int32 {
  if bits % 4 == 3 {
    (4194304U + bits / 4 % 1069547521U).reinterpret_as_int()
  } else {
    short_length(bits / 4)
  }
}

///|
/// A level in [0, 1] from `bits`, often an edge: 0, 1, 1 − 2⁻²⁴ or 2⁻²⁴.
fn unit_level(bits : UInt32) -> Double {
  match bits % 8 {
    0 => 0.0
    1 => 1.0
    2 => 1.0 - 5.9604644775390625e-8
    3 => 5.9604644775390625e-8
    _ => (bits / 8 % 1001).reinterpret_as_int().to_double() / 1000.0
  }
}

///|
/// The levels of the ticks taken in a stage that `stage` picks, in order.
fn in_stage(
  stages : Array[@dsp.EnvStage],
  levels : Array[Float],
  stage : (@dsp.EnvStage) -> Bool,
) -> Array[Float] {
  let picked = []
  for i, value in levels {
    if stage(stages[i]) {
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
test "each whole stage takes its length in samples and ends on its exact level" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (a, d, s, r, h) = input
    let attack = (a % 4800 + 1).reinterpret_as_int()
    let decay = (d % 4800 + 1).reinterpret_as_int()
    let release = (r % 4800 + 1).reinterpret_as_int()
    let sustain = (s % 1000).reinterpret_as_int().to_double() / 1000.0
    let hold = 2 + (h % 100).reinterpret_as_int()
    let env = envelope(attack, decay, sustain, release)
    let stages = []
    let levels = []
    let step = () => {
      stages.push(env.stage())
      levels.push(env.tick())
    }
    env.gate_on()
    for _ in 0..<(attack + decay + hold) {
      step()
    }
    env.gate_off()
    for _ in 0..<(release + 2) {
      step()
    }
    let attack_levels = in_stage(stages, levels, s => s is Attack)
    let decay_levels = in_stage(stages, levels, s => s is Decay)
    let release_levels = in_stage(stages, levels, s => s is Release)
    attack_levels.length() == attack &&
    decay_levels.length() == decay &&
    release_levels.length() == (if sustain == 0.0 { 0 } else { release }) &&
    attack_levels.last() == Some(1.0) &&
    decay_levels.last() == Some(Float::from_double(sustain)) &&
    (sustain == 0.0 || release_levels.last() == Some(0.0)) &&
    monotone(attack_levels, true) &&
    monotone(decay_levels, false) &&
    monotone(release_levels, false)
  })
}

///|
test "after an attack, a zero-length decay passes in the same sample, and a release falls from the sustain level" {
  let env = envelope(4, 0, 0.5, 4)
  env.gate_on()
  assert_eq(Array::makei(4, _ => env.tick()), [0.25, 0.5, 0.75, 1.0])
  // The attack's last sample played 1 and the envelope is already at the
  // sustain level: that is what it reports, releases from and copies.
  assert_true(env.stage() is Sustain)
  assert_eq(env.level(), 0.5)
  env.gate_off()
  assert_eq(Array::makei(5, _ => env.tick()), [0.375, 0.25, 0.125, 0.0, 0.0])
  assert_true(env.stage() is Idle)
}

///|
test "a gate-on starts from the interrupted level and takes the attack's share of its length" {
  let env = envelope(4, 0, 0.5, 4)
  env.gate_on()
  assert_eq(env.tick(), 0.25)
  env.gate_off()
  assert_eq(Array::makei(2, _ => env.tick()), [0.1875, 0.125])
  env.gate_on()
  // From 0.125, 7/8 of the attack is left: ⌈3.5⌉ = 4 samples of 0.875 / 4.
  assert_eq(Array::makei(5, _ => env.tick()), [
    0.34375, 0.5625, 0.78125, 1.0, 0.5,
  ])
}

///|
test "a 60 s decay at 32 kHz ends after exactly 1,920,000 samples on 0, within 1e-6 of the line" {
  let ticks_in_decay = 1920000
  let env = @dsp.Adsr(
    attack=samples(0),
    decay=@dsp.StageTime(60.0, @dsp.SampleRate(32000.0)),
    sustain=@dsp.SustainLevel(0.0),
    release=samples(0),
  )
  env.gate_on()
  let mut ticks = 0
  let mut worst = 0.0
  while !(env.stage() is Sustain) {
    let level = env.tick().to_double()
    ticks += 1
    let ideal = 1.0 - ticks.to_double() / ticks_in_decay.to_double()
    worst = worst.max((level - ideal).abs())
  }
  assert_eq(ticks, ticks_in_decay)
  assert_eq(env.level(), 0.0)
  assert_true(worst <= 1.0e-6)
}

///|
/// Samples `env` takes until it leaves its present stage.
fn ticks_left(env : @dsp.Adsr) -> Int32 {
  let stage = env.stage()
  let mut ticks = 0
  while env.stage() == stage {
    ignore(env.tick())
    ticks += 1
  }
  ticks
}

///|
/// `bits` as k in 1 to 2ⁿ − 1 for a stage of 2ⁿ samples, n from 1 to 10: k
/// samples into it a level is exactly k/2ⁿ from its start, and every product
/// of the share left with a length up to 5000 is exact in binary32.
fn dyadic_point(bits : UInt32) -> (Int32, Int32) {
  let whole = 1 << (mix(bits, 1) % 10 + 1).reinterpret_as_int()
  let k = (mix(bits, 2) % (whole - 1).reinterpret_as_uint() + 1).reinterpret_as_int()
  (whole, k)
}

///|
/// Lengths of 1 to 5000 samples.
fn timed_length(bits : UInt32) -> Int32 {
  match short_length(bits) {
    0 => 1
    length => length
  }
}

///|
test "a stage changed partway, by a new length or a copy, takes the share left of its new length rounded up, counted in integers" {
  // An attack, decay or release of 2ⁿ samples, k samples in, has (2ⁿ − k)/2ⁿ
  // of its span left; at a new length L it takes ⌈(2ⁿ − k)·L / 2ⁿ⌉ samples.
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let (whole, k) = dyadic_point(input.0)
    let length = timed_length(input.1)
    let kind = input.2 % 3
    // A dyadic sustain level keeps every level k samples in exact: a decay
    // falls to 0, 1/4, 1/2 or 3/4, a release starts from 1/4 to 1.
    let quarters = (mix(input.2, 5) % 4).reinterpret_as_int().to_double()
    // The stage runs over `whole` samples; the others take none, or one.
    let lengths = (stage_length : Int32) => {
      match kind {
        0 => (stage_length, 1, 0.0, 1)
        1 => (0, stage_length, quarters / 4.0, 1)
        _ => (0, 0, (quarters + 1.0) / 4.0, stage_length)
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
        attack=samples(a),
        decay=samples(d),
        sustain=@dsp.SustainLevel(s),
        release=samples(r),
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
fn Settings::make(self : Settings) -> @dsp.Adsr raise {
  envelope(self.attack, self.decay, self.sustain, self.release)
}

///|
fn Settings::apply(self : Settings, env : @dsp.Adsr) -> Unit raise {
  env.configure(
    attack=samples(self.attack),
    decay=samples(self.decay),
    sustain=@dsp.SustainLevel(self.sustain),
    release=samples(self.release),
  )
}

///|
/// The length of a moving stage; 0 for a resting one.
fn Settings::length(self : Settings, stage : @dsp.EnvStage) -> Int32 {
  match stage {
    Attack => self.attack
    Decay => self.decay
    Release => self.release
    Sustain | Idle => 0
  }
}

///|
/// The level a stage ends on, or rests at.
fn Settings::end(self : Settings, stage : @dsp.EnvStage) -> Float {
  match stage {
    Attack => 1.0
    Decay | Sustain => Float::from_double(self.sustain)
    Release | Idle => 0.0
  }
}

///|
fn moving(stage : @dsp.EnvStage) -> Bool {
  stage is (Attack | Decay | Release)
}

///|
/// What holds of an envelope at any moment: its level is in [0, 1], idle is
/// 0, sustain is the sustain level, and a moving stage has a length.
fn consistent(env : @dsp.Adsr, settings : Settings) -> Bool {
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
  env : @dsp.Adsr,
  settings : Settings,
  stage : @dsp.EnvStage,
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
      // Samples taken in the present stage since it started or was changed.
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
        // The stage an operation enters, as a test of a stage.
        let entered : ((@dsp.EnvStage) -> Bool)? = match kind % 7 {
          0 => {
            retriggered = retriggered || moving(env.stage())
            env.gate_on()
            Some(s => s is Attack)
          }
          1 => {
            env.gate_off()
            Some(s => s is Release)
          }
          2 => {
            let stage = env.stage()
            settings[i] = settings_of(bits, short_length)
            reconfigured = reconfigured || moving(stage)
            to_full_sustain = to_full_sustain ||
              (stage is Decay && settings[i].sustain == 1.0)
            settings[i].apply(env)
            Some(s => s == stage)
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
        // has something to cover; one with nothing to cover takes no sample.
        // (A line of a tiny span may reach its end before its last tick, so
        // this holds after an operation, not between ticks.)
        let operated = kind % 7 < 4
        ok = ok &&
          consistent(env, settings[i]) &&
          (!operated || !moving(stage) || env.level() != settings[i].end(stage)) &&
          (
            !(entered is Some(is_entered) && is_entered(stage)) ||
            !moving(stage) ||
            env.level() == before
          )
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
test "reconfigured with the settings it has, or copied into an envelope with them, an envelope keeps its level and its stage, unless that stage has nothing left to cover, also on lines of 2^22 to 2^30 samples" {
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
          (moving(stage) && settings.length(stage) > 4194304)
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
      |> @qc.classify(long_line, "on a line of more than 2^22 samples")
      |> @qc.classify(finished_early, "at its end before its last tick")
    },
    max_success=400,
  )
}

///|
test "an attack given the same settings every 256 samples, as a graph does when another parameter changes, takes exactly its length" {
  // A restart from the level for the share left would round each time, by
  // tenths of a percent over a 120 s attack set every 64 samples.
  let length = 5000000
  let env = envelope(length, 1, 0.5, 1)
  env.gate_on()
  let mut ticks = 0
  while env.stage() is Attack && ticks <= length {
    ignore(env.tick())
    ticks += 1
    if ticks % 256 == 0 {
      env.configure(
        attack=samples(length),
        decay=samples(1),
        sustain=@dsp.SustainLevel(0.5),
        release=samples(1),
      )
    }
  }
  assert_eq(ticks, length)
}

///|
test "a sustain level changed partway through a decay goes on from the present level for the share left toward the new level, or ends the decay at once above it" {
  let env = envelope(0, 100, 0.5, 1)
  env.gate_on()
  for _ in 0..<50 {
    ignore(env.tick())
  }
  let level = env.level()
  assert_true((level - 0.75).abs() < 1.0e-6)
  // Toward 0.25 from 0.75: (0.25 − 0.75)/(0.25 − 1) = 2/3 of 100 samples,
  // rounded up to 67.
  env.configure(
    attack=samples(0),
    decay=samples(100),
    sustain=@dsp.SustainLevel(0.25),
    release=samples(1),
  )
  assert_eq(env.level(), level)
  assert_eq(ticks_left(env), 67)
  assert_eq(env.level(), 0.25)
  // A sustain level above the present level has nothing to cover: the
  // envelope rests on it at once.
  let rising = envelope(0, 100, 0.5, 1)
  rising.gate_on()
  for _ in 0..<50 {
    ignore(rising.tick())
  }
  rising.configure(
    attack=samples(0),
    decay=samples(100),
    sustain=@dsp.SustainLevel(0.875),
    release=samples(1),
  )
  assert_true(rising.stage() is Sustain)
  assert_eq(rising.level(), 0.875)
}

///|
test "a setter changes its one setting as configure given the others unchanged does, from any stage" {
  @qc.quick_check_fn_error(
    (input : (UInt32, UInt32, Array[(UInt32, UInt32)])) => {
      let settings = settings_of(input.0, short_length)
      let by_setter = settings.make()
      let by_configure = settings.make()
      for op in input.2 {
        let (kind, bits) = op
        for env in [by_setter, by_configure] {
          match kind % 3 {
            0 => env.gate_on()
            1 => env.gate_off()
            _ =>
              for _ in 0U..<(bits % 400) {
                ignore(env.tick())
              }
          }
        }
      }
      let stage = by_setter.stage()
      let next = settings_of(input.1, short_length)
      let changed = match input.1 % 4 {
        0 => {
          by_setter.set_attack(samples(next.attack))
          { ..settings, attack: next.attack, }
        }
        1 => {
          by_setter.set_decay(samples(next.decay))
          { ..settings, decay: next.decay, }
        }
        2 => {
          by_setter.set_sustain(@dsp.SustainLevel(next.sustain))
          { ..settings, sustain: next.sustain, }
        }
        _ => {
          by_setter.set_release(samples(next.release))
          { ..settings, release: next.release, }
        }
      }
      changed.apply(by_configure)
      // Then a whole note, so every stored setting plays, not only the one
      // that shapes the present stage.
      let note = (env : @dsp.Adsr) => {
        let played = Array::makei(700, _ => env.tick())
        env.gate_on()
        for _ in 0..<(changed.attack + changed.decay + 1) {
          played.push(env.tick())
        }
        env.gate_off()
        for _ in 0..<(changed.release + 1) {
          played.push(env.tick())
        }
        played
      }
      (by_setter.stage() == by_configure.stage() &&
      by_setter.level() == by_configure.level() &&
      note(by_setter) == note(by_configure))
      |> @qc.classify(moving(stage), "while moving")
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
    while env.stage() is Release {
      last = env.tick()
      ticks += 1
    }
    (env.stage() is Idle &&
    env.level() == 0.0 &&
    (ticks == 0 || last == 0.0) &&
    ticks == (if from > 0.0 { settings.release } else { 0 }))
    |> @qc.classify(from > 0.0, "released from above 0")
  })
}

///|
/// A stage time in seconds from `bits`: often near the longest a rate
/// allows, otherwise any double.
fn stage_seconds(bits : UInt64, rate : Double) -> Double {
  match bits % 4UL {
    0UL => 2147483647.0 / rate
    1UL => 2147483648.0 / rate
    2UL => ((bits >> 2) % 100000UL).to_double() / rate
    _ => any_double(bits >> 2)
  }
}

///|
test "prop: a stage time is accepted exactly when finite, at least 0 and at most 2^31 - 1 samples at the rate" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1).abs()) catch {
        _ => return true
      }
      let seconds = stage_seconds(input.0, rate.hz())
      // ⌈seconds · rate⌉ in [0, 2³¹ − 1]: a product above 2³¹ − 1 cannot
      // round up to it, and one at or below cannot round past it.
      let product = seconds * rate.hz()
      let fits = seconds >= 0.0 && product <= 2147483647.0
      let accepted = @dsp.is_stage_time(seconds, rate)
      match (Ok(@dsp.StageTime(seconds, rate)) catch { e => Err(e) }) {
        Ok(_) => fits && accepted
        Err(@dsp.InvalidStageTime(rejected)) =>
          !fits && !accepted && rejected.to_string() == seconds.to_string()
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
