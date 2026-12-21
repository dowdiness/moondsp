///|
/// Structural representation of a playable pattern, shared by programmatic
/// `@score` combinators and parsed Mini expressions so both lower through a
/// single IR without duplicate ASTs or text round-trips.

///|
/// Continuous control signal waveform shapes in `[0, 1]`. Every shape except
/// `Ramp` repeats each cycle; `Ramp` rises once over the first cycle after its
/// material enters and holds 0 before and 1 after.
#internal(score_compilation)
pub(all) enum SignalShape {
  Ramp
  Sine
  Cosine
  Saw
  Isaw
  Tri
  Square
}

///|
#internal(score_compilation)
pub fn SignalShape::all() -> Array[SignalShape] {
  [Ramp, Sine, Cosine, Saw, Isaw, Tri, Square]
}

///|
#internal(score_compilation)
pub fn SignalShape::name(self : SignalShape) -> String {
  match self {
    Ramp => "ramp"
    Sine => "sine"
    Cosine => "cosine"
    Saw => "saw"
    Isaw => "isaw"
    Tri => "tri"
    Square => "square"
  }
}

///|
#internal(score_compilation)
pub fn SignalShape::parse(name : String) -> SignalShape? {
  SignalShape::all().iter().find_first(shape => shape.name() == name)
}

///|
/// Unified immutable IR for both programmatic `@score.Pattern` values and
/// parsed Mini patterns.
#internal(score_compilation)
pub(all) enum PatternExpr {
  Silence
  Hit(@sound.Drum)
  Sample(@sound.Sample)
  Note(Double)
  Chord(ArrayView[Int32])
  VoiceInstrument(@sound.Instrument)
  VoiceSample(@sound.Sample)
  Number(@control.Control, Double)
  SliceIndex(Int32, Int32)
  Signal(@control.Control, SignalShape, Double, Double, @pattern.TimeScale)
  Sequence(ArrayView[PatternNode])
  Stack(ArrayView[PatternNode])
  Weighted(@pattern.WeightedSlots[PatternNode])
  Rev(PatternNode)
  Fast(PatternNode, @pattern.TimeScale)
  Slow(PatternNode, @pattern.TimeScale)
  Iter(PatternNode, @time.CycleCount)
  Ply(PatternNode, @pattern.PlyCount)
  Euclid(PatternNode, @rhythm.Rhythm)
  Degrade(PatternNode, @pattern.Probability, Int32?)
  Every(PatternNode, PatternNode, @time.CycleCount)
  Jux(PatternNode, PatternNode)
  Instruments(PatternNode, PatternNode)
  Slice(PatternNode, PatternNode, Int32)
  Scalar(PatternNode, @control.Control, Double)
  ControlPattern(PatternNode, PatternNode, @control.Control)
}

///|
/// Expression node with a lazy per-node snapshot cache so shared DAGs lower in
/// linear time in the number of distinct nodes rather than expanding as trees.
#internal(score_compilation)
pub struct PatternNode {
  expr : PatternExpr
  priv mut snapshot : @pattern.PatternSnapshot[ScoreEvent, Unit]?
  required_samples : ArrayView[@sound.Sample]?
}

///|
fn PatternNode::new(expr : PatternExpr) -> PatternNode {
  { expr, snapshot: None, required_samples: None, }
}

///|
/// Construct a bare IR node (used when lowering parsed Mini subexpressions).
#internal(score_compilation)
pub fn PatternNode::of(expr : PatternExpr) -> PatternNode {
  { expr, snapshot: None, required_samples: None, }
}

///|
fn sound_snapshot(
  sound : @sound.Sound,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] {
  @pattern.PatternSnapshot::atom(ScoreEvent(sound), content=sound.content())
}

