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
test "prop: product_at_least compares non-negative products exactly" {
  @qc.quick_check_fn_error((values : (Int64, Int64, Int64, Int64)) => {
    let (a, b, c, d) = values
    let (a, b, c, d) = (a & MAX_TIME, b & MAX_TIME, c & MAX_TIME, d & MAX_TIME)
    assert_eq(
      product_at_least(a, b, c, d),
      BigInt::from_int64(a) * BigInt::from_int64(b) >=
      BigInt::from_int64(c) * BigInt::from_int64(d),
    )
    true
  })
}
