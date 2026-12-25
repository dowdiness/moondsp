///|
/// Automatic control buses (ADR-0019).
///
/// A sounding voice follows a control by reading a bus, instead of the
/// scheduler re-matching each block's event fragments to voices. Lowering
/// derives one bus per `MergeControl` occurrence and control key: the control
/// with every enclosing time transform applied, so it is in root time. Each
/// event records which bus each control key reads.
///
/// An event's payload holds only its own values: lowering never writes a bus
/// value into it. A bound key reads its bus nested over its own value by the
/// key's `Control::nesting`, so the event's own value is the innermost
/// occurrence of that key. Bus values enter a payload only where controls
/// leave lowering (`project_controls`).
///
/// Compiled subtrees keep their buses in their own local time, and every
/// enclosing node wraps them with its transform, so the lowering cache can
/// share a subtree's buses wherever the subtree is reused.

///|
/// Combine an outer signal over an inner one by `nesting`.
fn nested_signal(
  nesting : @control.Nesting,
  inner : BusSignal,
  outer : BusSignal,
) -> BusSignal {
  match nesting {
    Override => Stack([inner, outer])
    Multiply => Product(inner, outer)
  }
}

///|
/// One bus of a compiled subtree: the signal one `MergeControl` gives `key`,
/// and the authored signal the merge's provider compiles, when it is one.
#internal(score_compilation)
pub struct ControlBus {
  priv key : @control.Control
  priv signal : BusSignal
  priv source : @identity.SourceAtomId?
}

///|
fn place_signal(signal : BusSignal, placement : Placement) -> BusSignal {
  if placement.is_identity() {
    signal
  } else {
    Mapped(Affine(placement), [signal])
  }
}

///|
/// A control as a function of exact time, with gaps (`Absent`).
priv enum BusSignal {
  /// No value anywhere.
  Absent
  /// The same value everywhere; never `NaN` (see `BusSignal::of_value`).
  Const(Double)
  /// A function of `SignalTime`, as `continuous` takes
  /// it, and the cycles after which it repeats, when it does. A `NaN` result
  /// counts as absent.
  Continuous((SignalTime) -> Double, Period?)
  Once((SignalTime) -> Double, @time.Rational?)
  /// Subtract entry before the route scales age. Position is unchanged.
  /// Each piece of the map reads its child (one per slot) at the mapped
  /// time; a silent slot's child is `Absent`.
  Mapped(TimeMap, Array[BusSignal])
  /// `(n, plain, transformed)`: cycles ≡ 0 mod n read `transformed`.
  Every(@time.CycleCount, BusSignal, BusSignal)
  /// The last child with a value wins, like the merge fold.
  Stack(Array[BusSignal])
  /// The product where both have a value, else whichever has one: nested
  /// `gain` merges.
  Product(BusSignal, BusSignal)
  /// `(presence, left, right)`: right-hand values override left where the
  /// left has an event. `presence` is present exactly there, so a left
  /// event that does not set this key still takes the right-hand value.
}

///|
fn BusSignal::eval(
  self : BusSignal,
  time : @time.Rational,
  before : Bool,
) -> @control.ControlValue raise QueryError {
  let t = position(time)
  self.eval_at(t, before, t, before)
}

