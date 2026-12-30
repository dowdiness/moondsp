///|
test "the mixed transform is canonical and invertible across the transport horizon" {
  let t = Position()
  @qc.quick_check_fn_error(
    fn(input : (UInt32, UInt64, UInt32, UInt32)) raise {
      let c = input.0.reinterpret_as_int().to_int64() % 100080000L
      let phase = @time.Rational(
        (input.1 >> 1).reinterpret_as_int64() % 92160000000L,
        92160000000L,
      )
      let n = 1L + input.2.to_int64() % FINEST_GRID
      let d = 1L + input.3.to_int64() % FINEST_GRID
      t.set_cycle(c, phase.numerator, phase.denominator)
      for
        (a, b, z, k) in [
          (n, d, 0L, 0L),
          (n, n, rotation(c, n), c),
          (n, d.min(n), d.min(n) - n, c),
        ] {
        change_rate(t, rate_num=a, rate_den=b, offset=z, anchor=k)
        assert_true(t.num >= 0L && t.num < t.den)
        assert_eq(gcd(t.num, t.den), 1L)
        change_rate(t, rate_num=b, rate_den=a, offset=-z, anchor=k)
        guard t.cycle == c &&
          t.num == phase.numerator &&
          t.den == phase.denominator else {
          return false
        }
      }
      mirror(t, anchor=c)
      assert_true(t.num >= 0L && t.num < t.den)
      assert_eq(gcd(t.num, t.den), 1L)
      mirror(t, anchor=c)
      t.cycle == c && t.num == phase.numerator && t.den == phase.denominator
    },
    max_success=1000,
  )
}

///|
test "each operation is looked up by the number that a score has for it" {
  for code, operation in operations {
    if !(operation is Unknown) {
      assert_eq(operation.code(), code)
    }
  }
  // Those that no score has.
  @debug.assert_eq(
    [
      for code, operation in operations if operation is Unknown => code
    ],
    [1, 2, 6, 24],
  )
}
