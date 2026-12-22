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
  InverseSaw
  Triangle
  Square
}

///|
#internal(score_compilation)
pub fn SignalShape::all() -> Array[SignalShape] {
  [Ramp, Sine, Cosine, Saw, InverseSaw, Triangle, Square]
}

///|
#internal(score_compilation)
pub fn SignalShape::name(self : SignalShape) -> String {
  match self {
    Ramp => "ramp"
    Sine => "sine"
    Cosine => "cosine"
    Saw => "saw"
    InverseSaw => "isaw"
    Triangle => "tri"
    Square => "square"
  }
}

///|
#internal(score_compilation)
pub fn SignalShape::parse(name : String) -> SignalShape? {
  SignalShape::all().iter().find_first(shape => shape.name() == name)
}

///|
/// Sample this waveform at `time`, returning a normalized value in `[0, 1]`.
/// Jumps on `Square`, `Saw`, and `InverseSaw` resolve on the exact phase grid,
/// including the left-hand limit (`time.before`) of a mirrored query.
#internal(score_compilation)
pub fn SignalShape::value_at(
  self : SignalShape,
  time : @pattern.SignalTime,
) -> Double {
  if self is Ramp {
    return if time.cycle < 0L {
      0.0
    } else if time.cycle > 0L {
      1.0
    } else {
      time.phase.to_double()
    }
  }
  let num = time.phase.num
  let den = time.phase.den
  if self is Square {
    if time.before && num == 0L {
      return 1.0
    }
    return if num < den - num || (time.before && num == den - num) {
      0.0
    } else {
      1.0
    }
  }
  let phase = num.to_double() / den.to_double()
  match self {
    Saw => if time.before && num == 0L { 1.0 } else { phase }
    InverseSaw => if time.before && num == 0L { 0.0 } else { 1.0 - phase }
    Sine => 0.5 + 0.5 * @math.sin(phase * 2.0 * @math.PI)
    Cosine => 0.5 + 0.5 * @math.cos(phase * 2.0 * @math.PI)
    Triangle => if phase < 0.5 { 2.0 * phase } else { 2.0 - 2.0 * phase }
    Ramp | Square => 0.0
  }
}

///|
/// One-level structural and timing combinator functor shared across score,
/// voice, control, and slice sub-patterns.
#internal(score_compilation)
pub(all) enum PatternStructure[Node] {
  Silence
  Sequence(ReadOnlyArray[Node])
  Stack(ReadOnlyArray[Node])
  Weighted(@pattern.WeightedSlots[Node])
  Reverse(Node)
  Fast(Node, @pattern.TimeScale)
  Slow(Node, @pattern.TimeScale)
  Iter(Node, @time.CycleCount)
  Ply(Node, @pattern.PlyCount)
  Euclid(Node, @rhythm.Rhythm)
  Degrade(Node, @pattern.Probability, Int32?)
  Every(Node, Node, @time.CycleCount)
}

///|
#internal(score_compilation)
pub fn[N] PatternStructure::each_child(
  self : PatternStructure[N],
  visit : (N) -> Unit raise?,
) -> Unit raise? {
  match self {
    Silence => ()
    Sequence(children) | Stack(children) =>
      for child in children {
        visit(child)
      }
    Weighted(slots) =>
      for child in slots.members() {
        visit(child)
      }
    Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _)
    | Degrade(child, _, _) => visit(child)
    Every(base, changed, _) => {
      visit(base)
      visit(changed)
    }
  }
}

///|
#internal(score_compilation)
pub fn[N] PatternStructure::any_child(
  self : PatternStructure[N],
  pred : (N) -> Bool,
) -> Bool {
  match self {
    Silence => false
    Sequence(children) | Stack(children) => {
      for child in children {
        if pred(child) {
          return true
        }
      }
      false
    }
    Weighted(slots) => {
      for child in slots.members() {
        if pred(child) {
          return true
        }
      }
      false
    }
    Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _)
    | Degrade(child, _, _) => pred(child)
    Every(base, changed, _) => pred(base) || pred(changed)
  }
}

///|
#internal(score_compilation)
pub fn[N, M] PatternStructure::map(
  self : PatternStructure[N],
  f : (N) -> M raise?,
) -> PatternStructure[M] raise? {
  match self {
    Silence => Silence
    Sequence(children) => Sequence(children.map(f))
    Stack(children) => Stack(children.map(f))
    Weighted(slots) => Weighted(slots.map(f))
    Reverse(child) => Reverse(f(child))
    Fast(child, scale) => Fast(f(child), scale)
    Slow(child, scale) => Slow(f(child), scale)
    Iter(child, cycles) => Iter(f(child), cycles)
    Ply(child, count) => Ply(f(child), count)
    Euclid(child, rhythm) => Euclid(f(child), rhythm)
    Degrade(child, p, step) => Degrade(f(child), p, step)
    Every(base, changed, cycles) => Every(f(base), f(changed), cycles)
  }
}

