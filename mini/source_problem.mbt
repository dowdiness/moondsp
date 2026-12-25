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
/// A limit that a score spends some of, before it is refused.
#non_exhaustive
#derive(Eq, Hash, Debug)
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
  /// UTF-16 code units of the source.
  TextLength
  /// Occurrences and gaps of a song.
  SongParts
  /// Visits when lowering and measuring the score.
  Construction
  /// Members and words of the compiled score.
  CompiledSize
}

///|
/// What in the score spends some of a budget.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum BudgetSource {
  /// Whole song section contribution (when no single layer is attributed).
  Section(name~ : String)
  /// Named `let` binding layer, optionally inside a song section.
  Layer(section~ : String?, name~ : String)
  /// A line of a pattern, by its number in the source.
  Line(Int32)
  /// Unnamed top-level stack branch (1-based `index`), optionally inside a section.
  StackBranch(section~ : String?, index~ : Int32)
  /// Continuous-control follower reads reserved for a voice pool.
  PoolFollowers(pool~ : String)
}

///|
/// Named as a report's tables name them, such as `arp in chorus`.
pub impl Show for BudgetSource with fn output(self, logger) {
  match self {
    Section(name~) => logger <+ "section \{name}"
    Layer(section~, name~) => logger <+ "\{name}\{within(section)}"
    Line(number) => logger <+ "line \{number}"
    StackBranch(section~, index~) =>
      logger <+ "stack item \{index}\{within(section)}"
    PoolFollowers(pool~) => logger <+ "signals on held \{pool} notes"
  }
}

