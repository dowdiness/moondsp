///|
/// Structural representation of a playable pattern, shared by programmatic
/// `@score` combinators and parsed Mini expressions so both lower through a
/// single IR without duplicate ASTs or text round-trips.

///|
/// Continuous control signal waveform shapes in `[0, 1]`. Every shape except
/// `Ramp` repeats each cycle; `Ramp` rises once over the first cycle after its
/// material enters and holds 0 before and 1 after.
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
pub fn SignalShape::all() -> Array[SignalShape] {
  [Ramp, Sine, Cosine, Saw, InverseSaw, Triangle, Square]
}

///|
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
  let { cycle, phase, before, } = time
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
/// One-level structural and timing combinator functor shared across score,
/// voice, control, and slice sub-patterns.
#internal(score_compilation)
pub(all) enum PatternStructure[Node] {
  Silence
  Sequence(ReadOnlyArray[Node])
  Stack(ReadOnlyArray[Node])
  Weighted(@pattern.WeightedSlots[Node])
  Turns(@pattern.Turns[Node])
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
    Turns(turns) =>
      for part in turns.parts {
        visit(part)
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
    Turns(turns) => turns.parts.any(pred)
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
    Turns(turns) => Turns(turns.map(f))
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
/// (`@palette.Sound`, `ControlInput`, or `Int32` slice index).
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
  // The call stack of a browser is small, so the trees that wait are in a list.
  let results = []
  let pending = [(self, false)]
  while pending.pop() is Some((tree, children_done)) {
    match tree {
      Leaf(value) => results.push(leaf(value))
      Combine(structure) => {
        let children = []
        structure.each_child(child => children.push(child))
        if children_done {
          // `map` takes the children in the order of `each_child`.
          let mut at = results.length() - children.length()
          let combined = structure.map(_ => {
            at += 1
            results[at - 1]
          })
          results.truncate(results.length() - children.length())
          results.push(combine(combined))
        } else {
          pending.push((tree, true))
          for child in children.rev_iter() {
            pending.push((child, false))
          }
        }
      }
    }
  }
  results[0]
}

///|
/// Leaf payload for a control sub-pattern (`Control`).
/// The target control lives once on `Control`.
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
  Declared(@palette.DeclaredControl)
}

