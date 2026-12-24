///|
test "prop: repeat ceiling agrees with exact integer division across playback formats" {
  let big = BigInt::from_int64
  @qc.quick_check_fn_error(
    fn(x : (UInt64, UInt64, UInt32, UInt32)) raise {
      let n = (x.0 >> 1).reinterpret_as_int64()
      let d = (x.1 >> 1).reinterpret_as_int64().max(1L)
      let hz = 1L + x.2.to_int64() % 384000L
      let frames = 1L + x.3.to_int64() % 65536L
      let grid = hz * 240000L
      let width = @time.Rational(frames * 1000000L, grid)
      for num in [n, n / 1000000L, n / 100000000L] {
        let exact = big(num) * big(grid) / (big(d) * big(frames))
        let expected = if exact > 1000000N { 1000000 } else { exact.to_int() }
        assert_eq(
          repeat_ceiling(num, d, width.numerator(), width.denominator()),
          expected,
        )
      }
      true
    },
    max_success=1000,
  )
}
