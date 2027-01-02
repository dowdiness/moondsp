///|
/// Default shared stereo delay settings when a song declares no `delay(...)`.
pub const DEFAULT_DELAY_LEFT_BEATS : Double = 0.75

///|
pub const DEFAULT_DELAY_RIGHT_BEATS : Double = 1.0

///|
pub const DEFAULT_DELAY_FEEDBACK : Double = 0.42

///|
pub const DEFAULT_DELAY_DAMPING : Double = 0.35

///|
/// Authored shared stereo delay settings (beat-synced, in beats).
#valtype
#derive(Eq, Debug)
pub struct DelayConfig {
  left_beats : Double
  right_beats : Double
  feedback : Double
  damping : Double
}

///|
pub fn DelayConfig::DelayConfig(
  left_beats~ : Double = DEFAULT_DELAY_LEFT_BEATS,
  right_beats~ : Double = DEFAULT_DELAY_RIGHT_BEATS,
  feedback~ : Double = DEFAULT_DELAY_FEEDBACK,
  damping~ : Double = DEFAULT_DELAY_DAMPING,
) -> DelayConfig raise SongProblem {
  guard !left_beats.is_nan() && !left_beats.is_inf() && left_beats > 0.0 else {
    raise Invalid(
      None,
      "delay() requires a finite positive left_beats, got \{left_beats}",
    )
  }
  guard !right_beats.is_nan() && !right_beats.is_inf() && right_beats > 0.0 else {
    raise Invalid(
      None,
      "delay() requires a finite positive right_beats, got \{right_beats}",
    )
  }
  guard feedback >= 0.0 && feedback <= 0.95 else {
    raise Invalid(
      None,
      "delay() requires feedback between 0 and 0.95, got \{feedback}",
    )
  }
  guard damping >= 0.0 && damping <= 0.95 else {
    raise Invalid(
      None,
      "delay() requires damping between 0 and 0.95, got \{damping}",
    )
  }
  { left_beats, right_beats, feedback, damping, }
}

///|
pub fn DelayConfig::default() -> DelayConfig {
  {
    left_beats: DEFAULT_DELAY_LEFT_BEATS,
    right_beats: DEFAULT_DELAY_RIGHT_BEATS,
    feedback: DEFAULT_DELAY_FEEDBACK,
    damping: DEFAULT_DELAY_DAMPING,
  }
}

///|
/// Default master bus saturation and compression settings (bypass).
pub const DEFAULT_MASTER_DRIVE : Double = 0.0

///|
pub const DEFAULT_MASTER_COMPRESSION : Double = 0.0

///|
/// Authored master bus dynamics settings (`[0.0, 1.0]`).
#valtype
#derive(Eq, Debug)
pub struct MasterConfig {
  drive : Double
  compression : Double
}

///|
pub fn MasterConfig::MasterConfig(
  drive~ : Double = DEFAULT_MASTER_DRIVE,
  compression~ : Double = DEFAULT_MASTER_COMPRESSION,
) -> MasterConfig raise SongProblem {
  guard drive >= 0.0 && drive <= 1.0 else {
    raise Invalid(None, "master() requires drive between 0 and 1, got \{drive}")
  }
  guard compression >= 0.0 && compression <= 1.0 else {
    raise Invalid(
      None,
      "master() requires compression between 0 and 1, got \{compression}",
    )
  }
  { drive, compression, }
}

///|
pub fn MasterConfig::default() -> MasterConfig {
  { drive: DEFAULT_MASTER_DRIVE, compression: DEFAULT_MASTER_COMPRESSION, }
}

///|
pub fn MasterConfig::is_transparent(self : MasterConfig) -> Bool {
  self.drive == 0.0 && self.compression == 0.0
}

///|
/// The layout of a song before any transport is attached.
#derive(Eq, Debug)
pub(all) enum ScoreLayout {
  Loop
  Song(@time.Rational, repeat~ : Bool)
}

