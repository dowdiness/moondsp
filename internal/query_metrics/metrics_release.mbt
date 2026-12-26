///|
pub fn enter_query(_ : @time.Span) -> Unit {

}

///|
pub fn leave_query(_ : Int32) -> Unit {

}

///|
pub fn count_fold_steps(_ : Int64) -> Unit {

}

///|
pub fn[A, E : Error] measure(
  action : () -> A raise E,
) -> (A, QueryMetrics) raise E {
  (action(), { work: 0L, max_depth: 0, max_time_magnitude: 0L, })
}
