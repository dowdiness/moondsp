///|
/// Every expression under this one, each once and after its children. Walks
/// with a list of its own: a chain of methods can be deeper than the call stack
/// of a JavaScript engine. What is `known` is left out, with all under it.
fn PatternExpr::children_first(
  self : PatternExpr,
  known~ : (PatternExpr) -> Bool = _ => false,
) -> Array[PatternExpr] {
  let seen : Set[PatternExpr] = Set([])
  let order = []
  let pending = [(self, false)]
  while pending.pop() is Some((expr, children_done)) {
    if children_done {
      order.push(expr)
    } else if !known(expr) && seen.insert_and_check(expr) {
      pending.push((expr, true))
      expr.each_child(child => pending.push((child, false)))
    }
  }
  order
}

///|
/// What `step` makes of every expression under this one, in O(V + E). `step`
/// gets a function that gives the result of a child. What `table` has already
/// is kept.
fn[R] PatternExpr::fold_table(
  self : PatternExpr,
  table~ : Map[PatternExpr, R] = Map([]),
  step : (PatternExpr, (PatternExpr) -> R) -> R,
) -> Map[PatternExpr, R] {
  for expr in self.children_first(known=expr => table.contains(expr)) {
    table[expr] = step(expr, child => table[child])
  }
  table
}