///|
fn within(section : String?) -> String {
  match section {
    Some(name) => " in \{name}"
    None => ""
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
/// How much of a budget one source spends.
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
/// What a score spends of one budget at its most demanding, whether that
/// refuses it or not.
#derive(Eq, Debug)
pub struct BudgetUse {
  budget : PlaybackBudget
  usage : BudgetUsage
  /// Maximum allowed value for `budget`.
  limit : Double
  /// Peak cycle window in an arrangement, when applicable.
  window : @time.Span?
  /// Top contributors sorted by usage descending (empty when unattributed).
  heaviest : ReadOnlyArray[BudgetShare]
}

///|
/// How much of the budget is used, 1 at the limit.
pub fn BudgetUse::ratio(self : BudgetUse) -> Double {
  self.usage.ratio(self.limit)
}

///|
pub fn BudgetUse::BudgetUse(
  budget~ : PlaybackBudget,
  usage~ : BudgetUsage,
  limit~ : Double,
  window? : @time.Span,
  heaviest~ : ReadOnlyArray[BudgetShare] = [],
) -> BudgetUse {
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
  PlaybackBudget(BudgetUse)
  EntryPeriod
  /// More than 128 song occurrences and gaps.
  Occurrences
  /// A Euclidean rhythm over 128 steps.
  EuclideanSteps
  /// A notation projection over 256 source nodes.
  NotationNodes
  /// Score VM compile-time nesting or capacity limit.
  VmBudget(@score.VmCompileError)
}

///|
/// The budget it bounds. The rest are rules that a score keeps or breaks.
pub fn SourceLimit::budget(self : SourceLimit) -> PlaybackBudget? {
  match self {
    PlaybackBudget(detail) => Some(detail.budget)
    Length => Some(TextLength)
    ConstructionWork(_) => Some(Construction)
    ScoreCapacity(_) => Some(CompiledSize)
    Occurrences => Some(SongParts)
    Nesting(_) | EntryPeriod | EuclideanSteps | NotationNodes | VmBudget(_) =>
      None
  }
}

///|
/// What the author would call it.
pub fn PlaybackBudget::label(self : PlaybackBudget) -> String {
  match self {
    EventsPerBlock => "notes at once"
    QueryWork => "pattern work"
    QueryCalls => "pattern lookups"
    EmittedRows => "note copies"
    BlockReads => "control reads"
    QueryPasses => "pattern steps"
    QueryDepth => "nesting"
    TimePrecision => "time precision"
    TextLength => "text"
    SongParts => "parts"
    Construction => "notation"
    CompiledSize => "compiled size"
  }
}

///|
/// How the author can spend less of it.
pub fn PlaybackBudget::advice(self : PlaybackBudget) -> String {
  match self {
    EventsPerBlock => "let fewer notes start together"
    BlockReads =>
      "use fewer controls such as .gain and .lpf, or fewer notes at once"
    QueryWork | QueryCalls | QueryPasses =>
      "play fewer layers together, or transform them less"
    EmittedRows => "let fewer notes start together, or lower .ply"
    QueryDepth => "put fewer transforms and lets inside one another"
    TimePrecision => "divide time into simpler fractions"
    TextLength => "shorten the source"
    SongParts => "use fewer parts"
    Construction =>
      "write fewer notes and transforms, counting each use of a let"
    CompiledSize => "use fewer parts, or fewer layers in each"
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
/// Where most of it is spent. A window far shorter than a cycle is a moment,
/// mostly one where two parts meet.
fn format_cycle_window(window : @time.Span) -> String {
  let (start, end) = (window.start.to_double(), window.end.to_double())
  if end - start < 0.1 {
    let hundredths = ((start + end) * 50.0).round() / 100.0
    "around cycle \{hundredths}"
  } else {
    "in cycles \{window.start.floor()}..\{window.end.ceil()}"
  }
}

///|
/// The most demanding stretch, such as `in cycles 12..20`. A pattern has none.
pub fn BudgetUse::place(self : BudgetUse) -> String? {
  self.window.map(format_cycle_window)
}

///|
/// The share of the limit that `figures` shows.
pub fn BudgetUse::percent(self : BudgetUse) -> String {
  let shown = match self.usage {
    Measured(used) => Measured(used.ceil())
    Overflow => Overflow
  }
  shown.percent(self.limit)
}

///|
/// Rounded down, so that nothing reads 100% before it is.
fn BudgetUsage::percent(self : BudgetUsage, limit : Double) -> String {
  match self {
    Measured(used) => {
      let percent = (used * 100.0 / limit).floor()
      if percent == 0.0 {
        "under 1%"
      } else {
        "\{format_bound_number(percent)}%"
      }
    }
    Overflow => "overflow"
  }
}

///|
/// The figures, such as `7116 of 8192`.
pub fn BudgetUse::figures(self : BudgetUse) -> String {
  let limit = format_bound_number(self.limit)
  match self.usage {
    Measured(used) => "\{format_bound_number(used)} of \{limit}"
    Overflow => "overflow, limit \{limit}"
  }
}

///|
/// A line for each of the `most` heaviest sources, with its share of the limit.
pub fn BudgetUse::contributors(
  self : BudgetUse,
  most~ : Int32,
) -> Array[String] {
  let shares = [
    for share in self.heaviest.iter().take(most) => {
      ("\{share.source}", share.usage.percent(self.limit))
    }
  ]
  let widest = column => {
    shares.iter().map(column).map(String::length).fold(init=0, Int32::max)
  }
  let (names, figures) = (widest(s => s.0), widest(s => s.1))
  [
    for share in shares => {
      "    \{share.0.pad_end(names, ' ')}  \{share.1.pad_start(figures, ' ')}"
    }
  ]
}

///|
/// What is over its limit, then each source when there are several.
pub fn BudgetUse::refusal_lines(self : BudgetUse) -> Array[String] {
  let subject = match self.heaviest[:] {
    [only] => "\{only.source}"
    _ => "the score"
  }
  let percent = if self.usage is Measured(_) {
    ", \{self.percent()}"
  } else {
    ""
  }
  let place = match self.place() {
    Some(place) => " \{place}"
    None => ""
  }
  let lines = [
    "\{subject} is over the limit for \{self.budget} (\{self.figures()}\{percent})\{place}",
  ]
  if self.heaviest.length() > 1 {
    lines.push("  The largest shares come from:")
    lines.append(self.contributors(most=MAX_HEAVIEST_SHARES))
  }
  lines
}

///|
pub impl Show for BudgetUse with fn output(self, logger) {
  logger.write_string(self.refusal_lines().join("\n"))
}

///|
pub extend BudgetUse with Show::{to_string}

///|
/// What the author reads; a mistake's position is reported separately.
pub fn SourceProblem::message(self : SourceProblem) -> String {
  match self {
    Mistake(_, message) | Internal(message) => message
    OverLimit(limit) =>
      match limit {
        Length =>
          "the score is over the limit for text (\{MAX_SOURCE_LENGTH} characters)"
        Nesting(depth) => "source exceeds nesting depth \{depth}"
        ConstructionWork(at) =>
          "position \{at}: the score is over the limit for notation (\{CONSTRUCTION_LIMIT} steps to build)"
        ScoreCapacity(at) =>
          "position \{at}: the score is over the limit for compiled size"
        PlaybackBudget(detail) => detail.to_string()
        EntryPeriod =>
          "pattern repeats only after more than \{@pattern.MAX_PERIOD} cycles"
        Occurrences =>
          "the score is over the limit for parts (\{PLAYBACK_OCCURRENCE_LIMIT}, counting gaps)"
        EuclideanSteps => "Euclidean rhythm exceeds \{@rhythm.MAX_STEPS} steps"
        NotationNodes => "notation projection exceeds 256 source nodes"
        VmBudget(error) => "\{error}"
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
