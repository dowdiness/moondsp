///|
/// Memoized O(V + E) bottom-up fold over a `PatternExpr` DAG.
fn[R] PatternExpr::fold_memo(
  self : PatternExpr,
  step : (PatternExpr, (PatternExpr) -> R) -> R,
) -> R {
  let memo : Map[PatternExpr, R] = Map([])
  letrec eval = (expr : PatternExpr) => {
    if memo.get(expr) is Some(cached) {
      return cached
    }
    let result = step(expr, eval)
    memo[expr] = result
    result
  }
  eval(self)
}

///|
/// Combine a slice of simultaneous layers using their `BitAnd` monoid.
fn[T : BitAnd] combine_all(layers : ArrayView[T], empty~ : T) -> T {
  let mut combined = empty
  for layer in layers {
    combined = combined & layer
  }
  combined
}

///|
/// Structural entry period of a pattern node.
/// `Silent` is the identity element of simultaneous combination (`&`).
priv enum EntryPeriod {
  Silent
  Every(@pattern.Period)
  Irregular
}

///|
fn EntryPeriod::one_cycle() -> EntryPeriod {
  Every(@pattern.Period::one())
}

///|
fn EntryPeriod::from_option(period : @pattern.Period?) -> EntryPeriod {
  match period {
    Some(p) => Every(p)
    None => Irregular
  }
}

///|
impl BitAnd for EntryPeriod with fn land(
  left : EntryPeriod,
  right : EntryPeriod,
) -> EntryPeriod {
  match (left, right) {
    (Silent, other) | (other, Silent) => other
    (Irregular, _) | (_, Irregular) => Irregular
    (Every(a), Every(b)) => EntryPeriod::from_option(a.lcm(b))
  }
}

///|
fn EntryPeriod::aligned_to(
  self : EntryPeriod,
  grid : @pattern.Period,
) -> EntryPeriod {
  match self {
    Silent => Silent
    Irregular => Irregular
    Every(period) => EntryPeriod::from_option(period.lcm(grid))
  }
}

///|
fn EntryPeriod::scaled_by(
  self : EntryPeriod,
  scale : @pattern.TimeScale,
) -> EntryPeriod {
  match self {
    Silent => Silent
    Irregular => Irregular
    Every(period) => EntryPeriod::from_option(period.scaled_by(scale))
  }
}

///|
fn EntryPeriod::to_period(self : EntryPeriod) -> @pattern.Period? {
  match self {
    Silent => Some(@pattern.Period::one())
    Every(period) => Some(period)
    Irregular => None
  }
}

///|
fn structure_entry_period(
  structure : PatternStructure[EntryPeriod],
) -> EntryPeriod {
  match structure {
    Silence => Silent
    Sequence(children) =>
      if children.is_empty() {
        Silent
      } else {
        combine_all(children[:], empty=Silent).aligned_to(
          @pattern.Period::one(),
        )
      }
    Stack(children) => combine_all(children[:], empty=Silent)
    Weighted(slots) => {
      let members = slots.members()
      if members.is_empty() {
        Silent
      } else {
        combine_all(members[:], empty=Silent).aligned_to(@pattern.Period::one())
      }
    }
    Reverse(child) => child.aligned_to(@pattern.Period::one())
    Fast(child, scale) => child.scaled_by(scale)
    Slow(child, scale) => child.scaled_by(scale.inverse())
    Iter(child, cycles) =>
      if cycles.count <= 1 {
        child
      } else {
        child.aligned_to(@pattern.Period::whole(cycles))
      }
    LoopCycle(child, span) =>
      match child {
        Silent => Silent
        _ => Every(@pattern.Period::whole(span.cycles))
      }
    Scramble(child, scramble) =>
      if scramble.is_identity() {
        child
      } else {
        child.aligned_to(@pattern.Period::one())
      }
    Ply(child, _) | Degrade(child, _, _) => child
    Euclid(child, rhythm) =>
      if rhythm.is_silent() {
        Silent
      } else {
        child.aligned_to(@pattern.Period::one())
      }
    Every(base, _, _) => base
  }
}

///|
/// Structural entry period of this `PatternExpr`, computed directly on the IR
/// DAG in O(V + E) time without lowering to `PatternDoc` or `PatternSnapshot`.
#internal(score_compilation)
pub fn PatternExpr::entry_period(self : PatternExpr) -> @pattern.Period? {
  self
  .fold_memo((expr, eval) => {
    match expr.kind {
      Play(_) => EntryPeriod::one_cycle()
      Chord(_, notes) =>
        if notes.is_empty() {
          Silent
        } else {
          EntryPeriod::one_cycle()
        }
      Reference(_, target, ..) => eval(target)
      Combine(structure) => structure_entry_period(structure.map(eval))
      Jux(base, _)
      | Instruments(base, _)
      | SetControl(base, _, _)
      | ModulateControl(base, _, _) => eval(base)
      Slice(base, indices, _) => {
        let base_period = eval(base)
        let selector_period = indices.fold(combine=structure_entry_period, leaf=_ => {
          EntryPeriod::one_cycle()
        })
        match (base_period, selector_period) {
          (Silent, _) | (_, Silent) => Silent
          (_, selector) => selector
        }
      }
    }
  })
  .to_period()
}

///|
/// Repetition behavior of a pattern node, including its signals and controls.
/// `Silent` is the identity element of simultaneous combination (`&`).
priv enum Repetition {
  Silent
  Sounding(@pattern.Repeat)
}

