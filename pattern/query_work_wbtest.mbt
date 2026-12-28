///|
fn[A] metrics_of(action : () -> A raise) -> @query_metrics.QueryMetrics raise {
  guard @query_metrics.measure(action) is (_, Some(metrics)) else {
    fail("query metrics need a debug build")
  }
  metrics
}

///|
test "query work counts each query call, each event it returns and each fold step" {
  let whole = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  // One call returning one event.
  let m1 = metrics_of(() => Pat::pure(1).query(whole))
  assert_eq(m1.work, 2L)
  // The stack's call returns two events; each member's call returns one.
  let m2 = metrics_of(() => stack([Pat::pure(1), Pat::pure(2)]).query(whole))
  assert_eq(m2.work, 3L + 4L)
  // A merge's call and its event, both sides' queries, and one fold step
  // per pair of events.
  let m3 = metrics_of(() => {
    merge_at_onset_kernel(Pat::pure(1), stack([Pat::pure(2), Pat::pure(3)]), (
      a,
      _,
    ) => a).query(whole)
  })
  assert_eq(m3.work, 2L + 2L + 7L + 2L)
  // An empty query still costs its call.
  let m4 = metrics_of(() => (Pat::silence() : Pat[Int32]).query(whole))
  assert_eq(m4.work, 1L)
}

///|
test "the probe records the deepest nesting and the largest queried time" {
  let whole = @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 3L))
  let m1 = metrics_of(() => stack([Pat::pure(1), Pat::pure(2)]).query(whole))
  assert_eq((m1.max_depth, m1.max_time_magnitude), (2, 3L))
  let m2 = metrics_of(() => {
    Pat::pure(1).fast(TimeScale(@time.Rational(5L, 1L))).query(whole)
  })
  // `[0, 1/3)` five times faster is `[0, 5/3)`.
  assert_eq(m2.max_time_magnitude, 5L)
}
