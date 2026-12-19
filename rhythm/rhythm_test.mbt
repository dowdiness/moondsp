///|
fn hits_of(r : @rhythm.Rhythm) -> Array[Bool] {
  Array::makei(r.steps(), i => r[i])
}

///|
test "euclid canonical rhythms" {
  // Tresillo E(3, 8) = [x . . x . . x .]
  let tresillo = @rhythm.Rhythm::euclid(pulses=3, steps=8)
  assert_eq(tresillo.steps(), 8)
  assert_eq(tresillo.pulses(), 3)
  assert_false(tresillo.is_silent())
  assert_eq("\{tresillo}", "x..x..x.")
  assert_eq(hits_of(tresillo), [
    true, false, false, true, false, false, true, false,
  ])

  // Cinquillo E(5, 8) = [x . x x . x x .]
  let cinquillo = @rhythm.Rhythm::euclid(pulses=5, steps=8)
  assert_eq(hits_of(cinquillo), [
    true, false, true, true, false, true, true, false,
  ])

  // Bossa nova E(5, 16) = [x . . x . . x . . x . . x . . .]
  let bossa = @rhythm.Rhythm::euclid(pulses=5, steps=16)
  assert_eq(hits_of(bossa), [
    true, false, false, true, false, false, true, false, false, true, false, false,
    true, false, false, false,
  ])
}

///|
test "euclid rotation, cyclic indexing, and Int32 extremes" {
  let base = @rhythm.Rhythm::euclid(pulses=3, steps=8)
  let rot2 = @rhythm.Rhythm::euclid(pulses=3, steps=8, rotation=2)
  assert_eq(rot2, base.rotated(2))
  assert_eq(base.rotated(-1), base.rotated(7))
  assert_eq(base.rotated(8), base)

  // Cyclic indexing matches modulo steps, including negative indices
  for step in -16..<24 {
    let expected_idx = (step % 8 + 8) % 8
    assert_eq(base[step], base[expected_idx])
    assert_eq(base.hit_rotated(step, 2), rot2[step])
    assert_eq(base.hit_rotated(step, -1), base.rotated(-1)[step])
  }

  // Int32.min_value / max_value rotation and step indices do not overflow
  let min_i32 = -2147483648
  let max_i32 = 2147483647
  let r_min = @rhythm.Rhythm::euclid(pulses=3, steps=127, rotation=min_i32)
  assert_eq(r_min.pulses(), 3)
  assert_eq(
    r_min.hit_rotated(min_i32, min_i32),
    r_min.rotated(min_i32)[min_i32],
  )
  assert_eq(
    r_min.hit_rotated(max_i32, max_i32),
    r_min.rotated(max_i32)[max_i32],
  )
}

///|
test "euclid 64-step boundary and 128-step span" {
  // Exact 64 steps
  let r64 = @rhythm.Rhythm::euclid(pulses=17, steps=64)
  assert_eq(r64.steps(), 64)
  assert_eq(r64.pulses(), 17)
  assert_eq(r64.rotated(64), r64)

  // Crossing 64-bit boundary (65 steps)
  let r65 = @rhythm.Rhythm::euclid(pulses=13, steps=65)
  assert_eq(r65.steps(), 65)
  assert_eq(r65.pulses(), 13)
  for d in [1, 32, 63, 64, -1, -64] {
    let rot = r65.rotated(d)
    assert_eq(rot.pulses(), 13)
    for i in 0..<65 {
      assert_eq(rot[i], r65.hit_rotated(i, d))
    }
  }

  // Max 128 steps: full, silent, and sparse
  let full128 = @rhythm.Rhythm::euclid(pulses=128, steps=128)
  assert_eq(full128.pulses(), 128)
  assert_false(full128.is_silent())
  assert_true(full128[0])
  assert_true(full128[63])
  assert_true(full128[64])
  assert_true(full128[127])

  let silent128 = @rhythm.Rhythm::euclid(pulses=0, steps=128)
  assert_eq(silent128.pulses(), 0)
  assert_true(silent128.is_silent())
  assert_false(silent128[0])
  assert_false(silent128[127])

  let sparse128 = @rhythm.Rhythm::euclid(pulses=19, steps=128, rotation=73)
  assert_eq(sparse128.pulses(), 19)
  assert_eq(sparse128, @rhythm.Rhythm::euclid(pulses=19, steps=128).rotated(73))
}

///|
test "euclid fail-closed validation errors" {
  let e_zero_steps = Ok(@rhythm.Rhythm::euclid(pulses=1, steps=0)) catch {
    e => Err(e)
  }
  assert_eq(e_zero_steps, Err(NonPositiveSteps(0)))

  let e_neg_steps = Ok(@rhythm.Rhythm::euclid(pulses=1, steps=-4)) catch {
    e => Err(e)
  }
  assert_eq(e_neg_steps, Err(NonPositiveSteps(-4)))

  let e_over_limit = Ok(@rhythm.Rhythm::euclid(pulses=1, steps=129)) catch {
    e => Err(e)
  }
  assert_eq(e_over_limit, Err(StepsExceedLimit(129)))

  let e_neg_pulses = Ok(@rhythm.Rhythm::euclid(pulses=-1, steps=8)) catch {
    e => Err(e)
  }
  assert_eq(e_neg_pulses, Err(NegativePulses(-1)))

  let e_over_pulses = Ok(@rhythm.Rhythm::euclid(pulses=9, steps=8)) catch {
    e => Err(e)
  }
  assert_eq(e_over_pulses, Err(PulsesExceedSteps(9, 8)))
}
