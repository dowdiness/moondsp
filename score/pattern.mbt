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
fn SignalShape::value_at_parts(
  self : SignalShape,
  cycle : Int64,
  phase : @time.Rational,
  before : Bool,
) -> Double {
  if self is Ramp {
    return if cycle < 0L {
      0.0
    } else if cycle > 0L {
      1.0
    } else {
      phase.to_double()
    }
  }
  let num = phase.numerator
  let den = phase.denominator
  if self is Square {
    if before && num == 0L {
      return 1.0
    }
    return if num < den - num || (before && num == den - num) {
      0.0
    } else {
      1.0
    }
  }
  let p = num.to_double() / den.to_double()
  match self {
    Saw => if before && num == 0L { 1.0 } else { p }
    InverseSaw => if before && num == 0L { 0.0 } else { 1.0 - p }
    Sine => 0.5 + 0.5 * @math.sin(p * 2.0 * @math.PI)
    Cosine => 0.5 + 0.5 * @math.cos(p * 2.0 * @math.PI)
    Triangle => if p < 0.5 { 2.0 * p } else { 2.0 - 2.0 * p }
    Ramp | Square => 0.0
  }
}

///|
#internal(score_compilation)
pub fn SignalShape::value_at(
  self : SignalShape,
  time : @pattern.SignalTime,
) -> Double {
  self.value_at_parts(time.cycle, time.phase, time.before)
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
  Shift(Node, @time.Rational)
  Iter(Node, @time.CycleCount)
  LoopCycle(Node, @time.CycleLoop)
  Scramble(Node, @pattern.Scramble)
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
    | Shift(child, _)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _)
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
    | Shift(child, _)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _)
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
    Shift(child, delta) => Shift(f(child), delta)
    Iter(child, cycles) => Iter(f(child), cycles)
    LoopCycle(child, span) => LoopCycle(f(child), span)
    Scramble(child, scramble) => Scramble(f(child), scramble)
    Ply(child, count) => Ply(f(child), count)
    Euclid(child, rhythm) => Euclid(f(child), rhythm)
    Degrade(child, p, step) => Degrade(f(child), p, step)
    Every(base, changed, cycles) => Every(f(base), f(changed), cycles)
  }
}

///|
/// Pure structural and timing combinator tree parameterized by its leaf domain
/// (`@sound.Sound`, `ControlInput`, or `Int32` slice index).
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
/// Leaf payload for a control modulation sub-pattern (`ModulateControl`).
/// The target control lives once on `ModulateControl`.
#internal(score_compilation)
pub(all) enum ControlInput {
  Value(Double)
  Signal(SignalShape, low~ : Double, high~ : Double, rate~ : @pattern.TimeScale)
}

///|
/// A control that a score sets.
#internal(score_compilation)
pub(all) enum ScoreControl {
  /// One that every sound has.
  Common(@control.Control)
  /// One that instruments declare by name, for the sounds listed in it.
  Declared(@sound.DeclaredControl)
}

///|
#internal(score_compilation)
pub fn ScoreControl::keys(
  self : ScoreControl,
) -> ReadOnlyArray[@control.Control] {
  match self {
    Common(key) => [key]
    Declared(control) => control.owners.map(owner => owner.1.key())
  }
}

///|
/// What a score writes to set it. Random drops are drawn from it, so they do
/// not depend on how a bank numbers its controls. An instrument may call its
/// own control `gain`, which is not the `gain` of every sound.
#internal(score_compilation)
pub fn ScoreControl::name(self : ScoreControl) -> String {
  match self {
    Common(key) => key.name()
    Declared(control) => "param:\{control.name}"
  }
}