///|
/// Pure structural and timing combinator tree parameterized by its leaf domain
/// (`VoiceLeaf`, `ControlInput`, or `Int32` slice index).
#internal(score_compilation)
pub(all) enum PatternTree[L] {
  Leaf(L)
  Combine(PatternStructure[PatternTree[L]])
}

///|
#internal(score_compilation)
pub fn[L, R] PatternTree::fold(
  self : PatternTree[L],
  combine~ : (PatternStructure[R]) -> R raise?,
  leaf~ : (L) -> R raise?,
) -> R raise? {
  match self {
    Leaf(value) => leaf(value)
    Combine(structure) =>
      combine(structure.map(child => child.fold(leaf~, combine~)))
  }
}

///|
/// Leaf payload for a voice sub-pattern (`Instruments`).
#internal(score_compilation)
pub(all) enum VoiceLeaf {
  Instrument(@sound.Instrument)
  Sample(@sound.Sample)
}

///|
/// Leaf payload for a control modulation sub-pattern (`ModulateControl`).
/// The target `@control.Control` key lives once on `ModulateControl`.
#internal(score_compilation)
pub(all) enum ControlInput {
  Value(Double)
  Signal(SignalShape, low~ : Double, high~ : Double, rate~ : @pattern.TimeScale)
}

///|
/// Structural variants of the unified score-domain IR shared by programmatic
/// `@score.Pattern` values and parsed Mini patterns.
#internal(score_compilation)
pub(all) enum PatternExprKind {
  Combine(PatternStructure[PatternExpr])
  Hit(@sound.Drum)
  Sample(@sound.Sample)
  Note(Double)
  Chord(ReadOnlyArray[Int32])
  Reference(@identity.PatternNodeId, PatternExpr)
  Jux(PatternExpr, PatternExpr)
  Instruments(PatternExpr, PatternTree[VoiceLeaf])
  Slice(PatternExpr, PatternTree[Int32], Int32)
  SetControl(PatternExpr, @pattern.ControlSetting)
  ModulateControl(PatternExpr, PatternTree[ControlInput], @control.Control)
}

///|
let next_pattern_expr_hash_seed : Ref[Int32] = Ref(0)

///|
fn next_hash_seed() -> Int32 {
  let seed = next_pattern_expr_hash_seed.val
  next_pattern_expr_hash_seed.val = seed + 1
  seed
}

///|
/// Unified immutable IR node for both programmatic `@score.Pattern` values and
/// parsed Mini patterns. Pure data with no embedded caches or mutable state.
///
/// Equality is reference identity (`physical_equal`) while hashing uses a
/// per-node `hash_seed`, so wrap-around of the 32-bit counter is handled safely
/// as a hash collision rather than aliasing distinct expressions.
#internal(score_compilation)
pub struct PatternExpr {
  kind : PatternExprKind
  priv hash_seed : Int32
}

///|
#internal(score_compilation)
pub fn PatternExpr::PatternExpr(kind : PatternExprKind) -> PatternExpr {
  { kind, hash_seed: next_hash_seed(), }
}

///|
pub impl Eq for PatternExpr with fn equal(self, other) {
  physical_equal(self, other)
}

///|
pub impl Hash for PatternExpr with fn hash_combine(self, hasher) {
  Hash::hash_combine(self.hash_seed, hasher)
}

///|
/// Expression node pairing the unified `PatternExpr` IR with a lazy per-node
/// snapshot cache so repeated `.snapshot()` / `.events()` calls reuse lowered
/// results without re-evaluating `PatternExpr::to_snapshot()`.
///
/// Equality is reference identity (`physical_equal`) and hashing delegates to
/// `self.expr`.
#internal(score_compilation)
pub struct PatternNode {
  expr : PatternExpr
  priv mut snapshot : @pattern.PatternSnapshot[ScoreEvent, Unit]?
}

///|
pub impl Eq for PatternNode with fn equal(self, other) {
  physical_equal(self, other)
}

///|
pub impl Hash for PatternNode with fn hash_combine(self, hasher) {
  Hash::hash_combine(self.expr, hasher)
}