///|
fn PatternNode::to_snapshot(
  self : PatternNode,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] {
  if self.snapshot is Some(cached) {
    return cached
  }
  let snap = match self.expr {
    Silence => @pattern.PatternSnapshot::silence()
    Hit(drum) => sound_snapshot(Hit(drum))
    Sample(sample) =>
      sound_snapshot(Play(sample, pitch=sample.root_pitch().midi()))
    Note(pitch) => sound_snapshot(Note(@sound.Instrument::default(), pitch~))
    Instruments(
      { expr: Note(pitch), .. },
      { expr: VoiceInstrument(instrument), .. },
    ) => sound_snapshot(Note(instrument, pitch~))
    Instruments({ expr: Note(pitch), .. }, { expr: VoiceSample(sample), .. }) =>
      sound_snapshot(Play(sample, pitch~))
    Sequence(parts) =>
      @pattern.PatternSnapshot::sequence(parts.map(p => p.to_snapshot()))
    Stack(parts) =>
      @pattern.PatternSnapshot::stack(parts.map(p => p.to_snapshot()))
    Rev(child) => child.to_snapshot().retime(Reverse)
    Fast(child, scale) => child.to_snapshot().retime(Fast(scale))
    Slow(child, scale) => child.to_snapshot().retime(Slow(scale))
    Scalar(child, key, value) =>
      // Every programmatic `Scalar` node was validated via `key.admits(value)`.
      child.to_snapshot().with_control(key, value) catch {
        _ => abort("validated control value rejected during snapshot lowering")
      }
    _ => abort("precompiled pattern node missing cached snapshot")
  }
  self.snapshot = Some(snap)
  snap
}

///|
/// A playable phrase. Its layers keep their own periods and changing controls.
struct Pattern(PatternNode)

///|
/// Build a playable pattern from a lowered `PatternNode` and its precomputed
/// snapshot so parsed Mini patterns compile directly without re-parsing text.
#internal(score_compilation)
pub fn Pattern::from_compiled(
  node : PatternNode,
  snapshot : @pattern.PatternSnapshot[ScoreEvent, Unit],
  samples~ : ArrayView[@sound.Sample] = [][:],
) -> Pattern {
  Pattern({
    expr: node.expr,
    snapshot: Some(snapshot),
    required_samples: Some(samples),
  })
}

///|
/// Inspect individual layers and their control signals.
pub fn Pattern::snapshot(
  self : Pattern,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] {
  self.0.to_snapshot()
}

///|
/// Structural expression backing this playable pattern.
#internal(score_compilation)
pub fn Pattern::expr(self : Pattern) -> PatternNode {
  self.0
}

///|
let first_cycle : @pattern.TimeSpan = @pattern.TimeSpan(
  @time.Rational::from_int(0),
  @time.Rational::from_int(1),
)

///|
/// Read the first cycle, or a chosen span, with each control sampled
/// at the event's onset. The pattern and its changing signals stay intact.
pub fn Pattern::events(
  self : Pattern,
  during~ : @pattern.TimeSpan = first_cycle,
) -> Array[@pattern.Event[ScoreEvent]] raise @pattern.QueryError {
  self.snapshot().pat().query(during)
}

///|
/// One note per cycle, pitched in MIDI note numbers.
pub fn note(
  pitch : Double,
  instrument~ : @sound.Instrument = @sound.Instrument::default(),
) -> Pattern {
  let note_node = PatternNode::new(Note(pitch))
  if instrument == @sound.Instrument::default() {
    Pattern(note_node)
  } else {
    Pattern(
      PatternNode::new(
        Instruments(note_node, PatternNode::new(VoiceInstrument(instrument))),
      ),
    )
  }
}

///|
/// One drum hit per cycle.
pub fn hit(drum : @sound.Drum) -> Pattern {
  Pattern(PatternNode::new(Hit(drum)))
}

///|
pub(all) suberror UnknownSample {
  UnknownSample(String)
}

///|
pub impl Show for UnknownSample with fn output(self, logger) {
  let UnknownSample(name) = self
  logger.write_string("no sample named '\{name}' in the standard sound bank")
}

///|
/// A standard sound by name or a sample from the musician's own catalog.
trait SampleRef {
  fn resolve_sample(Self) -> @sound.Sample raise UnknownSample
}

///|
pub impl SampleRef for String with fn resolve_sample(self) {
  @sound.Catalog::standard()
  .resolve(self)
  .unwrap_or_else(() => raise UnknownSample(self))
}

///|
pub impl SampleRef for @sound.Sample with fn resolve_sample(self) {
  self
}

///|
/// Trigger a sample once per cycle, at its original pitch unless specified.
pub fn[S : SampleRef] sample(
  sound : S,
  pitch? : Double,
) -> Pattern raise UnknownSample {
  let sample = S::resolve_sample(sound)
  let resolved_pitch = pitch.unwrap_or(sample.root_pitch().midi())
  if resolved_pitch == sample.root_pitch().midi() {
    Pattern(PatternNode::new(Sample(sample)))
  } else {
    Pattern(
      PatternNode::new(
        Instruments(
          PatternNode::new(Note(resolved_pitch)),
          PatternNode::new(VoiceSample(sample)),
        ),
      ),
    )
  }
}