///|
/// Device-independent musical and mix metadata for a playable `Song`.
pub struct SongInfo {
  layout : ScoreLayout
  /// How a looping pattern repeats, when known. `None` for an arrangement.
  repeat : @pattern.Repeat?
  bpm : Double
  delay : DelayConfig
  master : MasterConfig
  /// Distinct sample waveforms heard by this song, in source order.
  samples : ReadOnlyArray[@palette.Sample]
}

///|
#internal(mini_lowering)
pub fn SongInfo::from_parts(
  layout~ : ScoreLayout,
  repeat~ : @pattern.Repeat?,
  bpm~ : Double,
  delay~ : DelayConfig,
  master~ : MasterConfig,
  samples~ : ReadOnlyArray[@palette.Sample],
) -> SongInfo {
  { layout, repeat, bpm, delay, master, samples, }
}

///|
pub fn SongInfo::end(self : SongInfo) -> @time.Rational? {
  match self.layout {
    Song(duration, repeat=false) => Some(duration)
    _ => None
  }
}

///|
/// Reconstruct playback metadata from a compiled score produced in another
/// instance (for example, an AudioWorklet receiving a compiled word buffer).
#internal(two_instances)
pub fn SongInfo::from_output(
  output : @compiled.Output,
  samples : ReadOnlyArray[@palette.Sample],
) -> SongInfo {
  let (program, _, _) = @compiled.unpack(output)
  let setting = index => @build.written_setting(program, index)
  {
    layout: match @build.song_duration(program) {
      Some(duration) =>
        Song(duration, repeat=@build.finite_end(program) is None)
      None => Loop
    },
    repeat: None,
    bpm: @build.tempo(program).bpm(),
    delay: {
      left_beats: setting(0),
      right_beats: setting(1),
      feedback: setting(2),
      damping: setting(3),
    },
    master: { drive: setting(4), compression: setting(5), },
    samples,
  }
}

///|
/// A playback or compilation budget limit that prevented a song from being built
/// or admitted for playback.
#derive(Eq, Debug)
pub(all) enum SongLimit {
  /// A playback budget with measured usage and heaviest contributors.
  Budget(BudgetUse)
  /// A compilation or construction budget ran out at source offset `at` (`0` for programmatic songs),
  /// before all was counted.
  Exhausted(PlaybackBudget, at~ : Int32, limit~ : Int32)
  /// Brackets, calls, or patterns nested deeper than this.
  Nesting(limit~ : Int32)
  /// A looping pattern repeats only after more than `@pattern.MAX_PERIOD` cycles.
  EntryPeriod
}

///|
/// Why a song could not be lowered or compiled for playback.
#derive(Eq, Debug)
pub(all) suberror SongProblem {
  /// Invalid musical configuration, catalog mismatch, or effect placement (with optional UTF-16 source offset).
  Invalid(Int32?, String)
  /// A compilation or playback budget limit was exceeded.
  OverLimit(SongLimit)
  /// Internal compiler invariant failure.
  Internal(String)
}

///|
pub fn SongLimit::message(self : SongLimit) -> String {
  match self {
    Budget(use_) => "\{use_}"
    Exhausted(budget, limit~, ..) =>
      "the score is over the limit for \{budget} (more than \{limit})"
    Nesting(limit~) => "source exceeds nesting depth \{limit}"
    EntryPeriod =>
      "pattern repeats only after more than \{@pattern.MAX_PERIOD} cycles"
  }
}

///|
pub fn SongProblem::message(self : SongProblem) -> String {
  match self {
    Invalid(_, message) | Internal(message) => message
    OverLimit(limit) => limit.message()
  }
}

///|
pub impl Show for SongProblem with fn output(self, logger) {
  if self is Invalid(Some(at), _) {
    logger.write_string("position \{at}: ")
  }
  logger.write_string(self.message())
}

///|
pub extend SongProblem with Show::{to_string}

///|
/// How two branches of a stack relate for effect placement.
#internal(mini_lowering)
#derive(Eq, Debug)
pub(all) enum StackSides {
  Apart
  Joined
}

///|
/// Source identity for a stack expression lowered from text.
#internal(mini_lowering)
pub(all) struct WrittenStack {
  id : Int32
  sides : StackSides
}

