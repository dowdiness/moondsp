///|
/// Bits of `seed` and `salt` mixed (a 32-bit finalizer).
fn env_mix(seed : UInt32, salt : UInt32) -> UInt32 {
  let mut x = seed ^ (salt * 0x9E3779B9)
  x = (x ^ (x >> 16)) * 0x85EBCA6B
  x = (x ^ (x >> 13)) * 0xC2B2AE35
  x ^ (x >> 16)
}

///|
/// A stage length drawn from `bits`: 0, 1 or 2 samples often, otherwise up
/// to 300.
fn env_length(bits : UInt32) -> StageTime {
  let samples = match bits % 4 {
    0 => (bits / 4 % 3).reinterpret_as_int()
    _ => (bits / 4 % 301).reinterpret_as_int()
  }
  { samples, }
}

///|
/// A sustain level drawn from `bits`: 0 or 1 often, otherwise in between.
fn env_sustain(bits : UInt32) -> SustainLevel {
  let level : Float = match bits % 4 {
    0 => 0.0
    1 => 1.0
    _ => Float::from_int((bits / 4 % 1001).reinterpret_as_int()) / 1000.0
  }
  { level, }
}

///|
test "a setter changes its one setting as reshape given the others unchanged does, and every stored setting then plays, from any stage" {
  @qc.quick_check_fn_error(
    (input : (UInt32, UInt32, Array[(UInt32, UInt32)])) => {
      let make = () => {
        Adsr(
          attack=env_length(env_mix(input.0, 1)),
          decay=env_length(env_mix(input.0, 2)),
          sustain=env_sustain(env_mix(input.0, 3)),
          release=env_length(env_mix(input.0, 4)),
        )
      }
      let by_setter = make()
      let by_reshape = make()
      for op in input.2 {
        let (kind, bits) = op
        for env in [by_setter, by_reshape] {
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
      let (attack, decay, sustain, release) = (
        by_reshape.attack,
        by_reshape.decay,
        by_reshape.sustain,
        by_reshape.release,
      )
      let time = env_length(env_mix(input.1, 1))
      let level = env_sustain(env_mix(input.1, 2))
      match input.1 % 4 {
        0 => {
          by_setter.set_attack(time)
          by_reshape.reshape(attack=time, decay~, sustain~, release~)
        }
        1 => {
          by_setter.set_decay(time)
          by_reshape.reshape(attack~, decay=time, sustain~, release~)
        }
        2 => {
          by_setter.set_sustain(level)
          by_reshape.reshape(attack~, decay~, sustain=level, release~)
        }
        _ => {
          by_setter.set_release(time)
          by_reshape.reshape(attack~, decay~, sustain~, release=time)
        }
      }
      // The next 700 samples, then a whole note, so every stored setting
      // plays, not only the one that shapes the present stage.
      let note = (env : Adsr) => {
        let played = Array::makei(700, _ => env.tick())
        env.gate_on()
        for _ in 0..<(env.attack.samples + env.decay.samples + 1) {
          played.push(env.tick())
        }
        env.gate_off()
        for _ in 0..<(env.release.samples + 1) {
          played.push(env.tick())
        }
        played
      }
      (by_setter.stage() == by_reshape.stage() &&
      by_setter.level() == by_reshape.level() &&
      note(by_setter) == note(by_reshape))
      |> @qc.classify(stage is (Attack | Decay | Release), "while moving")
    },
    max_success=300,
  )
}

///|
test "gate_on_with plays what a fresh envelope with the new settings plays once gated from the same level, from any stage the envelope is in" {
  @qc.quick_check_fn_error(
    (input : (UInt32, UInt32, Array[(UInt32, UInt32)])) => {
      let make = (seed : UInt32) => {
        Adsr(
          attack=env_length(env_mix(seed, 1)),
          decay=env_length(env_mix(seed, 2)),
          sustain=env_sustain(env_mix(seed, 3)),
          release=env_length(env_mix(seed, 4)),
        )
      }
      let env = make(input.0)
      // Any history: gates, parameter changes, resets and ticks.
      for op in input.2 {
        let (kind, bits) = op
        match kind % 6 {
          0 => env.gate_on()
          1 => env.gate_off()
          2 =>
            env.reshape(
              attack=env_length(env_mix(bits, 1)),
              decay=env_length(env_mix(bits, 2)),
              sustain=env_sustain(env_mix(bits, 3)),
              release=env_length(env_mix(bits, 4)),
            )
          3 => env.reset()
          _ =>
            for _ in 0U..<(bits % 400) {
              ignore(env.tick())
            }
        }
      }
      // Half the time, a gate and then part of the attack and decay, so the
      // strike often finds the envelope moving.
      if input.1 % 2 == 0 {
        env.gate_on()
        let span = env.attack.samples + env.decay.samples + 1
        for
          _ in 0..<(env_mix(input.1, 5) % span.reinterpret_as_uint()).reinterpret_as_int() {
          ignore(env.tick())
        }
      }
      let stage = env.stage()
      let level = env.level()
      let fresh = make(input.1)
      fresh.segment.rest(level)
      fresh.gate_on()
      env.gate_on_with(
        attack=fresh.attack,
        decay=fresh.decay,
        sustain=fresh.sustain,
        release=fresh.release,
      )
      (env.stage() == fresh.stage() &&
      env.level() == fresh.level() &&
      Array::makei(700, _ => env.tick()) == Array::makei(700, _ => fresh.tick()))
      |> @qc.classify(
        stage is Decay && fresh.decay.samples == 0,
        "decaying, given an instant decay",
      )
      |> @qc.classify(stage is (Attack | Decay | Release), "while moving")
      |> @qc.classify(fresh.attack.samples == 0, "an instant attack")
    },
    max_success=500,
  )
}