///|
fn PatternNode::from_expr(expr : PatternExpr) -> PatternNode {
  { expr, snapshot: None, }
}

///|
/// Visit every sample heard in `self` in deterministic onset order.
#internal(score_compilation)
pub fn PatternNode::each_heard_sample(
  self : PatternNode,
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  self.expr.each_heard_sample(visit)
}

///|
fn sound_expr(sound : @sound.Sound) -> PatternExpr {
  match sound {
    Hit(drum) => PatternExpr(Hit(drum))
    Play(sample, pitch~) =>
      if pitch == sample.root_pitch().midi() {
        PatternExpr(Sample(sample))
      } else {
        PatternExpr(Instruments(PatternExpr(Note(pitch)), Leaf(Sample(sample))))
      }
    Note(instrument, pitch~) =>
      if instrument == @sound.Instrument::default() {
        PatternExpr(Note(pitch))
      } else {
        PatternExpr(
          Instruments(PatternExpr(Note(pitch)), Leaf(Instrument(instrument))),
        )
      }
  }
}

///|
fn PatternNode::to_snapshot(
  self : PatternNode,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] {
  if self.snapshot is Some(cached) {
    return cached
  }
  let snap = self.expr.to_snapshot() catch {
    _ => abort("PatternExpr::to_snapshot failed on valid PatternNode")
  }
  self.snapshot = Some(snap)
  snap
}

///|
/// A playable phrase. Its layers keep their own periods and changing controls.
struct Pattern(PatternNode)

///|
/// Build a playable pattern from a lowered `PatternExpr`.
#internal(score_compilation)
pub fn Pattern::from_compiled(expr : PatternExpr) -> Pattern {
  Pattern(PatternNode::from_expr(expr))
}

///|
/// Inspect individual layers and their control signals.
pub fn Pattern::snapshot(
  self : Pattern,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] {
  self.0.to_snapshot()
}

///|
/// Root expression node backing this playable pattern.
#internal(score_compilation)
pub fn Pattern::node(self : Pattern) -> PatternNode {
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
fn play(sound : @sound.Sound) -> Pattern {
  Pattern(PatternNode::from_expr(sound_expr(sound)))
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
  .sample(self[:])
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
  Pattern(PatternNode::from_expr(PatternExpr(Combine(Silence))))
}

///|
fn combine_parts(
  parts : Array[Pattern],
  unwrap_single : Bool,
  wrap_expr : (ReadOnlyArray[PatternExpr]) -> PatternExpr,
) -> Pattern {
  if parts.is_empty() {
    return Pattern(PatternNode::from_expr(PatternExpr(Combine(Silence))))
  }
  if unwrap_single && parts.length() == 1 {
    return parts[0]
  }
  let exprs = ReadOnlyArray::from_array(parts.map(part => part.0.expr))
  Pattern(PatternNode::from_expr(wrap_expr(exprs)))
}

///|
/// Give each part an equal share of each cycle.
pub fn sequence(parts : Array[Pattern]) -> Pattern {
  combine_parts(parts, false, exprs => PatternExpr(Combine(Sequence(exprs))))
}

///|
/// Play all parts together, in order. Equivalent to combining them with +.
pub fn stack(parts : Array[Pattern]) -> Pattern {
  combine_parts(parts, true, exprs => PatternExpr(Combine(Stack(exprs))))
}

///|
pub impl Add for Pattern with fn add(self, other) {
  stack([self, other])
}

///|
/// Reverse each cycle.
pub fn Pattern::reverse(self : Pattern) -> Pattern {
  Pattern(PatternNode::from_expr(PatternExpr(Combine(Reverse(self.0.expr)))))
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
  Pattern(
    PatternNode::from_expr(PatternExpr(Combine(Fast(self.0.expr, scale)))),
  )
}

///|
/// Stretch the music and its control signals by a positive factor.
pub fn[F : TimeFactor] Pattern::slow(
  self : Pattern,
  factor : F,
) -> Pattern raise @pattern.InvalidTimeScale {
  let scale = F::scale(factor)
  Pattern(
    PatternNode::from_expr(PatternExpr(Combine(Slow(self.0.expr, scale)))),
  )
}

///|
fn Pattern::with_control_expr(
  self : Pattern,
  key : @control.Control,
  value : Double,
) -> Pattern raise @pattern.InvalidControl {
  let setting = @pattern.ControlSetting(key, value)
  Pattern(PatternNode::from_expr(PatternExpr(SetControl(self.0.expr, setting))))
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