///|
/// Reference identity metadata lowered from text `let` bindings.
#internal(mini_lowering)
pub(all) struct ReferenceOrigin {
  reference : @identity.ReferenceId
  binding : @identity.ReferenceBindingId
  definition : @identity.DefinitionId
}

///|
/// A value in the brackets of an effect after a pattern.
#internal(mini_lowering)
pub(all) struct EffectArg {
  tree : @score.PatternTree[@score.ControlInput]
  as_known : @palette.EffectValue
}

///|
/// One call of an effect after a pattern in Mini source.
#internal(mini_lowering)
pub(all) struct EffectCall {
  atom : @identity.SourceAtomId
  name : String
  effect : Int32
  at : Int32
  values : Array[EffectArg]
}

///|
/// Lookup key for a 1-based branch inside a written stack.
#internal(mini_lowering)
#valtype
#derive(Eq, Hash)
pub(all) struct BranchKey {
  stack_id : Int32
  branch_index : Int32
}

///|
/// Source attribution for a stack branch in text.
#internal(mini_lowering)
pub(all) struct BranchLabel {
  line : Int32
  column : Int32
  name : String
}

///|
/// Source position and optional identity atom of a control signal.
#internal(mini_lowering)
#valtype
pub(all) struct SignalOrigin {
  at : Int32
  atom : @identity.SourceAtomId?
}

///|
/// A pattern expression paired with its UTF-16 source offset.
#internal(mini_lowering)
#valtype
pub(all) struct LocatedExpr {
  expr : @score.PatternExpr
  at : Int32
}

///|
/// Source attribution for a `let` definition in text.
#internal(mini_lowering)
#valtype
pub(all) struct DefinitionLabel {
  name : String
  line : Int32?
}

///|
/// Source label for a node in a cost-step chain extracted from Mini text.
#internal(mini_lowering)
#valtype
pub(all) struct CostStepLabel {
  position : StepPosition
  code : String
}

///|
/// Continuation from a cost-step node toward its child or stack branches.
#internal(mini_lowering)
pub(all) enum StepNext {
  End
  Chain(CostStepNode)
  Branches(ReadOnlyArray[CostStepNode])
}

///|
/// Pure, text-free DAG node for explaining how a score's cost adds up across
/// method calls and stack branches, without retaining source text or ASTs.
#internal(mini_lowering)
pub(all) struct CostStepNode {
  expr : @score.PatternExpr
  label : CostStepLabel?
  next : StepNext
}

///|
/// Source attribution table carried by a `Song` so budget diagnostics can name
/// definitions, sections, stack branches, and cost steps without `song/`
/// depending on `mini/` or retaining source text and ASTs.
#internal(mini_lowering)
pub(all) enum OriginTable {
  Programmatic(section_names~ : ReadOnlyArray[String])
  Text(
    definitions~ : Map[Int64, DefinitionLabel],
    section_names~ : ReadOnlyArray[String],
    branches~ : Map[BranchKey, BranchLabel],
    step_roots~ : Map[String?, CostStepNode],
  )
}

///|
fn OriginTable::section_names(self : OriginTable) -> ReadOnlyArray[String] {
  match self {
    Programmatic(section_names~) | Text(section_names~, ..) => section_names
  }
}

///|
/// Source-identity tables passed by `mini/` when building a `Song` from text.
#internal(mini_lowering)
pub(all) struct SourceMap {
  epoch : Int64
  body_at : Int32
  expr_pos : Map[@score.PatternExpr, Int32]
  leaf_atoms : Map[@score.PatternExpr, @identity.SourceAtomId]
  frame_atoms : Map[@score.PatternExpr, @identity.SourceFrameId]
  stacks : Map[@score.PatternExpr, WrittenStack]
  ref_edges : Map[@score.PatternExpr, ReferenceOrigin]
  effects : Map[@score.PatternExpr, EffectCall]
  signals : Map[@score.PatternExpr, SignalOrigin]
  origins : OriginTable
}

