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
            env.configure(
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
