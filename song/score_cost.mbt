///|
/// Of those that are only looked up too. No query has more notes at one time than it makes,
/// even when it leaves all of them out.
const NOTE_LIMIT : Int32 = @build.NOTE_LIMIT

///|
const SCORE_WORDS : Int32 = 131072

///|
const SCORE_COMPARE_WORDS : Int32 = 524288

///|
#internal(mini_lowering)
const COST_LIMIT : Int32 = @build.COST_LIMIT

///|
using @build {
  type Amount,
  type Cost,
  type ScoreCost,
  type TimeBounds,
  type CostAnalyzer,
  empty_cost,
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
    BudgetExhausted(limit) => OverLimit(Exhausted(Construction, at~, limit~))
    NestingLimit(limit) => OverLimit(Nesting(limit~))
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
    error => raise cost_problem(error)
  }
}

///|
fn placement_grid(
  start_den : Int64,
  end_den : Int64,
  lap_den : Int64,
  section~ : String,
) -> Int64 raise SongProblem {
  @build.placement_grid(start_den, end_den, lap_den) catch {
    error => raise cost_problem(error, section~)
  }
}

///|
fn cost_analyzer(image : @layout.ScoreImage) -> CostAnalyzer {
  CostAnalyzer(image, budget=CONSTRUCTION_LIMIT)
}

///|
fn cost_of_pattern(
  analyzer : CostAnalyzer,
  at : Int32,
  root~ : @layout.Node,
  route~ : @layout.Route,
  layers? : @layout.LayerPath,
  width~ : @time.Rational,
  time~ : TimeBounds,
) -> ScoreCost[Amount] raise SongProblem {
  analyzer.cost_of_pattern(root~, route~, layers?, width~, time~) catch {
    error => raise cost_problem(error, at~)
  }
}
