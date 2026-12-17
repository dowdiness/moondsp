///|
/// Reference allocating Bjorklund matching `pattern/combinators.mbt::bjorklund`.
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
test "EuclidMask matches reference bjorklund for all 2,080 pairs 1 <= k <= n <= 64" {
  let mut checked = 0
  for n in 1..<=@euclid.MAX_STEPS {
    for k in 1..<=n {
      let mask = @euclid.EuclidMask(pulses=k, steps=n)
      let expected = reference_bjorklund(k, n)
      assert_eq(mask.pulses, k)
      assert_eq(mask.steps, n)
      assert_eq(mask.rotation, 0)
      let mut onsets = 0
      for i in 0..<n {
        assert_eq(mask[i], expected[i])
        if mask.hit(i) {
          onsets += 1
        }
      }
      assert_eq(onsets, k)
      if n < @euclid.MAX_STEPS {
        assert_eq(mask.bits >> n, 0UL)
      }
      checked += 1
    }
  }
  assert_eq(checked, 2080)
}

///|
test "pulses == 0 and pulses > steps clamping" {
  for n in [1, 5, 16, 64] {
    let silent = @euclid.EuclidMask(pulses=0, steps=n, rotation=3)
    assert_eq(silent.pulses, 0)
    assert_eq(silent.steps, n)
    assert_eq(silent.bits, 0UL)
    assert_eq(silent[0], false)

    let full = @euclid.EuclidMask(pulses=n + 10, steps=n, rotation=2)
    assert_eq(full.pulses, n)
    assert_eq(full.steps, n)
    for i in 0..<n {
      assert_eq(full[i], true)
    }
  }
  let full64 = @euclid.EuclidMask(pulses=64, steps=64)
  assert_eq(full64.bits, 0xFFFF_FFFF_FFFF_FFFFUL)
}

///|
test "left-rotation examples and rotated composition" {
  let m0 = @euclid.EuclidMask(pulses=2, steps=5, rotation=0)
  assert_eq(m0.bits, 0b00101UL)
  let m1 = @euclid.EuclidMask(pulses=2, steps=5, rotation=1)
  assert_eq(m1.bits, 0b10010UL)
  assert_eq(m0.rotated(1), m1)
  assert_eq(m1.rotated(-1), m0)
  assert_eq(m0.rotated(5), m0)

  // Composition across positive, negative, and 64-step boundaries
  let base64 = @euclid.EuclidMask(pulses=13, steps=64)
  assert_eq(
    base64.rotated(17).rotated(-5),
    @euclid.EuclidMask(pulses=13, steps=64, rotation=12),
  )
  assert_eq(base64.rotated(64), base64)
  assert_eq(base64.rotated(-64), base64)
}

///|
test "hit_rotated matches rotated(delta).hit(step) across rotations and bounds" {
  let min_i32 = -2147483648
  let max_i32 = 2147483647
  for
    (pulses, steps, base_rot) in [
      (0, 8, 0),
      (2, 5, 0),
      (2, 5, 2),
      (3, 8, 1),
      (13, 64, 7),
      (64, 64, 0),
    ] {
    let base = @euclid.EuclidMask(pulses~, steps~, rotation=base_rot)
    for delta in [-65, -7, -1, 0, 1, 3, 64, min_i32, max_i32] {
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
test "extreme rotation values normalize safely without overflow" {
  let min_i32 = -2147483648
  let max_i32 = 2147483647
  for n in [1, 5, 16, 63, 64] {
    let m_min = @euclid.EuclidMask(pulses=1, steps=n, rotation=min_i32)
    assert_true(m_min.rotation >= 0 && m_min.rotation < n)
    let m_max = @euclid.EuclidMask(pulses=1, steps=n, rotation=max_i32)
    assert_true(m_max.rotation >= 0 && m_max.rotation < n)
    let base = @euclid.EuclidMask(pulses=1, steps=n)
    assert_eq(base.rotated(min_i32), m_min)
    assert_eq(base.rotated(max_i32), m_max)
  }
}

///|
test "hit returns false for out-of-range indices" {
  let mask = @euclid.EuclidMask(pulses=5, steps=5)
  assert_eq(mask.hit(-1), false)
  assert_eq(mask.hit(-100), false)
  assert_eq(mask.hit(5), false)
  assert_eq(mask.hit(64), false)
  assert_eq(mask[-1], false)
  assert_eq(mask[5], false)
}

///|
test "validation errors for invalid steps and pulses" {
  let e1 : Result[@euclid.EuclidMask, @euclid.EuclidError] = Ok(
    @euclid.EuclidMask(pulses=1, steps=0),
  ) catch {
    e => Err(e)
  }
  assert_eq(e1, Err(@euclid.EuclidError::NonPositiveSteps(0)))

  let e2 : Result[@euclid.EuclidMask, @euclid.EuclidError] = Ok(
    @euclid.EuclidMask(pulses=1, steps=-4),
  ) catch {
    e => Err(e)
  }
  assert_eq(e2, Err(@euclid.EuclidError::NonPositiveSteps(-4)))

  let e3 : Result[@euclid.EuclidMask, @euclid.EuclidError] = Ok(
    @euclid.EuclidMask(pulses=1, steps=65),
  ) catch {
    e => Err(e)
  }
  assert_eq(e3, Err(@euclid.EuclidError::StepsExceedLimit(65)))

  let e4 : Result[@euclid.EuclidMask, @euclid.EuclidError] = Ok(
    @euclid.EuclidMask(pulses=-1, steps=8),
  ) catch {
    e => Err(e)
  }
  assert_eq(e4, Err(@euclid.EuclidError::NegativePulses(-1)))
}
