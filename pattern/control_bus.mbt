///|
/// Automatic control buses (ADR-0067).
///
/// A sounding voice follows a control by reading a `ControlBus` in root time
/// (with every enclosing time transform applied), rather than re-matching
/// event fragments to voices per audio block.
///
/// `ControlSignal` builds and transforms exact-time control signals during
/// `score` compilation without exposing `pattern`'s internal `TimeMap`.
/// `ControlBus` pairs a control key with its root-time signal and optional
/// authored source atom, and `ControlTrace` exposes read-only evaluation and
/// repetition queries for voice playback.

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
/// One compiled control bus: the root-time signal for `key` together with the
/// authored source atom that produced it, when present.
#internal(score_compilation)
struct ControlBus {
  key : @control.Control
  signal : BusSignal
  source : @identity.SourceAtomId?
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
  /// Each piece of the map reads its child (one per slot) at the mapped
  /// time; a silent slot's child is `Absent`.
  Mapped(TimeMap, Array[BusSignal])
  /// The last child with a value wins, like the merge fold.
  Stack(Array[BusSignal])
  /// The product where both have a value, else whichever has one: nested
  /// `gain` merges.
  Product(BusSignal, BusSignal)
  /// As one step in each cycle, for `Ply` and `Drop`. All but these last three are read at a
  /// moment without asking for the step that plays there.
  Step(BusSignal)
  /// Each step is divided into so many.
  Ply(BusSignal, PlyCount)
  /// Steps are dropped with this probability, drawn from the seed.
  Drop(BusSignal, Probability, seed~ : Int32)
}

///|
fn BusSignal::eval(
  self : BusSignal,
  time : @time.Rational,
  side : @clock_grid.BoundarySide,
) -> @control.ControlValue raise QueryError {
  let moment = @clock_grid.Moment()
  moment.start(position(time), side, has_progress=true)
  self.eval_at(moment)
}

///|
/// A branch owns only its transformed clocks, so `moment` is as it was.
fn BusSignal::eval_at(
  self : BusSignal,
  moment : @clock_grid.Moment,
) -> @control.ControlValue raise QueryError {
  match self {
    Absent => @control.ControlValue::absent()
    Const(value) => @control.ControlValue(value)
    Continuous(f, _) => {
      let { time, side, .. } = moment
      @control.ControlValue(f(signal_time(time, side)))
    }
    Once(f, _) => @control.ControlValue(f(signal_time(moment.progress, After)))
    Mapped(map, children) => {
      let slot = map.slot_in(moment)
      guard map.child_index(slot) is Some(index) else {
        return @control.ControlValue::absent()
      }
      let entered = moment.copy()
      map.enter(entered, slot)
      children[index].eval_at(entered)
    }
    Step(child) | Ply(child, _) => child.eval_at(moment)
    Drop(_) =>
      match self.steps_at(moment) {
        [.., last] => last.value
        [] => @control.ControlValue::absent()
      }
    Stack(children) => {
      for i = children.length() - 1; i >= 0; i = i - 1 {
        let value = children[i].eval_at(moment)
        if !value.is_absent() {
          return value
        }
      }
      @control.ControlValue::absent()
    }
    Product(inner, outer) => inner.eval_at(moment).times(outer.eval_at(moment))
  }
}

///|
/// A step of a signal: where it is on the clock of the signal, and what it gives.
priv struct SignalStep {
  whole : @time.Span
  value : @control.ControlValue
}

///|
/// The steps with a value that play at `moment`.
fn BusSignal::steps_at(
  self : BusSignal,
  moment : @clock_grid.Moment,
) -> Array[SignalStep] raise QueryError {
  match self {
    Mapped(map, children) => {
      let slot = map.slot_in(moment)
      guard map.child_index(slot) is Some(index) else { return [] }
      let segment = map.segment_at(moment.cycle(), slot)
      let entered = moment.copy()
      map.enter(entered, slot)
      children[index]
      .steps_at(entered)
      .map(step => {
        ..step,
        whole: segment.convert_span(step.whole, to=Parent),
      })
    }
    Stack(children) => {
      let steps = []
      for child in children {
        steps.append(child.steps_at(moment))
      }
      steps
    }
    Ply(child, count) => {
      let at = as_rational(moment.time)
      child
      .steps_at(moment)
      .map(step => {
        ..step,
        whole: count.part_at(step.whole, at, moment.side),
      })
    }
    Drop(child, probability, seed~) =>
      child
      .steps_at(moment)
      .filter(step => probability.spares(step.whole.start, seed~))
    Absent | Const(_) | Continuous(_) | Once(_) | Product(_) | Step(_) => {
      let value = self.eval_at(moment)
      guard !value.is_absent() else { return [] }
      let cycle = moment.cycle()
      let whole = @time.Span(
        @time.Rational::from_int64(cycle),
        @time.Rational::from_int64(cycle + 1L),
      )
      [{ whole, value, }]
    }
  }
}

