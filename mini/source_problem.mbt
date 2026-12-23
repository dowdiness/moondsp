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
  /// Composite query work estimate (calls, returned events, and merge steps).
  QueryWork
  /// Recursive query evaluations in a single compiled audio-block query.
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
/// Section names are any quoted text, so they are escaped: the line breaks of
/// a budget report are only its own.
pub impl Show for BudgetSource with fn output(self, logger) {
  match self {
    Section(name~) => logger <+ "section \{name.escape()}"
    Layer(section=Some(section), name~) =>
      logger <+ "section \{section.escape()} (layer \{name.escape()})"
    Layer(section=None, name~) => logger <+ "layer \{name.escape()}"
    StackBranch(section=Some(section), index~) =>
      logger <+ "section \{section.escape()} (layer #\{index})"
    StackBranch(section=None, index~) => logger <+ "layer #\{index}"
    PoolFollowers(pool~) => logger <+ "pool \"\{pool}\" followers"
  }
}

///|
/// Measured usage against a playback budget, or `Overflow` when the figure
/// exceeded what the measurement can represent. A capped figure is never
/// reported as `Measured`.
#derive(Eq, Debug)
pub(all) enum BudgetUsage {
  Measured(Double)
  Overflow
}

///|
pub impl Compare for BudgetUsage with fn compare(self, other) {
  match (self, other) {
    (Overflow, Overflow) => 0
    (Overflow, Measured(_)) => 1
    (Measured(_), Overflow) => -1
    (Measured(a), Measured(b)) => a.compare(b)
  }
}

///|
fn BudgetUsage::from_double(value : Double) -> BudgetUsage {
  if value.is_nan() || value.is_inf() {
    Overflow
  } else {
    Measured(value)
  }
}

///|
pub impl Add for BudgetUsage with fn add(self, other) {
  match (self, other) {
    (Overflow, _) | (_, Overflow) => Overflow
    (Measured(a), Measured(b)) => BudgetUsage::from_double(a + b)
  }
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
pub impl @json.ToJson for BudgetShare with fn to_json(self) {
  let fields : Map[String, Json] = match self.source {
    Section(name~) => { "kind": "section", "section": Json::string(name) }
    Layer(section~, name~) => {
      let map : Map[String, Json] = {
        "kind": "layer",
        "layer": Json::string(name),
      }
      if section is Some(section) {
        map["section"] = Json::string(section)
      }
      map
    }
    StackBranch(section~, index~) => {
      let map : Map[String, Json] = {
        "kind": "stack-branch",
        "index": Json::number(index.to_double()),
      }
      if section is Some(section) {
        map["section"] = Json::string(section)
      }
      map
    }
    PoolFollowers(pool~) =>
      { "kind": "pool-followers", "pool": Json::string(pool) }
  }
  match self.usage {
    Measured(used) if !used.is_inf() && !used.is_nan() =>
      fields["used"] = Json::number(used)
    Measured(_) | Overflow => ()
  }
  Json::object(fields)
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
/// Where the window falls, for a person: `in cycles 0..4`, or `around cycle
/// 80` for a block that crosses its start. Fractional ends widen to whole
/// cycles; `to_json` keeps the exact ones.
pub impl Show for CycleWindow with fn output(self, logger) {
  let first = self.start.floor()
  let last = if self.end.den == 1L {
    self.end.num
  } else {
    self.end.floor() + 1L
  }
  let is_short = self.end.checked_sub(self.start) is Some(length) &&
    length < @time.Rational::from_int(1)
  let is_whole = self.start.den == 1L && self.end.den == 1L
  if !is_whole && last - first <= 1L {
    logger <+ "in cycle \{first}"
  } else if last - first == 2L && is_short {
    logger <+ "around cycle \{first + 1L}"
  } else {
    logger <+ "in cycles \{first}..\{last}"
  }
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
  /// Top contributors sorted by usage descending (empty when unattributed).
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
    QueryWork => "query work"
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
    QueryWork => "query-work"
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
pub impl @json.ToJson for PlaybackBudget with fn to_json(self) {
  Json::string(self.slug())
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
pub impl Show for BudgetExceeded with fn output(self, logger) {
  match self.heaviest[:] {
    [only] => logger.write_object(only.source)
    _ =>
      logger.write_string(
        match self.window {
          Some(_) => "playback arrangement"
          None => "playback source"
        },
      )
  }
  let limit_text = format_bound_number(self.limit)
  logger
  ..write_string(" exceeds ")
  ..write_object(self.budget)
  .write_string(" (")
  match self.usage {
    Measured(used) => {
      logger
      ..write_string(format_bound_number(used))
      ..write_string(" / ")
      .write_string(limit_text)
      if format_ratio(used, self.limit) is Some(ratio) {
        logger..write_string(", ").write_string(ratio)
      }
    }
    Overflow =>
      logger..write_string("overflow, limit ").write_string(limit_text)
  }
  logger.write_char(')')
  if self.window is Some(window) {
    logger..write_char(' ').write_object(window)
  }
  match self.heaviest[:] {
    [] | [_] => ()
    [primary, .. others] => {
      logger.write_string("\n  heaviest contributors:")
      fn write_share(share : BudgetShare) -> Unit {
        logger
        ..write_string("\n    - ")
        ..write_object(share.source)
        .write_string(": ")
        match share.usage {
          Measured(used) => logger.write_string(format_bound_number(used))
          Overflow => logger.write_string("overflow")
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
pub extend BudgetExceeded with Show::{to_string}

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
        PlaybackBudget(detail) => detail.to_string()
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