///|
/// Reflection changes which side of the position is sampled. It does not
/// reverse the age of a one-shot. A branch owns only its transformed clocks.
fn BusSignal::eval_at(
  self : BusSignal,
  t : @clock_grid.Position,
  before : Bool,
  age : @clock_grid.Position,
  age_before : Bool,
) -> @control.ControlValue raise QueryError {
  match self {
    Absent => @control.ControlValue::absent()
    Const(value) => @control.ControlValue(value)
    Continuous(f, _) => @control.ControlValue(f(signal_time(t, before)))
    Once(f, _) => @control.ControlValue(f(signal_time(age, age_before)))
    Mapped(map, children) => {
      let cycle = if map is Affine(_) { 0L } else { cycle_at(t, before) }
      let slot = map.slot_at(t, before)
      let segment = map.segment_at(cycle, slot)
      let child = t.copy()
      segment.convert_position(child, to=Local)
      let elapsed = if map is Affine(_) {
        let next = age.copy()
        segment.convert_position(next, to=Local)
        next
      } else {
        age
      }
      children[map.child_index(slot)].eval_at(
        child,
        if segment is Reflected(..) {
          !before
        } else {
          before
        },
        elapsed,
        age_before,
      )
    }
    Every(n, plain, transformed) => {
      let child = if cycle_at(t, before) % n.count.to_int64() == 0L {
        transformed
      } else {
        plain
      }
      child.eval_at(t, before, age, age_before)
    }
    Stack(children) => {
      for i = children.length() - 1; i >= 0; i = i - 1 {
        let value = children[i].eval_at(t, before, age, age_before)
        if !value.is_absent() {
          return value
        }
      }
      @control.ControlValue::absent()
    }
    Product(inner, outer) =>
      inner
      .eval_at(t, before, age, age_before)
      .times(outer.eval_at(t, before, age, age_before))
  }
}

///|
fn cycle_at(t : @clock_grid.Position, before : Bool) -> Int64 raise QueryError {
  if before && t.c == -9223372036854775808L && t.numerator() == 0L {
    raise TimeOverflow
  }
  t.cycle(before)
}

///|
/// The signal is read by position, except its one-shots, which are read by age.
fn BusSignal::repeat(self : BusSignal) -> Repeat {
  match self {
    Absent | Const(_) => Repeat::steady()
    Continuous(_, period) =>
      { settles: Already, then: Continuation::of(period), }
    Once(_, end) => { settles: end.map_or(Never, e => At(e)), then: Steady, }
    Mapped(map, children) =>
      map.repeat(Repeat::all(children.iter().map(child => child.repeat())))
    Every(n, plain, transformed) =>
      Repeat::every(Period::whole(n)) & plain.repeat() & transformed.repeat()
    Stack(children) => Repeat::all(children.iter().map(c => c.repeat()))
    Product(inner, outer) => inner.repeat() & outer.repeat()
  }
}

///|
/// One control signal a provider gives a snapshot, in the snapshot's root time
/// with every enclosing transform applied: the curve the voices it controls
/// follow.
pub struct ControlTrace {
  priv signal : BusSignal
}

///|
fn ControlTrace::ControlTrace(signal : BusSignal) -> ControlTrace {
  { signal, }
}

///|
/// The trace moved onto the parent clock by `placement`.
pub fn ControlTrace::placed(
  self : ControlTrace,
  placement : Placement,
) -> ControlTrace {
  ControlTrace(place_signal(self.signal, placement))
}

///|
/// The value at `time`, as a voice following this trace reads it.
pub fn ControlTrace::value_at(
  self : ControlTrace,
  time : @time.Rational,
) -> @control.ControlValue raise QueryError {
  self.signal.eval(time, false)
}

///|
/// The value just before `time`: its limit from below.
pub fn ControlTrace::value_before(
  self : ControlTrace,
  time : @time.Rational,
) -> @control.ControlValue raise QueryError {
  self.signal.eval(time, true)
}

///|
/// The cycles after which the trace repeats, not necessarily whole. `None`
/// when a time function declares no period, or the period is longer than 1024
/// cycles.
pub fn ControlTrace::period(self : ControlTrace) -> Period? {
  self.signal.repeat().bounded().from_start()
}

///|
/// The cycle at which a trace containing a one-shot signal finishes its
/// one-shot change (at least 0), when finite. `None` when the trace has no
/// one-shot signal or contains an unbounded signal.
pub fn ControlTrace::change_end(self : ControlTrace) -> @time.Rational? {
  guard self.signal.repeat().bounded()
    is { settles: At(end), then: Steady | Repeats(_), } else {
    return None
  }
  Some(@cmp.maximum(end, @time.Rational::zero()))
}