///|
/// The one of so many equal parts of `whole` that `at` is in, or ends at it if that is the
/// `side` that is meant.
fn PlyCount::part_at(
  self : PlyCount,
  whole : @time.Span,
  at : @time.Rational,
  side : @clock_grid.BoundarySide,
) -> @time.Span raise QueryError {
  try {
    let width = whole.end
      .sub_checked(whole.start)
      .div_checked(@time.Rational::from_int(self.value))
    let parts = at.sub_checked(whole.start).div_checked(width)
    let index = if side is Before { parts.ceil() - 1L } else { parts.floor() }
    let start = whole.start.add_checked(
      width.mul_checked(@time.Rational::from_int64(index)),
    )
    @time.Span(start, start.add_checked(width))
  } catch {
    _ => raise TimeOverflow
  }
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
      map.repeat_of(children.iter().map(child => child.repeat()))
    Stack(children) => Repeat::all(children.iter().map(c => c.repeat()))
    Product(inner, outer) => inner.repeat() & outer.repeat()
    Step(child) | Ply(child, _) => child.repeat()
    Drop(child, _, seed=_) => child.repeat().varying()
  }
}

///|
/// One control signal a provider gives a snapshot, in the snapshot's root time
/// with every enclosing transform applied: the curve the voices it controls
/// follow.
struct ControlTrace {
  signal : BusSignal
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
  self.signal.eval(time, After)
}

///|
/// The value just before `time`: its limit from below.
pub fn ControlTrace::value_before(
  self : ControlTrace,
  time : @time.Rational,
) -> @control.ControlValue raise QueryError {
  self.signal.eval(time, Before)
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
/// Opaque handle to a `BusSignal` for `score` compilation without exposing
/// `pattern`'s internal `TimeMap` representation.
#valtype
#internal(score_compilation)
struct ControlSignal {
  signal : BusSignal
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
  period? : Period,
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
/// What `map` makes of its `children`.
#internal(score_compilation)
pub fn ControlSignal::mapped(
  map : TimeMap,
  children : Array[ControlSignal],
) -> ControlSignal {
  if map.is_silent() {
    ControlSignal::absent()
  } else if map.is_identity() {
    children[0]
  } else {
    { signal: Mapped(map, children.map(child => child.signal)), }
  }
}

///|
/// This signal on the clock of `map`.
#internal(score_compilation)
pub fn ControlSignal::through(
  self : ControlSignal,
  map : TimeMap,
) -> ControlSignal {
  ControlSignal::mapped(map, [self])
}

///|
/// This signal where the child `index` of `map` plays. In the others there is none.
#internal(score_compilation)
pub fn ControlSignal::of_child(
  self : ControlSignal,
  map : TimeMap,
  index : Int32,
) -> ControlSignal {
  ControlSignal::mapped(
    map,
    Array::makei(map.child_count(), i => {
      if i == index {
        self
      } else {
        ControlSignal::absent()
      }
    }),
  )
}

///|
/// As one step in each cycle, whatever changes in it.
#internal(score_compilation)
pub fn ControlSignal::as_step(self : ControlSignal) -> ControlSignal {
  { signal: Step(self.signal), }
}

///|
/// Divide each step into `count`. Only `degrade_by` can tell.
#internal(score_compilation)
pub fn ControlSignal::ply(
  self : ControlSignal,
  count : PlyCount,
) -> ControlSignal {
  { signal: Ply(self.signal, count), }
}

///|
/// Drop steps as `Pat::degrade_by` drops events.
#internal(score_compilation)
pub fn ControlSignal::degrade_by(
  self : ControlSignal,
  probability : Probability,
  seed~ : Int32,
) -> ControlSignal {
  { signal: Drop(self.signal, probability, seed~), }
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
  self.signal.eval(time, After)
}

///|
/// Read this control signal at `moment`, which stays as it is.
#internal(score_compilation)
pub fn ControlSignal::read_at(
  self : ControlSignal,
  moment : @clock_grid.Moment,
) -> @control.ControlValue raise QueryError {
  self.signal.eval_at(moment)
}

///|
/// Repetition summary of this control signal.
#internal(score_compilation)
pub fn ControlSignal::repeat(self : ControlSignal) -> Repeat {
  self.signal.repeat()
}