///|
/// Reserve a silent slot in a sequence.
pub fn rest() -> Pattern {
  Pattern(PatternNode::new(Silence))
}

///|
fn combine_parts(
  parts : Array[Pattern],
  unwrap_single : Bool,
  wrap_expr : (ArrayView[PatternNode]) -> PatternExpr,
) -> Pattern {
  if parts.is_empty() {
    return Pattern(PatternNode::new(Silence))
  }
  if unwrap_single && parts.length() == 1 {
    return parts[0]
  }
  let nodes = parts.map(part => part.0)
  Pattern(PatternNode::new(wrap_expr(nodes[:])))
}

///|
/// Give each part an equal share of each cycle.
pub fn sequence(parts : Array[Pattern]) -> Pattern {
  combine_parts(parts, false, nodes => Sequence(nodes))
}

///|
/// Play all parts together, in order. Equivalent to combining them with +.
pub fn stack(parts : Array[Pattern]) -> Pattern {
  combine_parts(parts, true, nodes => Stack(nodes))
}

///|
pub impl Add for Pattern with fn add(self, other) {
  stack([self, other])
}

///|
/// Reverse each cycle.
pub fn Pattern::rev(self : Pattern) -> Pattern {
  Pattern(PatternNode::new(Rev(self.0)))
}

///|
/// An integer or exact fraction of the original speed.
trait TimeFactor {
  fn scale(Self) -> @pattern.TimeScale raise @pattern.InvalidTimeScale
}

///|
pub impl TimeFactor for Int32 with fn scale(self) {
  @pattern.TimeScale(@time.Rational::from_int(self))
}

///|
pub impl TimeFactor for @time.Rational with fn scale(self) {
  @pattern.TimeScale(self)
}

///|
pub impl TimeFactor for @pattern.TimeScale with fn scale(self) {
  self
}

///|
/// Run the music and its control signals faster by a positive factor.
pub fn[F : TimeFactor] Pattern::fast(
  self : Pattern,
  factor : F,
) -> Pattern raise @pattern.InvalidTimeScale {
  let scale = F::scale(factor)
  Pattern(PatternNode::new(Fast(self.0, scale)))
}

///|
/// Stretch the music and its control signals by a positive factor.
pub fn[F : TimeFactor] Pattern::slow(
  self : Pattern,
  factor : F,
) -> Pattern raise @pattern.InvalidTimeScale {
  let scale = F::scale(factor)
  Pattern(PatternNode::new(Slow(self.0, scale)))
}

///|
fn Pattern::with_control_expr(
  self : Pattern,
  key : @control.Control,
  value : Double,
) -> Pattern raise @pattern.InvalidControl {
  guard key.admits(value) else { raise @pattern.InvalidControl(key, value) }
  Pattern(PatternNode::new(Scalar(self.0, key, value)))
}

///|
/// Multiply the level of every layer, keeping changes in dynamics.
pub fn Pattern::gain(
  self : Pattern,
  level : Double,
) -> Pattern raise @pattern.InvalidControl {
  self.with_control_expr(Gain, level)
}

///|
/// Pan from left (-1) through center (0) to right (1).
pub fn Pattern::pan(
  self : Pattern,
  position : Double,
) -> Pattern raise @pattern.InvalidControl {
  self.with_control_expr(Pan, position)
}

///|
/// Send a fraction of the sound to the shared room reverb (0 to 1).
pub fn Pattern::room(
  self : Pattern,
  amount : Double,
) -> Pattern raise @pattern.InvalidControl {
  self.with_control_expr(ReverbSend, amount)
}

///|
/// Send a fraction of the sound to the tempo-synced delay (0 to 1).
pub fn Pattern::delay(
  self : Pattern,
  amount : Double,
) -> Pattern raise @pattern.InvalidControl {
  self.with_control_expr(DelaySend, amount)
}

///|
/// Turn the music down on kick hits, by a fraction from 0 to 1.
pub fn Pattern::duck(
  self : Pattern,
  depth : Double,
) -> Pattern raise @pattern.InvalidControl {
  self.with_control_expr(Duck, depth)
}