///|
fn[R] PatternExpr::fold_memo(
  self : PatternExpr,
  step : (PatternExpr, (PatternExpr) -> R) -> R,
) -> R {
  self.fold_table(step)[self]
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
fn EntryPeriod::in_turn(
  self : EntryPeriod,
  cycles : @time.CycleCount,
  lap~ : @time.CycleCount,
) -> EntryPeriod {
  match self {
    Silent => Silent
    Irregular => Irregular
    Every(period) => EntryPeriod::from_option(period.in_turn(cycles, lap~))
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
    Turns(turns) =>
      combine_all(
        turns.with_cycles((part, cycles) => part.in_turn(cycles, lap=turns.lap)),
        empty=Silent,
      )
    Reverse(child) => child.aligned_to(@pattern.Period::one())
    Fast(child, scale) => child.scaled_by(scale)
    Slow(child, scale) => child.scaled_by(scale.inverse())
    Shift(child, _) => child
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
/// DAG in O(V + E) time.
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
      Jux(base, _) | Instruments(base, _) | Control(base, _, _) => eval(base)
      Retrigger(base, Slice(indices, _)) =>
        retriggered_entry_period(eval(base), indices)
      Retrigger(base, Struct(rhythm)) =>
        retriggered_entry_period(eval(base), rhythm)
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
    Repetition::one_cycle() &
    combine_all(slots, empty=Silent).map(@pattern.Repeat::settled_with_cycle)
  }
}

///|
fn structure_repetition(structure : PatternStructure[Repetition]) -> Repetition {
  match structure {
    Silence => Silent
    Sequence(children) => fit_to_cycle_slots(children[:])
    Stack(children) => combine_all(children[:], empty=Silent)
    Weighted(slots) => fit_to_cycle_slots(slots.members()[:])
    Turns(turns) =>
      combine_all(
        turns.with_cycles((part, cycles) => {
          part.map(r => r.in_turn(cycles, lap=turns.lap))
        }),
        empty=Silent,
      )
    Reverse(child) => child.map(r => r.aligned_to(@pattern.Period::one()))
    Fast(child, scale) => child.map(r => r.scaled_by(scale))
    Slow(child, scale) => child.map(r => r.scaled_by(scale.inverse()))
    Shift(child, delta) => child.map(r => r.shifted(delta))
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
        fit_to_cycle_slots([child])
      }
    Degrade(child, probability, _) =>
      if probability.value == 0.0 || probability.value == 1.0 {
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
      Retrigger(base, Slice(indices, _)) =>
        retriggered_repetition(eval(base), indices)
      Retrigger(base, Struct(rhythm)) =>
        retriggered_repetition(eval(base), rhythm)
      Control(base, _, Leaf(Value(_))) => eval(base)
      Control(base, _, values) => {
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
/// Per-node summary of independent playback member periods, mirroring
/// `mini/score_projection.mbt` so editor admission and playback compilation
/// always agree on `EntryPeriod`, including transforms over `Stack` and
/// silent layers.
priv struct LoopSummary {
  /// Whole period of this node (even when `members` is empty, e.g. `s("~").slow(1025)`).
  whole : @time.Rational?
  /// Deduplicated periods of each independent playback member emitted by this node.
  /// Empty iff the node emits no playback members.
  members : Array[@time.Rational?]
}

///|
priv enum LoopClockMap {
  Scale(@pattern.TimeScale)
  WholeCycles(Int32)
  FixedCycles(Int32)
  InTurn(@time.CycleCount, lap~ : @time.CycleCount)
}

///|
fn LoopClockMap::apply(
  self : LoopClockMap,
  period : @time.Rational?,
) -> @time.Rational? {
  match (self, period) {
    (FixedCycles(n), _) => Some(@time.Rational::from_int(n))
    (_, None) => None
    (Scale(rate), Some(p)) =>
      Some(p.div_checked(rate.factor)) catch {
        _ => None
      }
    (InTurn(cycles, lap~), Some(p)) =>
      Some(@pattern.Period(p))
      .bind(p => p.in_turn(cycles, lap~))
      .map(p => p.cycles) catch {
        _ => None
      }
    (WholeCycles(n), Some(p)) =>
      Some(p.lcm(@time.Rational::from_int(n))) catch {
        _ => None
      }
  }
}

///|
fn common_loop_period(
  a : @time.Rational?,
  b : @time.Rational?,
) -> @time.Rational? {
  if a == b {
    return a
  }
  a.bind(x => b.bind(y => Some(x.lcm(y)) catch { _ => None }))
}

///|
fn push_unique_period(
  out : Array[@time.Rational?],
  period : @time.Rational?,
) -> Unit {
  if !out.contains(period) {
    out.push(period)
  }
}

///|
fn LoopSummary::silent() -> LoopSummary {
  { whole: Some(@time.Rational::one()), members: [], }
}

///|
fn LoopSummary::unit() -> LoopSummary {
  {
    whole: Some(@time.Rational::one()),
    members: [Some(@time.Rational::one())],
  }
}

///|
fn LoopSummary::single(whole : @time.Rational?) -> LoopSummary {
  { whole, members: [whole], }
}

///|
fn LoopSummary::map_clock(
  self : LoopSummary,
  clock_map : LoopClockMap,
) -> LoopSummary {
  let whole = clock_map.apply(self.whole)
  if self.members.is_empty() {
    { whole, members: [], }
  } else {
    let members : Array[@time.Rational?] = []
    for p in self.members {
      push_unique_period(members, clock_map.apply(p))
    }
    { whole, members, }
  }
}

///|
fn loop_slots(children : ArrayView[LoopSummary]) -> LoopSummary {
  let whole = children.fold(init=Some(@time.Rational::one()), (p, child) => {
    common_loop_period(p, child.whole)
  })
  LoopSummary::single(whole)
}

///|
fn structure_loop_summary(
  structure : PatternStructure[LoopSummary],
) -> LoopSummary {
  match structure {
    Silence => LoopSummary::silent()
    Sequence(children) => loop_slots(children[:])
    Weighted(slots) => loop_slots(slots.members()[:])
    Stack(children) => {
      let mut has_any = false
      let mut whole : @time.Rational? = Some(@time.Rational::one())
      let members : Array[@time.Rational?] = []
      for child in children {
        if child.members.is_empty() {
          continue
        }
        if !has_any {
          whole = child.whole
          has_any = true
        } else {
          whole = common_loop_period(whole, child.whole)
        }
        for p in child.members {
          push_unique_period(members, p)
        }
      }
      if !has_any {
        LoopSummary::silent()
      } else {
        { whole, members, }
      }
    }
    Turns(turns) =>
      turns
      .with_cycles((part, cycles) => {
        LoopClockMap::InTurn(cycles, lap=turns.lap).apply(part.whole)
      })
      .iter()
      .fold(init=Some(@time.Rational::one()), common_loop_period)
      |> LoopSummary::single
    Reverse(child) =>
      if child.members.is_empty() {
        child
      } else {
        child.map_clock(WholeCycles(1))
      }
    Fast(child, rate) => child.map_clock(Scale(rate))
    Slow(child, rate) => child.map_clock(Scale(rate.inverse()))
    Shift(child, _) => child
    Iter(child, cycles) =>
      if cycles.count <= 1 {
        child
      } else {
        child.map_clock(WholeCycles(cycles.count))
      }
    LoopCycle(child, span) => child.map_clock(FixedCycles(span.cycles.count))
    Scramble(child, _) => child.map_clock(WholeCycles(1))
    Ply(child, _) | Degrade(child, _, _) => child
    Euclid(child, _) =>
      LoopSummary::single(LoopClockMap::WholeCycles(1).apply(child.whole))
    Every(base, changed, _) =>
      if base.members.is_empty() && changed.members.is_empty() {
        base
      } else {
        LoopSummary::single(base.whole)
      }
  }
}

///|
/// Whether every independent playback member in this `PatternExpr` repeats
/// within `@pattern.MAX_PERIOD`, computed in memoized O(V + E) time over the
/// IR DAG to match playback projection (`mini/score_projection.mbt`).
#internal(score_compilation)
pub fn PatternExpr::can_loop(self : PatternExpr) -> Bool {
  let summary = self.fold_memo((expr, eval) => {
    match expr.kind {
      Play(_) => LoopSummary::unit()
      Chord(_, notes) =>
        if notes.is_empty() {
          LoopSummary::silent()
        } else {
          LoopSummary::unit()
        }
      Combine(structure) => structure_loop_summary(structure.map(eval))
      Reference(_, target, ..)
      | Instruments(target, _)
      | Control(target, _, _) => eval(target)
      Jux(base, changed) => {
        let b = eval(base)
        let ch = eval(changed)
        if b.members.is_empty() && ch.members.is_empty() {
          b
        } else {
          LoopSummary::single(b.whole)
        }
      }
      Retrigger(base, Slice(indices, _)) =>
        retriggered_loop_summary(eval(base), indices)
      Retrigger(base, Struct(rhythm)) =>
        retriggered_loop_summary(eval(base), rhythm)
    }
  })
  let max_period = @time.Rational(@pattern.MAX_PERIOD, 1L)
  summary.members.iter().all(period => period is Some(p) && p <= max_period)
}

///|
fn[T] retriggered_entry_period(
  base_period : EntryPeriod,
  selector : PatternTree[T],
) -> EntryPeriod {
  let selector_period = selector.fold(combine=structure_entry_period, leaf=_ => {
    EntryPeriod::one_cycle()
  })
  match (base_period, selector_period) {
    (Silent, _) | (_, Silent) => Silent
    (_, selector) => selector
  }
}

///|
fn[T] retriggered_repetition(
  base_repeat : Repetition,
  selector : PatternTree[T],
) -> Repetition {
  let selector_repeat = selector.fold(combine=structure_repetition, leaf=_ => {
    Repetition::one_cycle()
  })
  match (base_repeat, selector_repeat) {
    (Silent, _) | (_, Silent) => Silent
    (sounding, selector) => sounding & selector
  }
}

///|
fn[T] retriggered_loop_summary(
  b : LoopSummary,
  selector : PatternTree[T],
) -> LoopSummary {
  let provider = selector.fold(combine=structure_loop_summary, leaf=_ => {
    LoopSummary::unit()
  })
  if b.members.is_empty() || provider.members.is_empty() {
    LoopSummary::silent()
  } else {
    LoopSummary::single(provider.whole)
  }
}