///|
#internal(score_compilation)
pub fn ScoreControl::keys(
  self : ScoreControl,
) -> ReadOnlyArray[@control.Control] {
  match self {
    Common(key) => [key]
    Declared(control) =>
      control.owners.map(owner => owner.1.key.in_bank(owner.0.code()))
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
/// Timing source of a `Retrigger` node: either a plain rhythm tree (`.struct`)
/// or an indexed sample slice tree with its total slice count (`.slice`).
#internal(score_compilation)
pub(all) enum RetriggerSource {
  Struct(PatternTree[Unit])
  Slice(PatternTree[Int32], Int32)
}

///|
/// Structural variants of the unified score-domain IR shared by programmatic
/// `@score.Pattern` values and parsed Mini patterns.
#internal(score_compilation)
pub(all) enum PatternExprKind {
  Combine(PatternStructure[PatternExpr])
  Play(@palette.Note)
  Chord(@palette.Sound, ReadOnlyArray[Int32])
  Reference(@identity.PatternNodeId, PatternExpr, label~ : String?)
  Jux(PatternExpr, PatternExpr)
  Instruments(PatternExpr, PatternTree[@palette.Sound])
  Retrigger(PatternExpr, RetriggerSource)
  Control(PatternExpr, ScoreControl, PatternTree[ControlInput])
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
    | Retrigger(child, _)
    | Control(child, _, _) => visit(child)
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
  definition : @identity.DefinitionId
  reference : @identity.ReferenceId
  binding : @identity.ReferenceBindingId
}

///|
#internal(score_compilation)
pub fn ReferenceBinding::ReferenceBinding(
  definition_id~ : @identity.DefinitionId,
  reference~ : @identity.ReferenceId,
  binding~ : @identity.ReferenceBindingId,
) -> ReferenceBinding raise @identity.StableIdError {
  guard definition_id.epoch == reference.epoch &&
    reference.epoch == binding.epoch else {
    raise @identity.InvalidId("reference binding spans source epochs")
  }
  { definition: definition_id, reference, binding, }
}

///|
/// Side-table attaching editor source identities (atoms, literal frames,
/// reference bindings, and continuous signal origins) to `PatternExpr` nodes
/// without polluting the pure musical IR.
#internal(score_compilation)
struct SourceAnchors {
  atoms : Map[PatternExpr, @identity.SourceAtomId]
  frames : Map[PatternExpr, @identity.SourceFrameId]
  bindings : Map[PatternExpr, ReferenceBinding]
  signals : Map[PatternExpr, @identity.SourceAtomId]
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
struct Pattern(PatternExpr)

///|
/// Build a playable pattern from a lowered `PatternExpr`.
#internal(score_compilation)
pub fn Pattern::from_expr(expr : PatternExpr) -> Pattern {
  Pattern(expr)
}

///|
fn Pattern::from_kind(kind : PatternExprKind) -> Pattern {
  Pattern::from_expr(PatternExpr(kind))
}

///|
/// Root expression backing this playable pattern.
#internal(score_compilation)
pub fn Pattern::expr(self : Pattern) -> PatternExpr {
  self.0
}

///|
let first_cycle : @time.Span = @time.Span(
  @time.Rational::from_int(0),
  @time.Rational::from_int(1),
)

///|
/// Read the first cycle, or a chosen span, with each control sampled at the
/// start of the event's visible part. To read a pattern more than once, keep a
/// `ScoreReader` of it.
pub fn Pattern::events(
  self : Pattern,
  during? : @time.Span,
) -> Array[EvaluatedEvent] raise ScoreQueryError {
  ScoreReader(self).events(during?)
}

///|
/// One note per cycle on the default sound, pitched in MIDI note numbers.
#as_free_fn
pub fn Pattern::note(pitch : Double) -> Pattern {
  Pattern::play(@palette.default_sound, pitch~)
}

///|
/// Play a sound of any catalog once per cycle, at its root pitch without `pitch`.
#as_free_fn
pub fn Pattern::play(sound : @palette.Sound, pitch? : Double) -> Pattern {
  Pattern::from_kind(Play(@palette.Note(sound, pitch?)))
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
#as_free_fn
pub fn Pattern::sound(
  name : String,
  pitch? : Double,
) -> Pattern raise UnknownSound {
  guard @palette.Catalog::standard().find(name[:]) is Some(sound) else {
    raise UnknownSound(name)
  }
  Pattern::play(sound, pitch?)
}

///|
/// Reserve a silent slot in a sequence.
#as_free_fn
pub fn Pattern::rest() -> Pattern {
  Pattern::from_kind(Combine(Silence))
}

///|
fn combine_parts(
  parts : ArrayView[Pattern],
  unwrap_single : Bool,
  wrap_expr : (ReadOnlyArray[PatternExpr]) -> PatternExpr,
) -> Pattern {
  match parts {
    [] => Pattern::rest()
    [only] if unwrap_single => only
    _ =>
      Pattern::from_expr(
        wrap_expr(ReadOnlyArray::makei(parts.length(), i => parts[i].0)),
      )
  }
}

///|
/// Give each part an equal share of each cycle.
#as_free_fn
pub fn Pattern::sequence(parts : ArrayView[Pattern]) -> Pattern {
  combine_parts(parts, false, exprs => PatternExpr(Combine(Sequence(exprs))))
}

///|
/// Play all parts together, in order. Equivalent to combining them with +.
#as_free_fn
pub fn Pattern::stack(parts : ArrayView[Pattern]) -> Pattern {
  combine_parts(parts, true, exprs => PatternExpr(Combine(Stack(exprs))))
}

///|
pub impl Add for Pattern with fn add(self, other) {
  Pattern::stack([self, other])
}

///|
/// Reverse each cycle.
pub fn Pattern::reverse(self : Pattern) -> Pattern {
  Pattern::from_kind(Combine(Reverse(self.0)))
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
  Pattern::from_kind(Combine(Fast(self.0, F::scale(factor))))
}

///|
/// Stretch the music and its control signals by a positive factor.
pub fn[F : TimeFactor] Pattern::slow(
  self : Pattern,
  factor : F,
) -> Pattern raise @pattern.InvalidTimeScale {
  Pattern::from_kind(Combine(Slow(self.0, F::scale(factor))))
}

///|
/// A control value that stays fixed or varies across each cycle.
/// Smart constructors fold constant expressions into a single inline value.
struct ControlPattern(PatternTree[ControlInput])

///|
/// A fixed number (`Double` or `Int32`) or varying `ControlPattern` accepted
/// by `Pattern` control methods.
trait ControlValue {
  fn to_control_tree(Self) -> PatternTree[ControlInput]
}

///|
pub impl ControlValue for Double with fn to_control_tree(self) {
  Leaf(Value(self))
}

///|
pub impl ControlValue for Int32 with fn to_control_tree(self) {
  Leaf(Value(self.to_double()))
}

///|
pub impl ControlValue for ControlPattern with fn to_control_tree(self) {
  self.0
}

///|
/// Step through `values` evenly across each cycle.
/// Single-element and all-equal views fold to a fixed value.
#as_free_fn
pub fn ControlPattern::steps(values : ArrayView[Double]) -> ControlPattern {
  match values {
    [] => ControlPattern(Combine(Silence))
    [only] => ControlPattern(Leaf(Value(only)))
    [first, .. rest] => {
      let bits = first.reinterpret_as_int64()
      let mut all_equal = true
      for v in rest {
        if v.reinterpret_as_int64() != bits {
          all_equal = false
          break
        }
      }
      if all_equal {
        ControlPattern(Leaf(Value(first)))
      } else {
        ControlPattern(
          Combine(
            Sequence(
              ReadOnlyArray::makei(values.length(), i => Leaf(Value(values[i]))),
            ),
          ),
        )
      }
    }
  }
}

///|
/// Continuous signal sweeping between `low` and `high` (default `[0.0, 1.0]`)
/// once per cycle. Chain `.fast(...)` or `.slow(...)` to adjust its rate.
/// When `low` and `high` are bitwise-identical, folds to a fixed value.
#as_free_fn
pub fn ControlPattern::signal(
  shape : SignalShape,
  low~ : Double = 0.0,
  high~ : Double = 1.0,
) -> ControlPattern {
  if low.reinterpret_as_int64() == high.reinterpret_as_int64() {
    ControlPattern(Leaf(Value(low)))
  } else {
    ControlPattern(
      Leaf(Signal(shape, low~, high~, rate=@pattern.TimeScale::unit())),
    )
  }
}

///|
/// Sine LFO sweeping between `low` and `high` (default `[0.0, 1.0]`).
#as_free_fn
pub fn ControlPattern::sine(
  low~ : Double = 0.0,
  high~ : Double = 1.0,
) -> ControlPattern {
  ControlPattern::signal(Sine, low~, high~)
}

///|
/// Cosine LFO sweeping between `low` and `high` (default `[0.0, 1.0]`).
#as_free_fn
pub fn ControlPattern::cosine(
  low~ : Double = 0.0,
  high~ : Double = 1.0,
) -> ControlPattern {
  ControlPattern::signal(Cosine, low~, high~)
}

///|
/// Triangle LFO sweeping between `low` and `high` (default `[0.0, 1.0]`).
#as_free_fn
pub fn ControlPattern::triangle(
  low~ : Double = 0.0,
  high~ : Double = 1.0,
) -> ControlPattern {
  ControlPattern::signal(Triangle, low~, high~)
}

///|
/// Sawtooth LFO sweeping between `low` and `high` (default `[0.0, 1.0]`).
#as_free_fn
pub fn ControlPattern::saw(
  low~ : Double = 0.0,
  high~ : Double = 1.0,
) -> ControlPattern {
  ControlPattern::signal(Saw, low~, high~)
}

///|
/// Inverse sawtooth LFO sweeping between `low` and `high` (default `[0.0, 1.0]`).
#as_free_fn
pub fn ControlPattern::inverse_saw(
  low~ : Double = 0.0,
  high~ : Double = 1.0,
) -> ControlPattern {
  ControlPattern::signal(InverseSaw, low~, high~)
}

///|
/// Square LFO alternating between `low` and `high` (default `[0.0, 1.0]`).
#as_free_fn
pub fn ControlPattern::square(
  low~ : Double = 0.0,
  high~ : Double = 1.0,
) -> ControlPattern {
  ControlPattern::signal(Square, low~, high~)
}

///|
/// One-shot linear ramp from `low` to `high` (default `[0.0, 1.0]`).
#as_free_fn
pub fn ControlPattern::ramp(
  low~ : Double = 0.0,
  high~ : Double = 1.0,
) -> ControlPattern {
  ControlPattern::signal(Ramp, low~, high~)
}

///|
/// Run a `ControlPattern` faster by a positive factor.
pub fn[F : TimeFactor] ControlPattern::fast(
  self : ControlPattern,
  factor : F,
) -> ControlPattern raise @pattern.InvalidTimeScale {
  let scale = F::scale(factor)
  match self.0 {
    Leaf(Value(_)) => self
    Leaf(Signal(shape, low~, high~, rate~)) =>
      match rate.checked_times(scale) {
        Some(combined) =>
          ControlPattern(Leaf(Signal(shape, low~, high~, rate=combined)))
        None => ControlPattern(Combine(Fast(self.0, scale)))
      }
    _ => ControlPattern(Combine(Fast(self.0, scale)))
  }
}

///|
/// Stretch a `ControlPattern` by a positive factor.
pub fn[F : TimeFactor] ControlPattern::slow(
  self : ControlPattern,
  factor : F,
) -> ControlPattern raise @pattern.InvalidTimeScale {
  let scale = F::scale(factor)
  match self.0 {
    Leaf(Value(_)) => self
    Leaf(Signal(shape, low~, high~, rate~)) =>
      match rate.checked_times(scale.inverse()) {
        Some(combined) =>
          ControlPattern(Leaf(Signal(shape, low~, high~, rate=combined)))
        None => ControlPattern(Combine(Slow(self.0, scale)))
      }
    _ => ControlPattern(Combine(Slow(self.0, scale)))
  }
}

///|
/// Reverse each cycle of a `ControlPattern`.
pub fn ControlPattern::reverse(self : ControlPattern) -> ControlPattern {
  match self.0 {
    Leaf(Value(_)) => self
    _ => ControlPattern(Combine(Reverse(self.0)))
  }
}

///|
fn validate_control_tree(
  key : @control.Control,
  tree : PatternTree[ControlInput],
) -> Unit raise @pattern.InvalidControl {
  match tree {
    Leaf(Value(v)) =>
      if !key.admits(v) {
        raise @pattern.InvalidControl(key, v)
      }
    Leaf(Signal(_, low~, high~, ..)) => {
      guard key.admits(low) else { raise @pattern.InvalidControl(key, low) }
      guard key.admits(high) else { raise @pattern.InvalidControl(key, high) }
    }
    Combine(structure) =>
      structure.each_child(child => validate_control_tree(key, child))
  }
}

///|
/// Apply a fixed value (`Double` or `Int32`) or `ControlPattern` to `key`.
pub fn[V : ControlValue] Pattern::control(
  self : Pattern,
  key : @control.Control,
  value : V,
) -> Pattern raise @pattern.InvalidControl {
  let tree = V::to_control_tree(value)
  validate_control_tree(key, tree)
  Pattern::from_kind(Control(self.0, Common(key), tree))
}

///|
/// Multiply the level of every layer, keeping changes in dynamics.
pub fn[V : ControlValue] Pattern::gain(
  self : Pattern,
  level : V,
) -> Pattern raise @pattern.InvalidControl {
  self.control(Gain, level)
}

///|
/// Pan from left (-1) through center (0) to right (1).
pub fn[V : ControlValue] Pattern::pan(
  self : Pattern,
  position : V,
) -> Pattern raise @pattern.InvalidControl {
  self.control(Pan, position)
}

///|
/// Send a fraction of the sound to the shared room reverb (0 to 1).
pub fn[V : ControlValue] Pattern::room(
  self : Pattern,
  amount : V,
) -> Pattern raise @pattern.InvalidControl {
  self.control(ReverbSend, amount)
}

///|
/// Send a fraction of the sound to the tempo-synced delay (0 to 1).
pub fn[V : ControlValue] Pattern::delay(
  self : Pattern,
  amount : V,
) -> Pattern raise @pattern.InvalidControl {
  self.control(DelaySend, amount)
}

///|
/// Turn the music down on kick hits, by a fraction from 0 to 1.
pub fn[V : ControlValue] Pattern::duck(
  self : Pattern,
  depth : V,
) -> Pattern raise @pattern.InvalidControl {
  self.control(Duck, depth)
}
