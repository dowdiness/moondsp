///|
/// Includes temporary structure and voice rows. No query needs more live rows
/// than the number of atoms it emits, even when a filter discards everything.
const SCORE_ROWS : Int32 = @build.SCORE_ROWS

///|
const SCORE_WORDS : Int32 = 16384

///|
const SCORE_COMPARE_WORDS : Int32 = 32768

///|
#internal(mini_lowering)
pub const COST_LIMIT : Int32 = @build.COST_LIMIT

///|

///|
using @build {
  type Amount,
  type Cost,
  type ScoreCost,
  type ClockPath,
  type CostWitness,
  empty_cost,
}

///|
fn score_fraction(w : FixedArray[Int32], p : Int32) -> @time.Rational {
  @time.Rational(score_i64(w, p), score_i64(w, p + 2))
}

///|
/// The figure to report. A saturated one is not a measurement.
fn cost_usage(cost : Cost) -> BudgetUsage {
  match cost.raw() {
    @build.COST_LIMIT..<_ => Overflow
    n => Measured(n.to_double())
  }
}

///|
fn cost_problem(
  err : @build.CostError,
  at~ : Int32 = 0,
  section? : String,
) -> SongProblem {
  match err {
    BudgetExhausted => OverLimit(Exhausted(Construction, at))
    NestingLimit(limit) => OverLimit(Nesting(limit))
    MagnitudeLimit(used) =>
      magnitude_limit_error(
        used?,
        source?=section.map(name => BudgetSource::Section(name~)),
      )
  }
}

///|
fn common_grid(a : Int64, b : Int64) -> Int64 raise SongProblem {
  @build.common_grid(a, b) catch {
    e => raise cost_problem(e)
  }
}

///|
/// Only one occurrence, and one lap if the song repeats, participate in
/// converting a tick to local time. Independent parts never share a grid.
#internal(mini_lowering)
pub fn placement_grid(
  start_den : Int64,
  end_den : Int64,
  repeat_den : Int64,
  section? : String,
) -> Int64 raise SongProblem {
  @build.placement_grid(start_den, end_den, repeat_den) catch {
    e => raise cost_problem(e, section?)
  }
}

///|
fn clock_path_scaled(
  path : ClockPath,
  n : Int64,
  d : Int64,
) -> ClockPath raise SongProblem {
  path.scaled(num=n, den=d) catch {
    e => raise cost_problem(e)
  }
}

///|
fn new_witness(words : FixedArray[Int32]) -> CostWitness {
  @build.CostWitness(
    words,
    depth_limit=PLAYBACK_DEPTH_LIMIT,
    construction_limit=CONSTRUCTION_LIMIT,
  )
}

///|
fn query_cost(
  witness : CostWitness,
  at : Int32,
  root~ : Int32,
  choice~ : Int32 = 0,
  width~ : @time.Rational,
  clock~ : ClockPath,
) -> ScoreCost[Amount] raise SongProblem {
  witness.query(root~, choice~, width~, clock~) catch {
    e => raise cost_problem(e, at~)
  }
}