///|
/// The cycles after which the trace repeats once any one-shot change has
/// ended. `None` when the trace settles to a constant or is unbounded.
pub fn ControlTrace::tail_period(self : ControlTrace) -> Period? {
  guard self.signal.repeat().bounded()
    is { settles: Already | At(_), then: Repeats(period), } else {
    return None
  }
  Some(period)
}

///|
fn BusSignal::of_value(value : Double) -> BusSignal {
  if @control.ControlValue(value).is_absent() {
    Absent
  } else {
    Const(value)
  }
}

///|
/// This signal through a time map.
fn BusSignal::through(self : BusSignal, map : TimeMap) -> BusSignal {
  Mapped(map, [self])
}

///|
fn euclid_slots(rhythm : @rhythm.Rhythm, hit : BusSignal) -> BusSignal {
  guard !rhythm.is_silent() else { return Absent }
  Mapped(
    TimeMap::sequence(rhythm.steps()),
    Array::makei(rhythm.steps(), i => if rhythm[i] { hit } else { Absent }),
  )
}

///|
fn slot_signals(
  count : Int32,
  index : Int32,
  hit : BusSignal,
) -> Array[BusSignal] {
  Array::makei(count, i => if i == index { hit } else { Absent })
}

///|
/// Opaque handle to a `BusSignal` for `score` compilation without exposing
/// `pattern`'s internal `TimeMap` representation.
#valtype
#internal(score_compilation)
pub struct ControlSignal {
  priv signal : BusSignal
}

///|
#internal(score_compilation)
pub fn ControlSignal::absent() -> ControlSignal {
  { signal: Absent, }
}

