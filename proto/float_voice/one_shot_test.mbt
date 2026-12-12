// One-shot criteria: a strike rises over its attack to 1 and falls over its
// decay to 0, each whole stage in exactly its length and ending on its exact
// level, monotone, within one stage step of `Adsr` with sustain 0; a strike
// while ringing starts from the present level; when it reaches 0 it is idle,
// the only silent state.

///|
fn one_shot_levels(
  attack : Int32,
  decay : Int32,
  count : Int32,
) -> (Array[Float], @float_voice.OneShot) raise @float_voice.InvalidSetting {
  let env = @float_voice.OneShot()
  env.strike(
    attack=@float_voice.Ticks::of_count(attack),
    decay=@float_voice.Ticks::of_count(decay),
  )
  (Array::makei(count, _ => env.tick()), env)
}

///|
test "a strike rises over its attack, falls over its decay and ends idle" {
  let (levels, env) = one_shot_levels(4, 4, 9)
  assert_eq(levels, [0.25, 0.5, 0.75, 1.0, 0.75, 0.5, 0.25, 0.0, 0.0])
  assert_true(env.stage() is Idle)
  assert_eq(env.level(), 0.0)
}

///|
test "an instant attack starts the decay from 1 at once; an instant decay ends idle after the attack's last tick" {
  let (instant_attack, _) = one_shot_levels(0, 2, 3)
  assert_eq(instant_attack, [0.5, 0.0, 0.0])
  let (instant_decay, env) = one_shot_levels(2, 0, 3)
  assert_eq(instant_decay, [0.5, 1.0, 0.0])
  assert_true(env.stage() is Idle)
}

///|
test "a strike while ringing starts from the present level and takes the attack's share" {
  let (_, env) = one_shot_levels(4, 4, 5)
  assert_eq(env.level(), 0.75)
  assert_true(env.stage() is Decay)
  env.strike(
    attack=@float_voice.Ticks::of_count(4),
    decay=@float_voice.Ticks::of_count(4),
  )
  // A quarter of the attack is left: ⌈1⌉ = 1 tick to 1.
  assert_eq(env.level(), 0.75)
  assert_eq(Array::makei(2, _ => env.tick()), [1.0, 0.75])
}

///|
test "whole stages take their lengths, end on their levels, and stay within one step of Adsr" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32)) => {
    let attack = (input.0 % 4800 + 1).reinterpret_as_int()
    let decay = (input.1 % 4800 + 1).reinterpret_as_int()
    let env = @float_voice.OneShot()
    env.strike(
      attack=@float_voice.Ticks::of_count(attack),
      decay=@float_voice.Ticks::of_count(decay),
    )
    let production = production_adsr(attack, decay, 0.0, 0)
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
test "a strike at the peak starts the decay from 1, from silence or while ringing, as a strike with an instant attack" {
  let at_peak = @float_voice.OneShot()
  at_peak.strike_at_peak(decay=@float_voice.Ticks::of_count(2))
  assert_true(at_peak.stage() is Decay)
  assert_eq(Array::makei(3, _ => at_peak.tick()), [0.5, 0.0, 0.0])
  let (instant_attack, _) = one_shot_levels(0, 2, 3)
  assert_eq(instant_attack, [0.5, 0.0, 0.0])
  let (_, ringing) = one_shot_levels(4, 4, 2)
  ringing.strike_at_peak(decay=@float_voice.Ticks::of_count(4))
  assert_eq(ringing.level(), 1.0)
  assert_eq(ringing.tick(), 0.75)
}

///|
test "reset silences a ringing one-shot" {
  let (_, env) = one_shot_levels(4, 4, 5)
  env.reset()
  assert_true(env.stage() is Idle)
  assert_eq(env.tick(), 0.0)
}
