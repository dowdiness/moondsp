///|
test "EuclidMask matches pattern::EuclidRhythm across all 1 <= k <= n <= 64" {
  let mut checked = 0
  for n in 1..<=@euclid.MAX_STEPS {
    for k in 1..<=n {
      let rhythm = @pattern.EuclidRhythm(pulses=k, steps=n)
      let mask = @euclid.EuclidMask(pulses=k, steps=n)
      let onsets = rhythm.onsets()
      assert_eq(onsets.length(), n)
      for i in 0..<n {
        assert_eq(mask[i], onsets[i])
      }
      checked += 1
    }
  }
  assert_eq(checked, 2080)
}

///|
test "EuclidMask and hit_rotated match pattern::EuclidRhythm across positive and negative rotations" {
  for (k, n) in [(1, 1), (2, 5), (3, 8), (5, 16), (7, 12), (11, 32), (13, 64)] {
    let base = @euclid.EuclidMask(pulses=k, steps=n)
    for r in [-n - 3, -1, 0, 1, 2, n / 2, n - 1, n + 5] {
      let rhythm = @pattern.EuclidRhythm(pulses=k, steps=n, rotation=r)
      let mask = @euclid.EuclidMask(pulses=k, steps=n, rotation=r)
      let onsets = rhythm.onsets()
      for i in 0..<n {
        assert_eq(mask[i], onsets[i])
        assert_eq(base.hit_rotated(i, r), onsets[i])
      }
    }
  }
}
