///|
/// The work done since the last call, which starts counting again.
fn take_query_work() -> Int64 {
  let work = query_work.val
  query_work.val = 0L
  work
}

///|
test "query work counts each query call and each event it returns" {
  let whole = TimeSpan(Rational::from_int(0), Rational::from_int(1))
  ignore(take_query_work())
  // One call returning one event.
  ignore(Pat::pure(1).query(whole))
  assert_eq(take_query_work(), 2L)
  // The stack's call returns two events; each member's call returns one.
  ignore(stack([Pat::pure(1), Pat::pure(2)]).query(whole))
  assert_eq(take_query_work(), 3L + 4L)
  // An empty query still costs its call.
  ignore((Pat::silence() : Pat[Int32]).query(whole))
  assert_eq(take_query_work(), 1L)
}
