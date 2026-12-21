///|
/// Why a source cannot be played, decided where the parser finds it.
#derive(Eq, Debug)
pub(all) suberror SourceProblem {
  /// The code is wrong at this UTF-16 offset into the whole source.
  Mistake(Int32, String)
  /// The code is valid but exceeds a capacity or evaluation limit.
  OverLimit(SourceLimit)
  /// The compiler broke one of its own invariants; the author cannot fix it.
  Internal(String)
}

///|
/// Which playback resource budget was exceeded.
#non_exhaustive
#derive(Eq, Debug)
pub(all) enum PlaybackBudget {
  /// Events emitted in a single audio-block query.
  EventsPerBlock
  /// Recursive query evaluations in a single audio-block query.
  QueryCalls
  /// Intermediate rows emitted in a single audio-block query.
  EmittedRows
  /// Total control-bus reads per block (onset queries plus active voice followers).
  BlockReads
  /// Post-query passes in a single audio-block query.
  QueryPasses
  /// Nested query call depth.
  QueryDepth
  /// Exact rational time denominator/numerator growth.
  TimePrecision
}

///|
/// Structured origin of one contribution to an exceeded playback budget.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum BudgetSource {
  /// Whole song section contribution (when no single layer is attributed).
  Section(name~ : String)
  /// Named `let` binding layer, optionally inside a song section.
  Layer(section~ : String?, name~ : String)
  /// Unnamed top-level stack branch (1-based `index`), optionally inside a section.
  StackBranch(section~ : String?, index~ : Int32)
  /// Continuous-control follower reads reserved for a voice pool.
  PoolFollowers(pool~ : String)
}

///|
pub impl Show for BudgetSource with fn output(self, logger) {
  match self {
    Section(name~) =>
      logger..write_string("section \"")..write_string(name).write_char('"')
    Layer(section=Some(section), name~) =>
      logger
      ..write_string("section \"")
      ..write_string(section)
      ..write_string("\" (layer \"")
      ..write_string(name)
      .write_string("\")")
    Layer(section=None, name~) =>
      logger..write_string("layer \"")..write_string(name).write_char('"')
    StackBranch(section=Some(section), index~) =>
      logger
      ..write_string("section \"")
      ..write_string(section)
      ..write_string("\" (layer #")
      ..write_object(index)
      .write_char(')')
    StackBranch(section=None, index~) =>
      logger..write_string("layer #").write_object(index)
    PoolFollowers(pool~) =>
      logger
      ..write_string("pool \"")
      ..write_string(pool)
      .write_string("\" followers")
  }
}

///|
/// Measured usage against a playback budget, or `Overflow` when exact-time
/// rational arithmetic exceeded `Int64`.
#derive(Eq, Debug)
pub(all) enum BudgetUsage {
  Measured(Double)
  Overflow
}

///|
/// One structured source's contribution to an exceeded playback budget.
#derive(Eq, Debug)
pub struct BudgetShare {
  source : BudgetSource
  usage : BudgetUsage
}

///|
pub fn BudgetShare::BudgetShare(
  source~ : BudgetSource,
  usage~ : BudgetUsage,
) -> BudgetShare {
  { source, usage, }
}

///|
/// A half-open cycle interval `[start, end)` where a budget peaked.
#derive(Eq, Debug)
pub struct CycleWindow {
  start : @time.Rational
  end : @time.Rational
}

///|
pub fn CycleWindow::CycleWindow(
  start~ : @time.Rational,
  end~ : @time.Rational,
) -> CycleWindow {
  { start, end, }
}

///|
pub fn CycleWindow::cycles(start : Int32, end : Int32) -> CycleWindow {
  {
    start: @time.Rational::from_int(start),
    end: @time.Rational::from_int(end),
  }
}

///|
pub impl Show for CycleWindow with fn output(self, logger) {
  logger
  ..write_string(format_cycle(self.start))
  ..write_string("..")
  .write_string(format_cycle(self.end))
}

///|
pub impl @json.ToJson for CycleWindow with fn to_json(self) {
  {
    "start": Json::string(format_cycle(self.start)),
    "end": Json::string(format_cycle(self.end)),
  }
}

///|
/// Diagnostic detail when a pattern or arrangement exceeds a playback budget.
#derive(Eq, Debug)
pub struct BudgetExceeded {
  budget : PlaybackBudget
  usage : BudgetUsage
  /// Maximum allowed value for `budget`.
  limit : Double
  /// Peak cycle window in an arrangement, when applicable.
  window : CycleWindow?
  /// Top contributors sorted by `used` descending (empty when unattributed).
  heaviest : ReadOnlyArray[BudgetShare]
}

///|
pub fn BudgetExceeded::BudgetExceeded(
  budget~ : PlaybackBudget,
  usage~ : BudgetUsage,
  limit~ : Double,
  window? : CycleWindow,
  heaviest~ : ReadOnlyArray[BudgetShare] = [],
) -> BudgetExceeded {
  { budget, usage, limit, window, heaviest, }
}

///|
#derive(Eq, Debug)
pub(all) enum SourceLimit {
  /// More than 8192 UTF-16 code units.
  Length
  /// Brackets, calls, or transform chains nested deeper than this.
  Nesting(Int32)
  /// UTF-16 start of the expression that exhausted the construction budget.
  ConstructionWork(Int32)
  /// UTF-16 position of the first record that did not fit in the score slot.
  ScoreCapacity(Int32)
  /// A pattern or arrangement could make one query exceed a playback budget.
  PlaybackBudget(BudgetExceeded)
  EntryPeriod
  /// More than 128 song occurrences and gaps.
  Occurrences
  /// A Euclidean rhythm over 128 steps.
  EuclideanSteps
  /// A notation projection over 256 source nodes.
  NotationNodes
}

