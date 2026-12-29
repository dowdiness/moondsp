///|
test "prop: add_overflows and mul_overflows report exactly the results outside -MAX..MAX" {
  let edges = [
    @clock_grid.MAX_TIME,
    @clock_grid.MAX_TIME - 1L,
    -@clock_grid.MAX_TIME,
    -@clock_grid.MAX_TIME - 1L,
    -1L,
    0L,
    1L,
    2L,
    3037000499L,
    3037000500L,
    -4611686018427387904L,
  ]
  let lowest = BigInt::from_int64(-@clock_grid.MAX_TIME - 1L)
  let highest = BigInt::from_int64(@clock_grid.MAX_TIME)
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
      @clock_grid.add_overflows(a, b),
      sum < lowest + 1N || sum > highest,
    )
    assert_eq(
      @clock_grid.mul_overflows(a, b),
      a == -@clock_grid.MAX_TIME - 1L ||
      b == -@clock_grid.MAX_TIME - 1L ||
      product < lowest + 1N ||
      product > highest,
    )
    true
  })
}