///|
/// Internal signal descriptor for `ScoreWriter`.
priv struct MiniSignal {
  shape : @score.SignalShape
  low : Double
  high : Double
  rate : @pattern.TimeScale
}

///|
fn MiniSignal::signature(self : MiniSignal) -> String {
  let rate = self.rate.factor
  "\{self.shape.name()}:\{self.low}:\{self.high}:\{rate.numerator}:\{rate.denominator}"
}

///|
fn signal_shape_code(shape : @score.SignalShape) -> Int32 {
  match shape {
    Ramp => @layout.RAMP
    Sine => @layout.SINE
    Cosine => @layout.COSINE
    Saw => @layout.SAW
    InverseSaw => @layout.ISAW
    Triangle => @layout.TRI
    Square => @layout.SQUARE
  }
}

///|
/// How many visits a score may take to lower, and again to measure. `mini/` shares it.
pub const CONSTRUCTION_LIMIT : Int32 = 262144

///|
pub const MAX_EVENTS_PER_QUERY : Int32 = 2048

///|
pub const PLAYBACK_DEPTH_LIMIT : Int32 = @build.DEPTH_LIMIT

///|
/// How many nodes a block may visit to find its notes, and how often it may go through
/// one again. That of a block at 1000 BPM is counted, which has 8 times as much as one at
/// 125 BPM: docs/performance/2027-01-02-looser-limits.md.
pub const PLAYBACK_VISIT_LIMIT : Double = 28000.0

///|
const PLAYBACK_OCCURRENCE_LIMIT : Int32 = 1024

///|
/// How deep what is written calls itself. JavaScript gives up before 510.
const PATTERN_EXPR_MAX_DEPTH : Int32 = 256

///|
fn add_visits(total : Int32, added : Int32) -> Int32 {
  let max = 0x7fff_ffff
  if added > max - total {
    max
  } else {
    total + added
  }
}

///|
const FINEST_GRID : Int64 = @build.FINEST_GRID

///|
let playback_magnitude_limit : Double = FINEST_GRID.to_double()

///|
fn single_share(
  usage : BudgetUsage,
  source : BudgetSource?,
) -> ReadOnlyArray[BudgetShare] {
  match source {
    Some(source) => [BudgetShare(source~, usage~)]
    None => []
  }
}

///|
#internal(mini_lowering)
pub fn magnitude_limit_error(
  used? : Double,
  source? : BudgetSource,
) -> SongProblem {
  let usage = match used {
    Some(value) => BudgetUsage::from_double(value)
    None => Overflow
  }
  OverLimit(
    Budget(
      BudgetUse(
        budget=TimePrecision,
        usage~,
        limit=playback_magnitude_limit,
        heaviest=single_share(usage, source),
      ),
    ),
  )
}

///|
#internal(mini_lowering)
pub fn check_part_limit(count : Int32) -> Spending raise SongProblem {
  let parts = Spending::counted(SongParts, count, PLAYBACK_OCCURRENCE_LIMIT)
  refuse_over([parts])
  parts
}

///|
const MAX_HEAVIEST_SHARES : Int32 = 5

///|
/// Top contributors sorted by usage descending, capped at 5.
fn top_heaviest(shares : Array[BudgetShare]) -> ReadOnlyArray[BudgetShare] {
  if shares.is_empty() {
    return []
  }
  let merged : Map[BudgetSource, BudgetUsage] = Map([])
  for share in shares {
    merged[share.source] = match merged.get(share.source) {
      Some(prev) => prev + share.usage
      None => share.usage
    }
  }
  let items : Array[BudgetShare] = [
    for source, usage in merged if !(usage is Measured(used) && used <= 0.0) => {
      BudgetShare(source~, usage~)
    }
  ]
  items.sort_by((a, b) => {
    let cmp = Compare::compare(b.usage, a.usage)
    if cmp != 0 {
      cmp
    } else {
      Compare::compare(a.source, b.source)
    }
  })
  ReadOnlyArray::from_array(items[:items.length().min(MAX_HEAVIEST_SHARES)])
}
