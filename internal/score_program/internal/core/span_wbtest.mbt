///|
test "placed boundaries round once on the sample grid, including at the horizon" {
  @qc.quick_check_fn_error(
    fn(x : (UInt32, UInt32, UInt32, UInt32)) raise {
      let n = 1L + x.0.to_int64() % FINEST_GRID
      let d = 1L + x.1.to_int64() % 999983L
      let a = x.2.to_int64() % n
      let b = x.3.to_int64() % d
      let big = BigInt::from_int64
      for hz in [44100L, 48000L, 96000L, 192000L, 384000L] {
        let t = hz * 240000L
        let last = big(MAX_TIME) * big(hz) / 384000N
        for c in [1L, 100079991L, 100079992L, 100079993L] {
          let den = big(n) * big(d)
          let num = big(c) * den + big(a) * big(d) - big(b) * big(n)
          let expected = (num * big(t) + den - 1N) / den
          let got = projected_tick(
            position_in_cycle(c, a, n),
            position_in_cycle(0L, b, d),
            t,
          )
          if expected > last {
            assert_eq(got, -1L)
          } else {
            assert_eq(big(got), expected)
          }
        }
      }
      true
    },
    max_success=500,
  )
}
