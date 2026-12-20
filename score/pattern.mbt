///|
/// Structural representation of a pattern built through the `@score` combinators,
/// retained so real-time compilation can lower it directly to a bounded score
/// program without going through closures or text syntax.

///|
/// Continuous control signal waveform shapes lowered from Mini notation.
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

///|
/// Immutable lowered IR for a pre-compiled Mini pattern. Kept distinct from
/// `PatternExpr` so every `PatternNode` is guaranteed to lower to a
/// `PatternSnapshot` without runtime `abort` invariants.
#internal(score_compilation)
pub(all) enum CompiledExpr {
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
  Sequence(ArrayView[CompiledExpr])
  Stack(ArrayView[CompiledExpr])
  Weighted(@pattern.WeightedSlots[CompiledExpr])
  Rev(CompiledExpr)
  Fast(CompiledExpr, @pattern.TimeScale)
  Slow(CompiledExpr, @pattern.TimeScale)
  Iter(CompiledExpr, @time.CycleCount)
  Ply(CompiledExpr, @pattern.PlyCount)
  Euclid(CompiledExpr, Int32, Int32, Int32)
  Degrade(CompiledExpr, @pattern.Probability, Int32?)
  Every(CompiledExpr, CompiledExpr, @time.CycleCount)
  Jux(CompiledExpr, CompiledExpr)
  Instruments(CompiledExpr, CompiledExpr)
  Slice(CompiledExpr, CompiledExpr, Int32)
  Scalar(CompiledExpr, @control.Control, Double)
  ControlPattern(CompiledExpr, CompiledExpr, @control.Control)
}

///|
#internal(score_compilation)
pub(all) enum PatternExpr {
  Silence
  Sound(@sound.Sound)
  Sequence(ArrayView[PatternNode])
  Stack(ArrayView[PatternNode])
  Rev(PatternNode)
  Fast(PatternNode, @pattern.TimeScale)
  Slow(PatternNode, @pattern.TimeScale)
  Control(PatternNode, @control.Control, Double)
  Compiled(CompiledExpr, @pattern.PatternSnapshot[ScoreEvent, Unit])
}

///|
/// Expression node with a lazy per-node snapshot cache so shared DAGs lower in
/// linear time in the number of distinct nodes rather than expanding as trees.
#internal(score_compilation)
pub struct PatternNode {
  expr : PatternExpr
  priv mut snapshot : @pattern.PatternSnapshot[ScoreEvent, Unit]?
}

///|
fn PatternNode::new(expr : PatternExpr) -> PatternNode {
  { expr, snapshot: None, }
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
    Sound(sound) =>
      @pattern.PatternSnapshot::atom(ScoreEvent(sound), content=sound.content())
    Sequence(parts) =>
      @pattern.PatternSnapshot::sequence(parts.map(p => p.to_snapshot()))
    Stack(parts) =>
      @pattern.PatternSnapshot::stack(parts.map(p => p.to_snapshot()))
    Rev(child) => child.to_snapshot().retime(Reverse)
    Fast(child, scale) => child.to_snapshot().retime(Fast(scale))
    Slow(child, scale) => child.to_snapshot().retime(Slow(scale))
    Control(child, key, value) =>
      // Every `Control` node was validated via `key.admits(value)` on construction.
      child.to_snapshot().with_control(key, value) catch {
        _ => abort("validated control value rejected during snapshot lowering")
      }
    Compiled(_, snapshot) => snapshot
  }
  self.snapshot = Some(snap)
  snap
}

///|
priv enum PatternBody {
  Expr(PatternNode)
  Snapshot(@pattern.PatternSnapshot[ScoreEvent, Unit])
}

///|
/// A playable phrase. Its layers keep their own periods and changing controls.
struct Pattern(PatternBody)

///|
/// Use a lowered document as a phrase, preserving its controls.
pub fn Pattern::from_snapshot(
  snapshot : @pattern.PatternSnapshot[ScoreEvent, Unit],
) -> Pattern {
  Pattern(Snapshot(snapshot))
}

///|
/// Build a playable pattern from a lowered `CompiledExpr` and its precomputed
/// snapshot so parsed Mini patterns compile directly without re-parsing text.
#internal(score_compilation)
pub fn Pattern::from_compiled(
  expr : CompiledExpr,
  snapshot : @pattern.PatternSnapshot[ScoreEvent, Unit],
) -> Pattern {
  Pattern(Expr({ expr: Compiled(expr, snapshot), snapshot: Some(snapshot), }))
}

