///|
/// The ways in which a structure is made of its children. The one place that says which
/// operation does what to time: events, voices, and controls all go through it.
priv enum Composition[N] {
  /// All at the same time. None of them is silence.
  Layers(Array[N])
  /// Each child on a clock of its own.
  Timed(@pattern.TimeMap, Array[N])
  Ply(N, @pattern.PlyCount)
  Degrade(N, @pattern.Probability, Int32?)
}

///|
fn[N] PatternStructure::composition(
  self : PatternStructure[N],
) -> Composition[N] {
  let map = match self {
    Silence | Sequence([]) => return Layers([])
    Stack(children) => return Layers(children.iter().collect())
    Ply(child, count) => return Ply(child, count)
    Degrade(child, probability, step) =>
      return Degrade(child, probability, step)
    Sequence(children) => @pattern.TimeMap::sequence(children.length())
    Weighted(slots) => @pattern.TimeMap::weighted(slots.weights())
    Turns(turns) => @pattern.TimeMap::turns(turns)
    Reverse(_) => @pattern.TimeMap::mirrored()
    Fast(_, scale) => @pattern.TimeMap::scaled(scale)
    Slow(_, scale) => @pattern.TimeMap::scaled(scale.inverse())
    Shift(_, delta) => @pattern.TimeMap::shifted(delta)
    Iter(_, cycles) => @pattern.TimeMap::rotated(cycles)
    LoopCycle(_, span) => @pattern.TimeMap::looped(span)
    Scramble(_, scramble) => @pattern.TimeMap::scrambled(scramble)
    Euclid(_, rhythm) => @pattern.TimeMap::euclid(rhythm)
    Every(_, _, cycles) => @pattern.TimeMap::every(cycles)
  }
  let children = []
  self.each_child(child => children.push(child))
  Timed(map, children)
}

///|
/// The events of a structure, given those of each child. `entered` tells a value the way from
/// the clock of its child, and `dropped` says what is left of a child whose events are dropped
/// with some probability.
fn[N, A] PatternStructure::play(
  self : PatternStructure[N],
  child : (N) -> @pattern.Pat[A],
  entered? : (A, @pattern.Way) -> A,
  dropped~ : (N, @pattern.Pat[A], @pattern.Probability, Int32?) -> @pattern.Pat[
    A,
  ],
) -> @pattern.Pat[A] {
  match self.composition() {
    Layers(children) => @pattern.stack(children.map(child))
    Timed(map, children) =>
      @pattern.Pat::mapped(map, children.map(child), entered?)
    Ply(node, count) => child(node).ply(count)
    Degrade(node, probability, step) =>
      dropped(node, child(node), probability, step)
  }
}

///|
/// The events of a tree that play, with the draws of its seeds.
fn[L, A] PatternTree::play(
  self : PatternTree[L],
  leaf~ : (L) -> A,
  seed~ : (L) -> @identity.ContentSeed,
  entered? : (A, @pattern.Way) -> A,
) -> @pattern.Pat[A] {
  match self {
    Leaf(value) => @pattern.Pat::pure(leaf(value))
    Combine(structure) =>
      structure.play(child => child.play(leaf~, seed~, entered?), entered?, dropped=(
        child,
        pat,
        probability,
        step,
      ) => {
        pat.degrade_by(
          probability,
          seed=child.drop_seed(probability, step, seed),
        )
      })
  }
}

///|
/// What the steps of this tree are dropped by. A seed takes time to make, and only what can
/// go both ways is drawn.
fn[L] PatternTree::drop_seed(
  self : PatternTree[L],
  probability : @pattern.Probability,
  step : Int32?,
  leaf : (L) -> @identity.ContentSeed,
) -> Int32 {
  if probability.is_certain() {
    0
  } else {
    degrade_rng_seed(self.fold(combine=seed_structure, leaf~), step)
  }
}

///|
/// The values of a control as they play, with the draws of its seeds.
fn PatternTree::control_signal(
  self : PatternTree[ControlInput],
  control : ScoreControl,
) -> @pattern.ControlSignal {
  match self {
    Leaf(input) => compile_control_input(input).as_step()
    Combine(Ply(child, count)) => child.control_signal(control).ply(count)
    Combine(Degrade(child, probability, step)) => {
      let seed = child.drop_seed(probability, step, input => {
        seed_control_input(control, input)
      })
      child.control_signal(control).degrade_by(probability, seed~)
    }
    Combine(structure) =>
      compile_control_structure(
        structure.map(child => child.control_signal(control)),
      )
  }
}
