///|
priv struct ActiveState {
  mut open_calls : Int32
  mut max_depth : Int32
  mut max_time_magnitude : Int64
  mut work : Int64
}

///|
let active_state : ActiveState = {
  open_calls: 0,
  max_depth: 0,
  max_time_magnitude: 0L,
  work: 0L,
}

///|
fn rational_magnitude(r : @time.Rational) -> Int64 {
  r.numerator.abs().max(r.denominator)
}

///|
pub fn enter_query(arc : @time.Span) -> Unit {
  active_state.open_calls += 1
  active_state.max_depth = active_state.max_depth.max(active_state.open_calls)
  active_state.max_time_magnitude = active_state.max_time_magnitude
    .max(rational_magnitude(arc.start))
    .max(rational_magnitude(arc.end))
}

///|
pub fn leave_query(event_count : Int32) -> Unit {
  active_state.open_calls -= 1
  active_state.work += 1L + event_count.to_int64()
}

///|
pub fn count_fold_steps(steps : Int64) -> Unit {
  active_state.work += steps
}

///|
/// Run `action` while collecting query metrics, restoring the caller's prior
/// counters on both normal return and raised errors.
pub fn[A, E : Error] measure(
  action : () -> A raise E,
) -> (A, QueryMetrics?) raise E {
  let saved_open = active_state.open_calls
  let saved_depth = active_state.max_depth
  let saved_magnitude = active_state.max_time_magnitude
  let saved_work = active_state.work
  active_state.open_calls = 0
  active_state.max_depth = 0
  active_state.max_time_magnitude = 0L
  active_state.work = 0L
  defer {
    active_state.open_calls = saved_open
    active_state.max_depth = saved_depth
    active_state.max_time_magnitude = saved_magnitude
    active_state.work = saved_work
  }
  let result = action()
  let metrics : QueryMetrics = {
    work: active_state.work,
    max_depth: active_state.max_depth,
    max_time_magnitude: active_state.max_time_magnitude,
  }
  (result, Some(metrics))
}