///|
/// Structural variants of the unified score-domain IR shared by programmatic
/// `@score.Pattern` values and parsed Mini patterns.
#internal(score_compilation)
pub(all) enum PatternExprKind {
  Combine(PatternStructure[PatternExpr])
  Play(@sound.Note)
  Chord(@sound.Sound, ReadOnlyArray[Int32])
  Reference(@identity.PatternNodeId, PatternExpr, label~ : String?)
  Jux(PatternExpr, PatternExpr)
  Instruments(PatternExpr, PatternTree[@sound.Sound])
  Slice(PatternExpr, PatternTree[Int32], Int32)
  SetControl(PatternExpr, ScoreControl, Double)
  ModulateControl(PatternExpr, PatternTree[ControlInput], ScoreControl)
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
/// Visit the patterns that this one plays, in the order they are written.
#internal(score_compilation)
pub fn PatternExpr::each_child(
  self : PatternExpr,
  visit : (PatternExpr) -> Unit,
) -> Unit {
  match self.kind {
    Play(_) | Chord(_, _) => ()
    Combine(structure) => structure.each_child(visit)
    Jux(base, changed) => {
      visit(base)
      visit(changed)
    }
    Reference(_, child, ..)
    | Instruments(child, _)
    | Slice(child, _, _)
    | SetControl(child, _, _)
    | ModulateControl(child, _, _) => visit(child)
  }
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
/// Exact source-identity binding for one `let` reference use site, validated
/// at construction so all three IDs share the same source epoch.
#internal(score_compilation)
#valtype
#derive(Eq, Debug)
pub struct ReferenceBinding {
  priv definition_id : @identity.DefinitionId
  priv reference : @identity.ReferenceId
  priv binding : @identity.ReferenceBindingId
}

///|
#internal(score_compilation)
pub fn ReferenceBinding::ReferenceBinding(
  definition_id~ : @identity.DefinitionId,
  reference~ : @identity.ReferenceId,
  binding~ : @identity.ReferenceBindingId,
) -> ReferenceBinding raise @identity.StableIdError {
  guard definition_id.epoch() == reference.epoch() &&
    reference.epoch() == binding.epoch() else {
    raise @identity.InvalidId("reference binding spans source epochs")
  }
  { definition_id, reference, binding, }
}

///|
pub fn ReferenceBinding::definition(
  self : ReferenceBinding,
) -> @identity.DefinitionId {
  self.definition_id
}

///|
pub fn ReferenceBinding::reference(
  self : ReferenceBinding,
) -> @identity.ReferenceId {
  self.reference
}

///|
pub fn ReferenceBinding::binding(
  self : ReferenceBinding,
) -> @identity.ReferenceBindingId {
  self.binding
}

///|
/// Side-table attaching editor source identities (atoms, literal frames,
/// reference bindings, and continuous signal origins) to `PatternExpr` nodes
/// without polluting the pure musical IR.
#internal(score_compilation)
pub struct SourceAnchors {
  priv atoms : Map[PatternExpr, @identity.SourceAtomId]
  priv frames : Map[PatternExpr, @identity.SourceFrameId]
  priv bindings : Map[PatternExpr, ReferenceBinding]
  priv signals : Map[PatternExpr, @identity.SourceAtomId]
}

///|
#internal(score_compilation)
pub fn SourceAnchors::SourceAnchors() -> SourceAnchors {
  { atoms: Map([]), frames: Map([]), bindings: Map([]), signals: Map([]), }
}

///|
#internal(score_compilation)
pub fn SourceAnchors::attach_atom(
  self : SourceAnchors,
  expr : PatternExpr,
  atom : @identity.SourceAtomId,
) -> Unit {
  self.atoms[expr] = atom
}

///|
#internal(score_compilation)
pub fn SourceAnchors::attach_frame(
  self : SourceAnchors,
  expr : PatternExpr,
  frame : @identity.SourceFrameId,
) -> Unit {
  self.frames[expr] = frame
}

///|
#internal(score_compilation)
pub fn SourceAnchors::attach_binding(
  self : SourceAnchors,
  expr : PatternExpr,
  binding : ReferenceBinding,
) -> Unit {
  self.bindings[expr] = binding
}

///|
#internal(score_compilation)
pub fn SourceAnchors::attach_signal(
  self : SourceAnchors,
  expr : PatternExpr,
  signal : @identity.SourceAtomId,
) -> Unit {
  self.signals[expr] = signal
}

///|
#internal(score_compilation)
pub fn SourceAnchors::atom_for(
  self : SourceAnchors,
  expr : PatternExpr,
) -> @identity.SourceAtomId? {
  self.atoms.get(expr)
}

///|
#internal(score_compilation)
pub fn SourceAnchors::frame_for(
  self : SourceAnchors,
  expr : PatternExpr,
) -> @identity.SourceFrameId? {
  self.frames.get(expr)
}

///|
#internal(score_compilation)
pub fn SourceAnchors::binding_for(
  self : SourceAnchors,
  expr : PatternExpr,
) -> ReferenceBinding? {
  self.bindings.get(expr)
}

///|
#internal(score_compilation)
pub fn SourceAnchors::signal_for(
  self : SourceAnchors,
  expr : PatternExpr,
) -> @identity.SourceAtomId? {
  self.signals.get(expr)
}

///|
/// A playable phrase. Pure immutable value backed by `PatternExpr`.
struct Pattern {
  expr : PatternExpr
}

///|
/// Build a playable pattern from a lowered `PatternExpr`.
#internal(score_compilation)
pub fn Pattern::from_expr(expr : PatternExpr) -> Pattern {
  { expr, }
}

///|
fn Pattern::from_kind(kind : PatternExprKind) -> Pattern {
  Pattern::from_expr(PatternExpr(kind))
}

///|
/// Root expression backing this playable pattern.
#internal(score_compilation)
pub fn Pattern::expr(self : Pattern) -> PatternExpr {
  self.expr
}

///|
let first_cycle : @time.Span = @time.Span(
  @time.Rational::from_int(0),
  @time.Rational::from_int(1),
)

///|
/// Error raised when compiling or querying a score via `events()`.
#derive(Eq, Debug)
pub(all) suberror ScoreQueryError {
  Compile(VmCompileError)
  Query(VmQueryError)
}

///|
/// Read the first cycle, or a chosen span, with each control sampled
/// at the event's onset. For repeated queries over the same pattern,
/// compile once with `Pattern::compile()` and reuse a `ScoreVM`.
pub fn Pattern::events(
  self : Pattern,
  during~ : @time.Span = first_cycle,
) -> Array[EvaluatedEvent] raise ScoreQueryError {
  let program = self.compile() catch { err => raise Compile(err) }
  ScoreVM().events(program, during~) catch {
    err => raise Query(err)
  }
}

///|
/// One note per cycle on the default sound, pitched in MIDI note numbers.
pub fn note(pitch : Double) -> Pattern {
  play(@sound.default_sound, pitch~)
}

///|
/// Play a sound of any catalog once per cycle, at its root pitch without `pitch`.
pub fn play(sound : @sound.Sound, pitch? : Double) -> Pattern {
  Pattern::from_kind(Play(@sound.Note(sound, pitch?)))
}

///|
pub(all) suberror UnknownSound {
  UnknownSound(String)
}

///|
pub impl Show for UnknownSound with fn output(self, logger) {
  let UnknownSound(name) = self
  logger.write_string("no sound named '\{name}' in the standard sound bank")
}

///|
/// Play a sound of the standard bank by name, as `s("name")` does in Mini.
pub fn sound(name : String, pitch? : Double) -> Pattern raise UnknownSound {
  guard @sound.Catalog::standard().find(name[:]) is Some(sound) else {
    raise UnknownSound(name)
  }
  play(sound, pitch?)
}

///|
/// Reserve a silent slot in a sequence.
pub fn rest() -> Pattern {
  Pattern::from_kind(Combine(Silence))
}

///|
fn combine_parts(
  parts : Array[Pattern],
  unwrap_single : Bool,
  wrap_expr : (ReadOnlyArray[PatternExpr]) -> PatternExpr,
) -> Pattern {
  match parts {
    [] => rest()
    [only] if unwrap_single => only
    _ =>
      Pattern::from_expr(
        wrap_expr(ReadOnlyArray::makei(parts.length(), i => parts[i].expr)),
      )
  }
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
  Pattern::from_kind(Combine(Reverse(self.expr)))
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
  Pattern::from_kind(Combine(Fast(self.expr, F::scale(factor))))
}

///|
/// Stretch the music and its control signals by a positive factor.
pub fn[F : TimeFactor] Pattern::slow(
  self : Pattern,
  factor : F,
) -> Pattern raise @pattern.InvalidTimeScale {
  Pattern::from_kind(Combine(Slow(self.expr, F::scale(factor))))
}

///|
fn Pattern::with_control_expr(
  self : Pattern,
  key : @control.Control,
  value : Double,
) -> Pattern raise @pattern.InvalidControl {
  guard key.admits(value) else { raise InvalidControl(key, value) }
  Pattern::from_kind(SetControl(self.expr, Common(key), value))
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