///|
#internal(score_compilation)
pub fn ControlSignal::of_value(value : Double) -> ControlSignal {
  { signal: BusSignal::of_value(value), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::continuous(
  f : (SignalTime) -> Double,
  period : Period?,
) -> ControlSignal {
  { signal: Continuous(f, period), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::once(
  f : (SignalTime) -> Double,
  duration~ : @time.Rational = @time.Rational::from_int(1),
) -> ControlSignal {
  { signal: Once(f, Some(duration)), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::fast(
  self : ControlSignal,
  scale : TimeScale,
) -> ControlSignal {
  { signal: self.signal.through(TimeTransform::Fast(scale).time_map()), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::slow(
  self : ControlSignal,
  scale : TimeScale,
) -> ControlSignal {
  { signal: self.signal.through(TimeTransform::Slow(scale).time_map()), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::reverse(self : ControlSignal) -> ControlSignal {
  { signal: self.signal.through(MirrorCycles), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::iter(
  self : ControlSignal,
  cycles : @time.CycleCount,
) -> ControlSignal {
  match TimeMap::rotate(cycles) {
    Some(map) => { signal: self.signal.through(map), }
    None => self
  }
}

///|
#internal(score_compilation)
pub fn ControlSignal::shift(
  self : ControlSignal,
  delta : @time.Rational,
) -> ControlSignal {
  if delta.is_zero() {
    self
  } else {
    { signal: self.signal.through(TimeMap::shifted(delta)), }
  }
}

///|
#internal(score_compilation)
pub fn ControlSignal::loop_cycle(
  self : ControlSignal,
  span : @time.CycleLoop,
) -> ControlSignal {
  { signal: self.signal.through(LoopCycles(span)), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::scramble(
  self : ControlSignal,
  scramble : Scramble,
) -> ControlSignal {
  { signal: self.signal.through(ScrambleSlots(scramble)), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::euclid(
  self : ControlSignal,
  rhythm : @rhythm.Rhythm,
) -> ControlSignal {
  { signal: euclid_slots(rhythm, self.signal), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::every(
  cycles : @time.CycleCount,
  plain : ControlSignal,
  transformed : ControlSignal,
) -> ControlSignal {
  { signal: Every(cycles, plain.signal, transformed.signal), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::sequence(
  children : ArrayView[ControlSignal],
) -> ControlSignal {
  {
    signal: Mapped(
      TimeMap::sequence(children.length()),
      Array::makei(children.length(), i => children[i].signal),
    ),
  }
}

///|
#internal(score_compilation)
pub fn ControlSignal::weighted(
  children : Array[ControlSignal],
  weights : Array[Int32],
) -> ControlSignal {
  { signal: Mapped(TimeMap::weighted(weights), children.map(c => c.signal)), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::stack(
  children : ArrayView[ControlSignal],
) -> ControlSignal {
  { signal: Stack(Array::makei(children.length(), i => children[i].signal)), }
}

///|
#internal(score_compilation)
pub fn ControlSignal::sequence_slot(
  count : Int32,
  index : Int32,
  signal : ControlSignal,
) -> ControlSignal {
  {
    signal: Mapped(
      TimeMap::sequence(count),
      slot_signals(count, index, signal.signal),
    ),
  }
}

///|
#internal(score_compilation)
pub fn ControlSignal::weighted_slot(
  weights : Array[Int32],
  index : Int32,
  signal : ControlSignal,
) -> ControlSignal {
  {
    signal: Mapped(
      TimeMap::weighted(weights),
      slot_signals(weights.length(), index, signal.signal),
    ),
  }
}

///|
#internal(score_compilation)
pub fn ControlBus::ControlBus(
  key~ : @control.Control,
  signal~ : ControlSignal,
  source? : @identity.SourceAtomId,
) -> ControlBus {
  { key, signal: signal.signal, source, }
}

///|
#internal(score_compilation)
pub fn ControlBus::map_control_signal(
  self : ControlBus,
  f : (ControlSignal) -> ControlSignal,
) -> ControlBus {
  { ..self, signal: f({ signal: self.signal, }).signal, }
}

///|
/// Merge outer control buses over inner buses using each key's nesting rule.
#internal(score_compilation)
pub fn ControlBus::merge(
  inner : ArrayView[ControlBus],
  outer : ArrayView[ControlBus],
) -> Array[ControlBus] {
  let buses : Array[ControlBus] = []
  for bus in inner {
    if !outer.any(control => control.key == bus.key) {
      buses.push(bus)
    }
  }
  for { key, signal, source, } in outer {
    buses.push({ key, signal, source, })
    for bus in inner {
      if bus.key == key {
        buses.push({
          key,
          signal: nested_signal(key.nesting(), bus.signal, signal),
          source,
        })
      }
    }
  }
  buses
}

///|
/// Extract all `ControlTrace`s authored by `source`, preserving bus order.
#internal(score_compilation)
pub fn ControlBus::traces_for(
  buses : ArrayView[ControlBus],
  source : @identity.SourceAtomId,
) -> Array[ControlTrace] {
  let out : Array[ControlTrace] = []
  for bus in buses {
    if bus.source == Some(source) {
      out.push(ControlTrace(bus.signal))
    }
  }
  out
}

///|
/// Combine an outer control signal over `self` using `nesting`.
#internal(score_compilation)
pub fn ControlSignal::nest(
  self : ControlSignal,
  nesting : @control.Nesting,
  outer : ControlSignal,
) -> ControlSignal {
  { signal: nested_signal(nesting, self.signal, outer.signal), }
}

///|
/// Evaluate this control signal at `time`.
#internal(score_compilation)
pub fn ControlSignal::value_at(
  self : ControlSignal,
  time : @time.Rational,
) -> @control.ControlValue raise QueryError {
  self.signal.eval(time, false)
}

///|
/// Repetition summary of this control signal.
#internal(score_compilation)
pub fn ControlSignal::repeat(self : ControlSignal) -> Repeat {
  self.signal.repeat()
}
