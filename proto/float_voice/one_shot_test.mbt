// One-shot criteria: a strike rises over its attack to 1 and falls over its
// decay to 0, each whole stage in exactly its length and ending on its exact
// level, monotone, within one stage step of `Adsr` with sustain 0; a strike
// while ringing starts from the present level; when it reaches 0 it is idle,
// the only silent state.

///|
test "struck while ringing, a one-shot takes the share of its new attack left to 1, rounded up, counted in integers" {
  // k ticks into an attack of 2ⁿ ticks the level is k/2ⁿ, and k ticks into
  // a decay of 2ⁿ it is 1 − k/2ⁿ; a new attack of L ticks then takes
  // ⌈(2ⁿ − k)·L / 2ⁿ⌉ or ⌈k·L / 2ⁿ⌉ ticks.
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let whole = 1 << (mix(input.0, 1) % 10 + 1).reinterpret_as_int()
    let k = (mix(input.0, 2) % (whole - 1).reinterpret_as_uint() + 1).reinterpret_as_int()
    let length = (input.1 % 5000 + 1).reinterpret_as_int()
    let ticks = @float_voice.Ticks::of_count
    let env = @float_voice.OneShot()
    let in_attack = input.2 % 2 == 0
    if in_attack {
      env.strike(attack=ticks(whole), decay=ticks(1))
    } else {
      // One tick to the top, then into the decay.
      env.strike(attack=ticks(1), decay=ticks(whole))
      ignore(env.tick())
    }
    for _ in 0..<k {
      ignore(env.tick())
    }
    env.strike(attack=ticks(length), decay=ticks(1))
    let left = if in_attack { whole - k } else { k }
    let mut taken = 0
    while env.stage() is Attack {
      ignore(env.tick())
      taken += 1
    }
    (taken == (left * length + whole - 1) / whole)
    |> @qc.classify(in_attack, "struck during the attack")
    |> @qc.classify(left * length % whole != 0, "a fraction rounded up")
  })
}

///|
test "whole stages take their lengths, end on their levels, and stay within one step of AdsrDouble" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32)) => {
    let attack = (input.0 % 4800 + 1).reinterpret_as_int()
    let decay = (input.1 % 4800 + 1).reinterpret_as_int()
    let env = @float_voice.OneShot()
    env.strike(
      attack=@float_voice.Ticks::of_count(attack),
      decay=@float_voice.Ticks::of_count(decay),
    )
    let production = adsr_double_reference(attack, decay, 0.0, 0)
    production.gate_on()
    let largest_step = (1.0 / attack.to_double()).max(1.0 / decay.to_double())
    let mut ok = true
    let mut attack_ticks = 0
    let mut decay_ticks = 0
    let mut previous : Float = 0.0
    for _ in 0..<(attack + decay + 2) {
      let stage = env.stage()
      let value = env.tick()
      ok = ok &&
        (value.to_double() - production.tick().to_double()).abs() <=
        largest_step + 1.0e-6
      match stage {
        Attack => {
          attack_ticks += 1
          ok = ok && value >= previous
        }
        Decay => {
          decay_ticks += 1
          ok = ok && value <= previous
        }
        Idle => ok = ok && value == 0.0
      }
      if attack_ticks == attack && stage is Attack {
        ok = ok && value == 1.0
      }
      previous = value
    }
    ok && attack_ticks == attack && decay_ticks == decay && env.stage() is Idle
  })
}

///|
fn one_shot_moving(stage : @float_voice.OneShotStage) -> Bool {
  stage is (Attack | Decay)
}

