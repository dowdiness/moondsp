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
  repeat : @pattern.Repeat?
  bpm : Double
  delay : DelayConfig
  master : MasterConfig
  samples : Array[@palette.Sample]
}

///|
#internal(mini_lowering)
pub fn SongInfo::from_parts(
  layout~ : ScoreLayout,
  repeat~ : @pattern.Repeat?,
  bpm~ : Double,
  delay~ : DelayConfig,
  master~ : MasterConfig,
  samples~ : Array[@palette.Sample],
) -> SongInfo {
  { layout, repeat, bpm, delay, master, samples, }
}

///|
pub fn SongInfo::layout(self : SongInfo) -> ScoreLayout {
  self.layout
}

///|
pub fn SongInfo::end(self : SongInfo) -> @time.Rational? {
  match self.layout {
    Song(duration, repeat=false) => Some(duration)
    _ => None
  }
}

///|
/// How a looping pattern repeats, when known. `None` for an arrangement.
pub fn SongInfo::repeat(self : SongInfo) -> @pattern.Repeat? {
  self.repeat
}

///|
pub fn SongInfo::bpm(self : SongInfo) -> Double {
  self.bpm
}

///|
pub fn SongInfo::delay(self : SongInfo) -> DelayConfig {
  self.delay
}

///|
pub fn SongInfo::master(self : SongInfo) -> MasterConfig {
  self.master
}

///|
/// Distinct sample waveforms heard by this song, in source order.
pub fn SongInfo::samples(self : SongInfo) -> ArrayView[@palette.Sample] {
  self.samples[:]
}

///|
/// Reconstruct playback metadata from a compiled score produced in another
/// instance (for example, an AudioWorklet receiving a compiled word buffer).
#internal(two_instances)
pub fn SongInfo::of_output(
  output : @compiled.Output,
  samples : Array[@palette.Sample],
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
  /// A compilation or construction budget ran out at source offset `Int32` (`0` for programmatic songs).
  Exhausted(PlaybackBudget, Int32)
  /// Pattern nesting depth exceeded the limit at source offset `Int32`.
  Nesting(Int32)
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
pub fn SongProblem::message(self : SongProblem) -> String {
  match self {
    Invalid(_, message) | Internal(message) => message
    OverLimit(limit) =>
      match limit {
        Budget(use_) => "\{use_}"
        Exhausted(budget, _) => "the score is over the limit for \{budget}"
        Nesting(depth) => "source exceeds nesting depth \{depth}"
        EntryPeriod =>
          "pattern repeats only after more than \{@pattern.MAX_PERIOD} cycles"
      }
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
/// One argument to an effect placed after a pattern.
#internal(mini_lowering)
pub(all) struct PlaceArg {
  tree : @score.PatternTree[@score.ControlInput]
  as_known : @palette.EffectValue
}

///|
/// One effect placed after a pattern, lowered from text.
#internal(mini_lowering)
pub(all) struct PlaceSpec {
  atom : @identity.SourceAtomId
  name : String
  effect : Int32
  at : Int32
  values : Array[PlaceArg]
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
/// Optional source-origin metadata passed by `mini/` when lowering text so
/// budget attribution can name definitions, sections, and stack branches
/// without `song/` depending on `mini/`.
#internal(mini_lowering)
pub(all) struct OriginTable {
  definition_names : Map[Int64, String]
  section_names : ReadOnlyArray[String]
  branches : Map[(Int32, Int32), BranchLabel]
  is_text : Bool
}

///|
fn OriginTable::empty(
  section_names~ : ReadOnlyArray[String] = [],
) -> OriginTable {
  {
    definition_names: Map([]),
    section_names,
    branches: Map([]),
    is_text: false,
  }
}

///|
/// Source-identity tables passed by `mini/` during Stage-1 lowering.
#internal(mini_lowering)
pub(all) struct LoweredText {
  epoch : Int64
  body_at : Int32
  expr_pos : Map[@score.PatternExpr, Int32]
  leaf_atoms : Map[@score.PatternExpr, @identity.SourceAtomId]
  frame_atoms : Map[@score.PatternExpr, @identity.SourceFrameId]
  stacks : Map[@score.PatternExpr, WrittenStack]
  ref_edges : Map[@score.PatternExpr, ReferenceOrigin]
  places : Map[@score.PatternExpr, PlaceSpec]
  signal_atoms : Map[
    @score.PatternExpr,
    (Int32, Int32, Int32, @identity.SourceAtomId?),
  ]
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
    Ramp => @build.RAMP
    Sine => @build.SINE
    Cosine => @build.COSINE
    Saw => @build.SAW
    InverseSaw => @build.ISAW
    Triangle => @build.TRI
    Square => @build.SQUARE
  }
}

///|
/// Construction limit and saturating visit counter shared with `mini/`.
pub const CONSTRUCTION_LIMIT : Int32 = 16384

///|
pub const MAX_EVENTS_PER_QUERY : Int32 = 256

///|
pub const PLAYBACK_DEPTH_LIMIT : Int32 = @build.DEPTH_LIMIT

///|
pub const PLAYBACK_WORK_LIMIT : Double = 3500.0

///|
const PLAYBACK_OCCURRENCE_LIMIT : Int32 = 128

///|
const PATTERN_EXPR_MAX_DEPTH : Int32 = 128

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
const SCORE_GROWTH : Int64 = @build.SCORE_GROWTH

///|
let playback_magnitude_limit : Double = SCORE_GROWTH.to_double()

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
