///|
/// Reference allocating Bjorklund used strictly to verify the zero-allocation
/// 128-bit implementation across all `1 <= k <= n <= 128`.
fn reference_bjorklund(k : Int32, n : Int32) -> Array[Bool] {
  let mut front : Array[Array[Bool]] = Array::makei(k, _ => [true])
  let mut back : Array[Array[Bool]] = Array::makei(n - k, _ => [false])
  while back.length() > 1 {
    let pairs = if front.length() < back.length() {
      front.length()
    } else {
      back.length()
    }
    let new_front = Array::makei(pairs, i => front[i] + back[i])
    let new_back = if front.length() > pairs {
      front[pairs:].to_owned()
    } else {
      back[pairs:].to_owned()
    }
    front = new_front
    back = new_back
    if front.length() <= 1 {
      break
    }
  }
  front.flatten() + back.flatten()
}

///|
test "Rhythm::euclid matches reference bjorklund across 1 <= k <= n <= 64 and 65..128 boundary widths" {
  // Exhaustive check across all 2,080 pairs for 1..64
  for n in 1..<=64 {
    for k in 1..<=n {
      let r = @rhythm.Rhythm::euclid(pulses=k, steps=n)
      let expected = reference_bjorklund(k, n)
      assert_eq(r.steps(), n)
      assert_eq(r.pulses(), k)
      assert_eq(r.onsets(), expected)
    }
  }
  // Boundary and high-word widths across 65..128
  for n in [65, 66, 72, 96, 127, 128] {
    for k in [1, 2, 5, 13, 31, 63, 64, 65, n - 1, n] {
      let r = @rhythm.Rhythm::euclid(pulses=k, steps=n)
      let expected = reference_bjorklund(k, n)
      assert_eq(r.steps(), n)
      assert_eq(r.pulses(), k)
      assert_eq(r.onsets(), expected)
    }
  }
}

///|
test "pulses == 0, every, silent, and pulses > steps clamping" {
  for n in [1, 5, 16, 64, 65, 128] {
    let silent = @rhythm.Rhythm::euclid(pulses=0, steps=n, rotation=3)
    assert_eq(silent, @rhythm.Rhythm::silent(n))
    assert_eq(silent.pulses(), 0)
    assert_eq(silent[0], false)

    let full = @rhythm.Rhythm::euclid(pulses=n + 10, steps=n, rotation=2)
    assert_eq(full, @rhythm.Rhythm::every(n))
    assert_eq(full.pulses(), n)
    for i in 0..<n {
      assert_eq(full[i], true)
    }
  }
}

///|
test "left-rotation, rotated composition, and hit_rotated across 64 and 128 boundaries" {
  let min_i32 = -2147483648
  let max_i32 = 2147483647
  let m0 = @rhythm.Rhythm::euclid(pulses=2, steps=5, rotation=0)
  let m1 = @rhythm.Rhythm::euclid(pulses=2, steps=5, rotation=1)
  assert_eq(m0.rotated(1), m1)
  assert_eq(m1.rotated(-1), m0)
  assert_eq(m0.rotated(5), m0)

  for
    (pulses, steps, base_rot) in [
      (0, 8, 0),
      (2, 5, 2),
      (3, 8, 1),
      (13, 64, 7),
      (17, 65, 11),
      (29, 128, 63),
      (128, 128, 0),
    ] {
    let base = @rhythm.Rhythm::euclid(pulses~, steps~, rotation=base_rot)
    for delta in [-129, -65, -64, -1, 0, 1, 3, 64, 65, 128, min_i32, max_i32] {
      let shifted = base.rotated(delta)
      assert_eq(base.hit_rotated(-1, delta), false)
      assert_eq(base.hit_rotated(steps, delta), false)
      for step in 0..<steps {
        assert_eq(base.hit_rotated(step, delta), shifted.hit(step))
      }
    }
  }
}

///|
test "from_bits, invert, union, and intersect obey set laws and reject mismatched lengths" {
  let a = @rhythm.Rhythm::from_bits(steps=8, 0b0001_0001UL)
  let b = @rhythm.Rhythm::from_bits(steps=8, 0b0101_0000UL)
  assert_eq(a.union(b), @rhythm.Rhythm::from_bits(steps=8, 0b0101_0001UL))
  assert_eq(a.intersect(b), @rhythm.Rhythm::from_bits(steps=8, 0b0001_0000UL))
  assert_eq(a.invert().invert(), a)
  assert_eq(a.union(a.invert()), @rhythm.Rhythm::every(8))
  assert_eq(a.intersect(a.invert()), @rhythm.Rhythm::silent(8))

  // Cross-word 128-bit invert
  let big = @rhythm.Rhythm::euclid(pulses=23, steps=100)
  assert_eq(big.invert().pulses(), 77)
  assert_eq(big.invert().invert(), big)

  // Mismatched lengths fail closed
  let c = @rhythm.Rhythm::silent(16)
  let err_union : Result[@rhythm.Rhythm, @rhythm.RhythmError] = Ok(a.union(c)) catch {
    e => Err(e)
  }
  let err_inter : Result[@rhythm.Rhythm, @rhythm.RhythmError] = Ok(
    a.intersect(c),
  ) catch {
    e => Err(e)
  }
  assert_eq(err_union, Err(@rhythm.RhythmError::MismatchedLength(8, 16)))
  assert_eq(err_inter, Err(@rhythm.RhythmError::MismatchedLength(8, 16)))
}

///|
test "out-of-range hit queries and validation errors" {
  let mask = @rhythm.Rhythm::every(5)
  assert_eq(mask.hit(-1), false)
  assert_eq(mask.hit(5), false)
  assert_eq(mask[128], false)

  let e1 : Result[@rhythm.Rhythm, @rhythm.RhythmError] = Ok(
    @rhythm.Rhythm::euclid(pulses=1, steps=0),
  ) catch {
    e => Err(e)
  }
  assert_eq(e1, Err(@rhythm.RhythmError::NonPositiveSteps(0)))

  let e2 : Result[@rhythm.Rhythm, @rhythm.RhythmError] = Ok(
    @rhythm.Rhythm::euclid(pulses=1, steps=129),
  ) catch {
    e => Err(e)
  }
  assert_eq(e2, Err(@rhythm.RhythmError::StepsExceedLimit(129)))

  let e3 : Result[@rhythm.Rhythm, @rhythm.RhythmError] = Ok(
    @rhythm.Rhythm::euclid(pulses=-1, steps=8),
  ) catch {
    e => Err(e)
  }
  assert_eq(e3, Err(@rhythm.RhythmError::NegativePulses(-1)))
}