///|
pub fn PlaybackBudget::label(self : PlaybackBudget) -> String {
  match self {
    EventsPerBlock => "events per block"
    QueryCalls => "query calls"
    EmittedRows => "emitted rows"
    BlockReads => "block reads"
    QueryPasses => "query passes"
    QueryDepth => "query depth"
    TimePrecision => "time precision"
  }
}

///|
/// Stable kebab-case identifier for machine-readable output.
pub fn PlaybackBudget::slug(self : PlaybackBudget) -> String {
  match self {
    EventsPerBlock => "events-per-block"
    QueryCalls => "query-calls"
    EmittedRows => "emitted-rows"
    BlockReads => "block-reads"
    QueryPasses => "query-passes"
    QueryDepth => "query-depth"
    TimePrecision => "time-precision"
  }
}

///|
pub impl Show for PlaybackBudget with fn output(self, logger) {
  logger.write_string(self.label())
}

///|
fn format_bound_number(value : Double) -> String {
  if value.is_nan() || value.is_inf() || value >= 1.0e15 || value <= -1.0e15 {
    value.to_string()
  } else {
    value.ceil().to_int64().to_string()
  }
}

///|
fn format_ratio(used : Double, limit : Double) -> String? {
  if used.is_nan() ||
    used.is_inf() ||
    limit.is_nan() ||
    limit.is_inf() ||
    limit <= 0.0 {
    return None
  }
  let ratio = used / limit
  if !(ratio >= 1.0 && ratio < 1000.0) {
    return None
  }
  let tenths = (ratio * 10.0).round().to_int64()
  let whole = tenths / 10L
  let frac = tenths % 10L
  Some("\{whole}.\{frac}x")
}

///|
fn format_cycle(value : @time.Rational) -> String {
  if value.den == 1L {
    value.num.to_string()
  } else {
    "\{value.num}/\{value.den}"
  }
}

///|
fn write_budget_message(detail : BudgetExceeded, buf : StringBuilder) -> Unit {
  match detail.heaviest[:] {
    [only] => buf.write_object(only.source)
    _ =>
      buf.write_string(
        match detail.window {
          Some(_) => "playback arrangement"
          None => "playback source"
        },
      )
  }
  let limit_text = format_bound_number(detail.limit)
  buf..write_string(" exceeds ")..write_object(detail.budget).write_string(" (")
  match detail.usage {
    Measured(used) => {
      buf
      ..write_string(format_bound_number(used))
      ..write_string(" / ")
      .write_string(limit_text)
      if format_ratio(used, detail.limit) is Some(ratio) {
        buf..write_string(", ").write_string(ratio)
      }
    }
    Overflow => buf..write_string("overflow, limit ").write_string(limit_text)
  }
  buf.write_char(')')
  if detail.window is Some(window) {
    buf..write_string(" in cycles ").write_object(window)
  }
  match detail.heaviest[:] {
    [] | [_] => ()
    [primary, .. others] => {
      buf.write_string("\n  heaviest contributors:")
      fn write_share(share : BudgetShare) -> Unit {
        buf
        ..write_string("\n    - ")
        ..write_object(share.source)
        .write_string(": ")
        match share.usage {
          Measured(used) => buf.write_string(format_bound_number(used))
          Overflow => buf.write_string("overflow")
        }
      }
      write_share(primary)
      for other in others {
        write_share(other)
      }
    }
  }
}

///|
fn format_budget_message(detail : BudgetExceeded) -> String {
  let buf = StringBuilder()
  write_budget_message(detail, buf)
  buf.to_string()
}

///|
/// What the author reads; a mistake's position is reported separately.
pub fn SourceProblem::message(self : SourceProblem) -> String {
  match self {
    Mistake(_, message) | Internal(message) => message
    OverLimit(limit) =>
      match limit {
        Length => "playback source exceeds 8192 characters"
        Nesting(depth) => "source exceeds nesting depth \{depth}"
        ConstructionWork(at) =>
          "position \{at}: score construction exceeds \{CONSTRUCTION_LIMIT} work units"
        ScoreCapacity(at) =>
          "position \{at}: compiled score exceeds slot capacity"
        PlaybackBudget(detail) => format_budget_message(detail)
        EntryPeriod =>
          "pattern repeats only after more than \{@pattern.MAX_PERIOD} cycles"
        Occurrences =>
          "playback arrangement exceeds \{PLAYBACK_OCCURRENCE_LIMIT} occurrences"
        EuclideanSteps => "Euclidean rhythm exceeds \{@rhythm.MAX_STEPS} steps"
        NotationNodes => "notation projection exceeds 256 source nodes"
      }
  }
}

///|
/// Human-readable diagnostic text for callers that only display the problem.
pub impl Show for SourceProblem with fn output(self, logger) {
  match self {
    Mistake(at, message) => logger <+ "position \{at}: \{message}"
    _ => logger.write_string(self.message())
  }
}

///|
pub extend SourceProblem with Show::{to_string}

///|
/// An advisory notice about a valid source, positioned at a UTF-16 offset into
/// the whole source. Warnings do not refuse playback.
#derive(Eq, Debug)
pub struct SourceWarning {
  priv at : Int32
  priv detail : String
}

///|
fn SourceWarning::SourceWarning(at : Int32, detail : String) -> SourceWarning {
  { at, detail, }
}

///|
pub fn SourceWarning::at(self : SourceWarning) -> Int32 {
  self.at
}

///|
pub fn SourceWarning::message(self : SourceWarning) -> String {
  self.detail
}

///|
pub impl Show for SourceWarning with fn output(self, logger) {
  logger <+ "position \{self.at}: \{self.detail}"
}

///|
pub extend SourceWarning with Show::{to_string}
