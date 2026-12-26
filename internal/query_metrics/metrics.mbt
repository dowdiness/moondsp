///|
/// Snapshot of query work, maximum nesting depth, and largest exact rational
/// time magnitude observed during a `measure` call (ADR-0039).
/// Populated only in debug builds; release builds return zeroed counters.
#derive(Eq, Debug)
pub(all) struct QueryMetrics {
  work : Int64
  max_depth : Int32
  max_time_magnitude : Int64
}
