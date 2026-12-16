///|
test "the mixed transform is canonical and invertible across the transport horizon" {
  let t = BusTime()
  @qc.quick_check_fn_error(
    fn(input : (UInt32, UInt64, UInt32, UInt32)) raise {
      let c = input.0.reinterpret_as_int().to_int64() % 100080000L
      let phase = @time.Rational(
        (input.1 >> 1).reinterpret_as_int64() % 92160000000L,
        92160000000L,
      )
      let n = 1L + input.2.to_int64() % SCORE_GROWTH
      let d = 1L + input.3.to_int64() % SCORE_GROWTH
      t.mixed(c, phase.num, phase.den)
      for
        (a, b, z, k) in [
          (n, d, 0L, 0L),
          (n, n, rotation(c, n), c),
          (n, d.min(n), d.min(n) - n, c),
          (-1L, 1L, 0L, c),
        ] {
        t.map(a, b, z, k)
        assert_true(t.num >= 0L && t.num < t.den)
        assert_eq(bus_gcd(t.num, t.den), 1L)
        if a < 0L {
          t.map(a, b, z, k)
        } else {
          t.map(b, a, -z, k)
        }
        guard t.c == c && t.num == phase.num && t.den == phase.den else {
          return false
        }
      }
      true
    },
    max_success=1000,
  )
}
