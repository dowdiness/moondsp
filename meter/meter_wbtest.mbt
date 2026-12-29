///|
test "prop: a tempo is made exactly from 1 through 1000000 millibeats per minute" {
  let edges = [
    -9223372036854775807L - 1L,
    -1L,
    0L,
    1L,
    1000000L,
    1000001L,
    9223372036854775807L,
  ]
  @qc.quick_check_fn_error((values : (Int64, UInt32)) => {
    let (any, edge) = values
    let milli = if edge % 2U == 0U {
      edges[(edge / 2U % edges.length().reinterpret_as_uint()).reinterpret_as_int()]
    } else {
      any % 2000000L
    }
    match (Ok(Tempo::of_milli(milli)) catch { e => Err(e) }) {
      Ok(tempo) => {
        assert_true(milli >= 1L && milli <= 1000000L)
        assert_eq(tempo.milli, milli)
      }
      Err(TempoOutOfRange) => assert_true(milli < 1L || milli > 1000000L)
    }
    true
  })
}

///|
test "prop: ceil_ticks rounds a scaled position up, or reports it past the range" {
  let limit = BigInt::from_int64(@clock_grid.MAX_TIME)
  @qc.quick_check_fn_error((values : (Int64, Int64, UInt32, Bool)) => {
    let (num, den, rate, small) = values
    let num = (if small { num % 1000000L } else { num }) & @clock_grid.MAX_TIME
    let den = (den & @clock_grid.MAX_TIME) %
      (if small { 1000L } else { @clock_grid.MAX_TIME }) +
      1L
    let scale = ((rate % 384000U).to_uint64().reinterpret_as_int64() + 1L) *
      240000L
    let exact = BigInt::from_int64(num) * BigInt::from_int64(scale)
    let quotient = exact / BigInt::from_int64(den)
    let ceil = if exact % BigInt::from_int64(den) > 0N {
      quotient + 1N
    } else {
      quotient
    }
    let ticks = ceil_ticks(num, den, scale)
    if ceil <= limit {
      assert_eq(ticks, ceil.to_int64())
    } else {
      assert_eq(ticks, -1L)
    }
    true
  })
}