///|
/// Inspect individual layers and their control signals.
pub fn Pattern::snapshot(
  self : Pattern,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] {
  match self.0 {
    Expr(node) => node.to_snapshot()
    Snapshot(snapshot) => snapshot
  }
}

///|
/// Structural expression for patterns built from `@score` combinators, or
/// `None` when the pattern wraps an opaque `PatternSnapshot`.
#internal(score_compilation)
pub fn Pattern::expr(self : Pattern) -> PatternNode? {
  match self.0 {
    Expr(node) => Some(node)
    Snapshot(_) => None
  }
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
fn play(sound : @sound.Sound) -> Pattern {
  Pattern(Expr(PatternNode::new(Sound(sound))))
}

///|
/// One note per cycle, pitched in MIDI note numbers.
pub fn note(
  pitch : Double,
  instrument~ : @sound.Instrument = @sound.Instrument::default(),
) -> Pattern {
  play(Note(instrument, pitch~))
}

///|
/// One drum hit per cycle.
pub fn hit(drum : @sound.Drum) -> Pattern {
  play(Hit(drum))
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
  play(Play(sample, pitch=pitch.unwrap_or(sample.root_pitch().midi())))
}

///|
/// Reserve a silent slot in a sequence.
pub fn rest() -> Pattern {
  Pattern(Expr(PatternNode::new(Silence)))
}

///|
fn combine_parts(
  parts : Array[Pattern],
  unwrap_single : Bool,
  wrap_expr : (ArrayView[PatternNode]) -> PatternExpr,
  wrap_snapshot : (Array[@pattern.PatternSnapshot[ScoreEvent, Unit]]) -> @pattern.PatternSnapshot[
    ScoreEvent,
    Unit,
  ],
) -> Pattern {
  if parts.is_empty() {
    return Pattern(Expr(PatternNode::new(Silence)))
  }
  if unwrap_single && parts.length() == 1 {
    return parts[0]
  }
  let nodes : Array[PatternNode] = []
  for part in parts {
    match part.0 {
      Expr(node) => nodes.push(node)
      Snapshot(_) =>
        return Pattern(Snapshot(wrap_snapshot(parts.map(p => p.snapshot()))))
    }
  }
  Pattern(Expr(PatternNode::new(wrap_expr(nodes[:]))))
}

///|
/// Give each part an equal share of each cycle.
pub fn sequence(parts : Array[Pattern]) -> Pattern {
  combine_parts(parts, false, nodes => Sequence(nodes), snaps => {
    @pattern.PatternSnapshot::sequence(snaps)
  })
}

///|
/// Play all parts together, in order. Equivalent to combining them with +.
pub fn stack(parts : Array[Pattern]) -> Pattern {
  combine_parts(parts, true, nodes => Stack(nodes), snaps => {
    @pattern.PatternSnapshot::stack(snaps)
  })
}

///|
pub impl Add for Pattern with fn add(self, other) {
  stack([self, other])
}

///|
/// Reverse each cycle.
pub fn Pattern::rev(self : Pattern) -> Pattern {
  match self.0 {
    Expr(node) => Pattern(Expr(PatternNode::new(Rev(node))))
    Snapshot(snap) => Pattern(Snapshot(snap.retime(Reverse)))
  }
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
  match self.0 {
    Expr(node) => Pattern(Expr(PatternNode::new(Fast(node, scale))))
    Snapshot(snap) => Pattern(Snapshot(snap.retime(Fast(scale))))
  }
}

///|
/// Stretch the music and its control signals by a positive factor.
pub fn[F : TimeFactor] Pattern::slow(
  self : Pattern,
  factor : F,
) -> Pattern raise @pattern.InvalidTimeScale {
  let scale = F::scale(factor)
  match self.0 {
    Expr(node) => Pattern(Expr(PatternNode::new(Slow(node, scale))))
    Snapshot(snap) => Pattern(Snapshot(snap.retime(Slow(scale))))
  }
}

///|
fn Pattern::with_control_expr(
  self : Pattern,
  key : @control.Control,
  value : Double,
) -> Pattern raise @pattern.InvalidControl {
  guard key.admits(value) else { raise @pattern.InvalidControl(key, value) }
  match self.0 {
    Expr(node) => Pattern(Expr(PatternNode::new(Control(node, key, value))))
    Snapshot(snap) => Pattern(Snapshot(snap.with_control(key, value)))
  }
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