///|
fn Repetition::one_cycle() -> Repetition {
  Sounding(@pattern.Repeat::every_cycle())
}

///|
fn Repetition::map(
  self : Repetition,
  transform : (@pattern.Repeat) -> @pattern.Repeat,
) -> Repetition {
  match self {
    Silent => Silent
    Sounding(repeat) => Sounding(transform(repeat))
  }
}

///|
impl BitAnd for Repetition with fn land(left : Repetition, right : Repetition) -> Repetition {
  match (left, right) {
    (Silent, other) | (other, Silent) => other
    (Sounding(a), Sounding(b)) => Sounding(a & b)
  }
}

///|
fn Repetition::to_repeat(self : Repetition) -> @pattern.Repeat {
  match self {
    Silent => @pattern.Repeat::steady()
    Sounding(repeat) => repeat
  }
}

///|
fn fit_to_cycle_slots(slots : ArrayView[Repetition]) -> Repetition {
  if slots.is_empty() {
    Silent
  } else {
    Repetition::one_cycle() & combine_all(slots, empty=Silent)
  }
}

///|
fn structure_repetition(structure : PatternStructure[Repetition]) -> Repetition {
  match structure {
    Silence => Silent
    Sequence(children) => fit_to_cycle_slots(children[:])
    Stack(children) => combine_all(children[:], empty=Silent)
    Weighted(slots) => fit_to_cycle_slots(slots.members()[:])
    Reverse(child) => child.map(r => r.aligned_to(@pattern.Period::one()))
    Fast(child, scale) => child.map(r => r.scaled_by(scale))
    Slow(child, scale) => child.map(r => r.scaled_by(scale.inverse()))
    Iter(child, cycles) =>
      if cycles.count <= 1 {
        child
      } else {
        child.map(r => r.aligned_to(@pattern.Period::whole(cycles)))
      }
    LoopCycle(child, span) => child.map(r => r.looped(span.cycles))
    Scramble(child, scramble) =>
      if scramble.is_identity() {
        child
      } else {
        child.map(@pattern.Repeat::varying)
      }
    Ply(child, _) => child
    Euclid(child, rhythm) =>
      if rhythm.is_silent() {
        Silent
      } else {
        Repetition::one_cycle() & child
      }
    Degrade(child, probability, _) =>
      if probability.value() == 0.0 || probability.value() == 1.0 {
        child
      } else {
        child.map(@pattern.Repeat::varying)
      }
    Every(base, changed, every_n) => {
      let cadence = if every_n.count == 1 {
        @pattern.Period::one()
      } else {
        @pattern.Period::whole(every_n)
      }
      let branches = if every_n.count == 1 { changed } else { base & changed }
      branches.map(r => @pattern.Repeat::every(cadence) & r)
    }
  }
}

///|
fn control_input_repetition(input : ControlInput) -> Repetition {
  match input {
    Value(_) => Repetition::one_cycle()
    Signal(shape, rate~, ..) => {
      let base = match shape {
        Ramp => @pattern.Repeat::once_until(@time.Rational::one())
        _ => @pattern.Repeat::every_cycle()
      }
      Sounding(base.scaled_by(rate))
    }
  }
}

///|
/// How the events and controls of this `PatternExpr` repeat over time,
/// computed directly on the IR DAG in O(V + E) time without lowering.
#internal(score_compilation)
pub fn PatternExpr::repeat(self : PatternExpr) -> @pattern.Repeat {
  self
  .fold_memo((expr, eval) => {
    match expr.kind {
      Play(_) => Repetition::one_cycle()
      Chord(_, notes) =>
        if notes.is_empty() {
          Silent
        } else {
          Repetition::one_cycle()
        }
      Reference(_, target, ..) => eval(target)
      Combine(structure) => structure_repetition(structure.map(eval))
      Jux(base, changed) => eval(base) & eval(changed)
      Instruments(base, voices) => {
        let voice_repeat = voices.fold(combine=structure_repetition, leaf=_ => {
          Repetition::one_cycle()
        })
        eval(base) & voice_repeat
      }
      Slice(base, indices, _) => {
        let base_repeat = eval(base)
        let selector_repeat = indices.fold(combine=structure_repetition, leaf=_ => {
          Repetition::one_cycle()
        })
        match (base_repeat, selector_repeat) {
          (Silent, _) | (_, Silent) => Silent
          (sounding, selector) => sounding & selector
        }
      }
      SetControl(base, _, _) => eval(base)
      ModulateControl(base, values, _) => {
        let modulation = values.fold(
          combine=structure_repetition,
          leaf=control_input_repetition,
        )
        eval(base) & modulation
      }
    }
  })
  .to_repeat()
}

///|
/// Whether every independent top-level playback entry in this `PatternExpr`
/// repeats within the supported period (`@pattern.MAX_PERIOD`).
/// Matches `PatternSnapshot::can_loop` without lowering to `PatternDoc`.
#internal(score_compilation)
pub fn PatternExpr::can_loop(self : PatternExpr) -> Bool {
  match self.kind {
    Combine(Stack(children)) => children.iter().all(child => child.can_loop())
    Reference(_, target, ..)
    | SetControl(target, _, _)
    | ModulateControl(target, _, _)
    | Instruments(target, _) => target.can_loop()
    _ =>
      self.entry_period() is Some(period) &&
      period.cycles() <= @time.Rational(@pattern.MAX_PERIOD, 1L)
  }
}
