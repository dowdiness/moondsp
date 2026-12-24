///|
/// What queries have done, in the units admission bounds (ADR-0039), so this
/// package's tests can check that no query costs more than its bound. Only
/// debug builds count; release builds compile `query_probe_release.mbt`.
priv struct QueryProbe {
  /// `Pat::query` calls open now.
  mut open : Int32
  /// The most calls open at once.
  mut deepest : Int32
  /// The largest numerator or denominator of any queried time.
  mut largest : Int64
}

///|
let query_probe : QueryProbe = { open: 0, deepest: 0, largest: 0L, }

///|
/// One per `Pat::query` call, one per event it returns, and one per step of
/// a merge's fold.
let query_work : Ref[Int64] = Ref(0L)

///|
fn probe_query_opened(arc : TimeSpan) -> Unit {
  let probe = query_probe
  probe.open += 1
  probe.deepest = probe.deepest.max(probe.open)
  probe.largest = probe.largest
    .max(rational_size(arc.begin))
    .max(rational_size(arc.end_))
}

///|
fn probe_query_closed(events : Int32) -> Unit {
  query_probe.open -= 1
  query_work.val += 1L + events.to_int64()
}

///|
fn probe_fold_steps(steps : Int64) -> Unit {
  query_work.val += steps
}

///|
/// The larger of the numerator's magnitude and the denominator: how large
/// the exact time is.
fn rational_size(r : @time.Rational) -> Int64 {
  r.numerator().abs().max(r.denominator())
}