///|
/// Strikes, strikes at the peak, resets and runs of ticks drawn from `ops`,
/// on each one-shot alike, except that a strike at the peak is one on the
/// second and a strike with an instant attack on the first. Checks `ok`
/// after every operation and every tick, with the one-shot's index, the last
/// strike's lengths, the operation, the stage and level before it, and the
/// value a tick played.
fn drive_one_shots(
  ops : Array[(UInt32, UInt32)],
  envs : Array[@float_voice.OneShot],
  ok : (
    Int32,
    @float_voice.OneShot,
    (Int32, Int32),
    UInt32,
    (@float_voice.OneShotStage, Float),
    Float?,
  ) -> Bool,
) -> Bool raise @float_voice.InvalidSetting {
  let ticks = @float_voice.Ticks::of_count
  let mut lengths = (0, 0)
  let mut held = true
  for op in ops {
    let (kind, bits) = op
    let attack = short_length(mix(bits, 1))
    let decay = short_length(mix(bits, 2))
    for i, env in envs {
      let before = (env.stage(), env.level())
      match kind % 5 {
        0 => {
          lengths = (attack, decay)
          env.strike(attack=ticks(attack), decay=ticks(decay))
        }
        1 => {
          lengths = (0, decay)
          if i == 1 {
            env.strike_at_peak(decay=ticks(decay))
          } else {
            env.strike(attack=ticks(0), decay=ticks(decay))
          }
        }
        2 => env.reset()
        _ => ()
      }
      held = held && ok(i, env, lengths, kind % 5, before, None)
    }
    if kind % 5 >= 3 {
      for _ in 0U..<(if bits % 8 == 0 { bits / 8 % 5100 } else { bits % 40 }) {
        for i, env in envs {
          let before = (env.stage(), env.level())
          let value = env.tick()
          held = held && ok(i, env, lengths, 3, before, Some(value))
        }
      }
    }
  }
  held
}

///|
test "through any strikes, resets and ticks, a one-shot is idle exactly when it is silent and still, each stage moves toward its end within its length, and a strike starts from the present level" {
  @qc.quick_check_fn_error((ops : Array[(UInt32, UInt32)]) => {
    let taken = [0]
    // Struck while ringing, struck with an instant attack while ringing, an
    // attack and a decay ended on a tick.
    let seen = [false, false, false, false]
    drive_one_shots(ops, [@float_voice.OneShot()], (
      _,
      env,
      lengths,
      kind,
      before,
      played,
    ) => {
      let (stage, level) = before
      let now = env.stage()
      let length = (s : @float_voice.OneShotStage) => {
        match s {
          Attack => lengths.0
          Decay => lengths.1
          Idle => 0
        }
      }
      let end = (s : @float_voice.OneShotStage) => {
        match s {
          Attack => (1.0 : Float)
          Decay | Idle => 0.0
        }
      }
      let consistent = env.level() >= 0.0 &&
        env.level() <= 1.0 &&
        (!(now is Idle) || env.level() == 0.0) &&
        // Silent but not idle only when struck and not yet played.
        (env.level() != 0.0 || now is (Idle | Attack)) &&
        (!one_shot_moving(now) || length(now) > 0)
      match played {
        None => {
          taken[0] = 0
          if level > 0.0 && kind <= 1 {
            seen[kind.reinterpret_as_int()] = true
          }
          consistent &&
          (!one_shot_moving(now) || env.level() != end(now)) &&
          (kind != 0 || !(now is Attack) || env.level() == level) &&
          (kind != 1 || (now is Decay && env.level() == 1.0) || now is Idle)
        }
        Some(value) => {
          taken[0] = if one_shot_moving(now) && now == stage {
            taken[0] + 1
          } else {
            0
          }
          let toward = match stage {
            Attack => value >= level && value <= 1.0
            Decay => value <= level && value >= 0.0
            Idle => value == 0.0 && level == 0.0
          }
          if now != stage && one_shot_moving(stage) {
            seen[if stage is Attack { 2 } else { 3 }] = true
          }
          consistent &&
          toward &&
          (now == stage || !one_shot_moving(stage) || value == end(stage)) &&
          (env.level() == value || now != stage) &&
          (!one_shot_moving(now) || taken[0] < length(now))
        }
      }
    })
    |> @qc.classify(seen[0], "struck while ringing")
    |> @qc.classify(seen[1], "struck with an instant attack while ringing")
    |> @qc.classify(seen[2], "an attack ended")
    |> @qc.classify(seen[3], "a decay ended")
  })
}

///|
test "a strike at the peak plays as a strike with an instant attack, from any state" {
  @qc.quick_check_fn_error((ops : Array[(UInt32, UInt32)]) => {
    let instant = @float_voice.OneShot()
    let at_peak = @float_voice.OneShot()
    let played = []
    let same = drive_one_shots(ops, [instant, at_peak], (_, env, _, _, _, value) => {
      played.push((env.stage(), env.level(), value))
      true
    })
    let pairs = played.length() / 2
    same &&
    Array::makei(pairs, i => played[2 * i] == played[2 * i + 1]).all(x => x)
  })
}
