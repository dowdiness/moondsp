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
  let limit = BigInt::from_int64(MAX_TIME)
  @qc.quick_check_fn_error((values : (Int64, Int64, UInt32, Bool)) => {
    let (num, den, rate, small) = values
    let num = (if small { num % 1000000L } else { num }) & MAX_TIME
    let den = (den & MAX_TIME) % (if small { 1000L } else { MAX_TIME }) + 1L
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

///|
test "prop: add_overflows and mul_overflows report exactly the results outside -MAX..MAX" {
  let edges = [
    MAX_TIME,
    MAX_TIME - 1L,
    -MAX_TIME,
    -MAX_TIME - 1L,
    -1L,
    0L,
    1L,
    2L,
    3037000499L,
    3037000500L,
    -4611686018427387904L,
  ]
  let lowest = BigInt::from_int64(-MAX_TIME - 1L)
  let highest = BigInt::from_int64(MAX_TIME)
  let pick = (value : Int64, choice : UInt32) => {
    if choice % 2U == 0U {
      edges[(choice / 2U % edges.length().reinterpret_as_uint()).reinterpret_as_int()]
    } else {
      value
    }
  }
  @qc.quick_check_fn_error((values : (Int64, Int64, UInt32, UInt32)) => {
    let (a, b, choose_a, choose_b) = values
    let a = pick(a, choose_a)
    let b = pick(b, choose_b)
    let sum = BigInt::from_int64(a) + BigInt::from_int64(b)
    let product = BigInt::from_int64(a) * BigInt::from_int64(b)
    assert_eq(
      add_overflows(a, b),
      b != 0L && (sum < lowest + 1N || sum > highest),
    )
    assert_eq(
      mul_overflows(a, b),
      a == -MAX_TIME - 1L ||
      b == -MAX_TIME - 1L ||
      product < lowest + 1N ||
      product > highest,
    )
    true
  })
}
