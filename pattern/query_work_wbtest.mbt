///|
/// The work done since the last call, which starts counting again.
fn take_query_work() -> Int64 {
  let work = query_work.val
  query_work.val = 0L
  work
}

///|
/// The deepest nesting and the largest queried time since the last call,
/// which starts measuring again.
fn take_query_reach() -> (Int32, Int64) {
  let reach = (query_probe.deepest, query_probe.largest)
  query_probe.deepest = 0
  query_probe.largest = 0L
  reach
}

///|
test "query work counts each query call, each event it returns and each fold step" {
  let whole = TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1))
  ignore(take_query_work())
  // One call returning one event.
  ignore(Pat::pure(1).query(whole))
  assert_eq(take_query_work(), 2L)
  // The stack's call returns two events; each member's call returns one.
  ignore(stack([Pat::pure(1), Pat::pure(2)]).query(whole))
  assert_eq(take_query_work(), 3L + 4L)
  // A merge's call and its event, both sides' queries, and one fold step
  // per pair of events.
  ignore(
    merge_control_kernel(Pat::pure(1), stack([Pat::pure(2), Pat::pure(3)]), (
      a,
      _,
    ) => a).query(whole),
  )
  assert_eq(take_query_work(), 2L + 2L + 7L + 2L)
  // An empty query still costs its call.
  ignore((Pat::silence() : Pat[Int32]).query(whole))
  assert_eq(take_query_work(), 1L)
}

///|
test "the probe records the deepest nesting and the largest queried time" {
  let whole = TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 3L))
  ignore(take_query_reach())
  ignore(stack([Pat::pure(1), Pat::pure(2)]).query(whole))
  assert_eq(take_query_reach(), (2, 3L))
  ignore(
    Pat::pure(1)
    .fast(TimeScale::new(@time.Rational(5L, 1L)).unwrap())
    .query(whole),
  )
  // `[0, 1/3)` five times faster is `[0, 5/3)`.
  assert_eq(take_query_reach().1, 5L)
}
