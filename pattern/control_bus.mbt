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
/// An outer value over an inner one by `nesting`. Where the outer has no
/// value, the inner applies alone.
fn nested_value(
  nesting : @control.Nesting,
  inner : @control.ControlValue,
  outer : @control.ControlValue,
) -> @control.ControlValue {
  match nesting {
    Override => outer.or_else(inner)
    Multiply => inner.times(outer)
  }
}

///|
/// `nested_value` as a signal: an outer signal over an inner one.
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
/// The bus one control key reads. Shared and never mutated.
priv struct BusBinding {
  key : @control.Control
  bus : Int32
}

///|
/// The signal this key reads: its bus over the event's own value, if any.
fn BusBinding::signal(
  self : BusBinding,
  own : ControlMap,
  bus : BusSignal,
) -> BusSignal {
  match own.get(self.key) {
    Some(value) =>
      nested_signal(self.key.nesting(), BusSignal::of_value(value), bus)
    None => bus
  }
}

///|
/// Evaluate the signal at an exact time without building it.
fn BusBinding::eval(
  self : BusBinding,
  own : ControlMap,
  bus : BusSignal,
  time : @time.Rational,
) -> @control.ControlValue raise QueryError {
  let outer = bus.eval(time, false)
  match own.get(self.key) {
    Some(value) =>
      nested_value(self.key.nesting(), @control.ControlValue(value), outer)
    None => outer
  }
}

///|
let no_bus_bindings : FixedArray[BusBinding] = []

///|
fn bus_binding_for(
  bindings : FixedArray[BusBinding],
  key : @control.Control,
) -> BusBinding? {
  for binding in bindings {
    if binding.key == key {
      return Some(binding)
    }
  }
  None
}

///|
/// One bus of a compiled subtree: the signal one `MergeControl` gives `key`,
/// and the authored signal the merge's provider compiles, when it is one.
priv struct ControlBus {
  key : @control.Control
  signal : BusSignal
  source : @identity.SourceAtomId?
}

///|
/// The authored signal a control-provider subtree compiles: the one source of
/// its continuous leaves, through time transforms and references. One signal
/// for several keys is a stack with a leaf for each.
fn[A] signal_source(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
) -> @identity.SourceAtomId? {
  guard nodes.get(id.value()) is Some(entry) else { return None }
  match entry.node {
    Continuous(_, _, _, source) => source
    Reference(definition, _, ..) =>
      signal_source(definition.nodes, definition.root)
    Fast(child, _)
    | Slow(child, _)
    | Rev(child)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _)
    | Ply(child, _) => signal_source(nodes, child)
    Stack([first, .. rest], ..) => {
      let source = signal_source(nodes, first)
      if rest.all(child => signal_source(nodes, child) == source) {
        source
      } else {
        None
      }
    }
    _ => None
  }
}

///|
fn ControlBus::map_signal(
  self : ControlBus,
  f : (BusSignal) -> BusSignal,
) -> ControlBus {
  { ..self, signal: f(self.signal), }
}

///|
/// Bind each `(key, bus)` of `provided`. A key already bound to an inner bus
/// moves to the bus in `chained` that combines with that inner bus by the
/// key's `Nesting`. The binding depends neither on time nor on the payload,
/// so a sounding voice keeps the right bus across rests and events of one
/// atom share their bindings.
fn bind_buses(
  bindings : FixedArray[BusBinding],
  provided : Array[(@control.Control, Int32)],
  remap : FixedArray[Int32],
) -> FixedArray[BusBinding] {
  let fresh = provided.filter(pair => bus_binding_for(bindings, pair.0) is None)
  let inner = bindings.length()
  FixedArray::makei(inner + fresh.length(), i => {
    if i < inner {
      let binding = bindings[i]
      { ..binding, bus: remap[binding.bus], }
    } else {
      let (key, bus) = fresh[i - inner]
      { key, bus, }
    }
  })
}

///|
/// Drop the bindings of the keys `keys` sets to fixed values (`jux` pan).
fn unbind_keys(
  bindings : FixedArray[BusBinding],
  keys : ControlMap,
) -> FixedArray[BusBinding] {
  let mut kept = 0
  for binding in bindings {
    if keys.get(binding.key) is None {
      kept += 1
    }
  }
  if kept == bindings.length() {
    return bindings
  }
  let result = FixedArray::make(kept, bindings[0])
  let mut next = 0
  for binding in bindings {
    if keys.get(binding.key) is None {
      result[next] = binding
      next += 1
    }
  }
  result
}

///|
/// `value` as controls leave lowering: each bound key takes its signal at
/// `time`. A key whose signal has no value there keeps the own value.
fn project_controls(
  value : ControlMap,
  bindings : FixedArray[BusBinding],
  buses : Array[ControlBus],
  time : @time.Rational,
) -> ControlMap raise QueryError {
  guard bindings.length() > 0 else { return value }
  let values : Map[@control.Control, Double] = Map([])
  for binding in bindings {
    let v = binding.eval(value, buses[binding.bus].signal, time)
    if v.get() is Some(bound_value) {
      values[binding.key] = bound_value
    }
  }
  if values.is_empty() {
    value
  } else if value.values.is_empty() {
    { values, }
  } else {
    value.merge({ values, })
  }
}

///|
fn shift_bus_bindings(
  bindings : FixedArray[BusBinding],
  offset : Int32,
) -> FixedArray[BusBinding] {
  if bindings.is_empty() {
    return bindings
  }
  FixedArray::makei(bindings.length(), i => {
    ..bindings[i],
    bus: bindings[i].bus + offset,
  })
}

///|
/// An event's controls as a voice reads them: its values at the onset, and
/// the buses its bound keys follow while it sounds, placed on the clock the
/// event is on. Only lowering pairs values with buses (`Controls::lowered`),
/// so the two always belong to the same event.
pub struct Controls {
  /// Projected at the onset, so a bound key already holds its bus value.
  priv values : ControlMap
  /// The event's own values, which its bound keys read under their buses.
  priv own : ControlMap
  /// The snapshot's buses, in root time.
  priv table : Array[ControlBus]
  priv bindings : FixedArray[BusBinding]
  priv placement : Placement
}

///|
let no_control_buses : Array[ControlBus] = []

///|
let empty_controls : Controls = {
  values: empty_control_map,
  own: empty_control_map,
  table: no_control_buses,
  bindings: no_bus_bindings,
  placement: identity_placement,
}

///|
/// Controls that follow no bus: every key holds its value for the whole note.
pub fn Controls::fixed(values : ControlMap) -> Controls {
  if values.values.is_empty() {
    return empty_controls
  }
  {
    values,
    own: values,
    table: no_control_buses,
    bindings: no_bus_bindings,
    placement: identity_placement,
  }
}

///|
/// The controls of a lowered event whose own payload is `own`, projected at
/// `onset`.
fn Controls::lowered(
  own : ControlMap,
  bindings : FixedArray[BusBinding],
  buses : Array[ControlBus],
  onset : @time.Rational,
) -> Controls raise QueryError {
  if bindings.is_empty() {
    return Controls::fixed(own)
  }
  {
    values: project_controls(own, bindings, buses, onset),
    own,
    table: buses,
    bindings,
    placement: identity_placement,
  }
}

///|
/// The values at the onset, as the event's payload holds them.
pub fn Controls::values(self : Controls) -> ControlMap {
  self.values
}

///|
/// Every control the event sets, with those that follow a bus holding no value
/// at the onset.
pub fn Controls::keys(self : Controls) -> Array[@control.Control] {
  let keys = self.values.values.keys().collect()
  for binding in self.bindings {
    if !keys.contains(binding.key) {
      keys.push(binding.key)
    }
  }
  keys
}

///|
/// Follow the event when a placement moves it.
pub fn Controls::placed(
  self : Controls,
  placement : Placement,
) -> Controls raise QueryError {
  if self.bindings.is_empty() || placement.is_identity() {
    return self
  }
  { ..self, placement: self.placement.then(placement), }
}

///|
/// The authored signal the bus `key` follows, when it is one.
pub fn Controls::signal_source(
  self : Controls,
  key : @control.Control,
) -> @identity.SourceAtomId? {
  match bus_binding_for(self.bindings, key) {
    Some(binding) => self.table[binding.bus].source
    None => None
  }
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
pub fn Controls::value(
  self : Controls,
  key : @control.Control,
) -> @control.ControlValue {
  match self.values.get(key) {
    Some(value) => @control.ControlValue(value)
    None => @control.ControlValue::absent()
  }
}

///|
/// The varying signal for a key on the event clock. A fixed key is fully
/// described by its onset value. A trace can have real gaps or raise a
/// query error when its time cannot be represented.
pub fn Controls::trace(
  self : Controls,
  key : @control.Control,
) -> ControlTrace? {
  guard bus_binding_for(self.bindings, key) is Some(binding) else {
    return None
  }
  let signal = binding.signal(self.own, self.table[binding.bus].signal)
  guard !signal.is_constant() else { return None }
  Some(ControlTrace(place_signal(signal, self.placement)))
}

///|
/// A control as a function of exact time, with gaps (`Absent`).
priv enum BusSignal {
  /// No value anywhere.
  Absent
  /// The same value everywhere; never `NaN` (see `BusSignal::of_value`).
  Const(Double)
  /// A function of `SignalTime`, as `PatternDoc::continuous` takes
  /// it, and the cycles after which it repeats, when it does. A `NaN` result
  /// counts as absent.
  Continuous((SignalTime) -> Double, Period?)
  Once((SignalTime) -> Double, @time.Rational?)
  /// Subtract entry before the route scales age. Position is unchanged.
  Entered(BusSignal, @time.Rational)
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
  Merge(BusSignal, BusSignal, BusSignal)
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
    Entered(child, entry) => {
      let elapsed = t.copy()
      guard elapsed.try_shift(entry.num, entry.den, subtract=true) else {
        raise TimeOverflow
      }
      child.eval_at(t, before, elapsed, age_before)
    }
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
      let child = if cycle_at(t, before) % n.count().to_int64() == 0L {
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
    Merge(presence, left_signal, right_signal) => {
      if presence.eval_at(t, before, age, age_before).is_absent() {
        return @control.ControlValue::absent()
      }
      let right = right_signal.eval_at(t, before, age, age_before)
      if right.is_absent() {
        left_signal.eval_at(t, before, age, age_before)
      } else {
        right
      }
    }
  }
}

///|
fn cycle_at(t : @clock_grid.Position, before : Bool) -> Int64 raise QueryError {
  if before && t.c == -9223372036854775808L && t.num == 0L {
    raise TimeOverflow
  }
  t.cycle(before)
}

///|
/// Cycles after which the signal repeats: the least common multiple of its
/// parts' periods, which a time map turns into its own as it does a
/// pattern's (`TimeMap::period`). `None` when a time function declares no
/// period, for a one-shot signal, or when the period exceeds `MAX_PERIOD`
/// cycles.
fn BusSignal::period(self : BusSignal) -> Period? {
  fn lcm(periods : Array[Period?]) -> Period? {
    periods_lcm([Some(Period::one()), ..periods].iter()).bind(bounded_period)
  }
  match self {
    Absent | Const(_) => Some(Period::one())
    Continuous(_, period) => period
    Once(_, _) | Entered(_, _) => None
    Mapped(ScrambleSlots(scramble), _) if !scramble.is_identity() => None
    Mapped(map, children) =>
      map
      .period(lcm(children.map(child => child.period())))
      .bind(bounded_period)
    Every(n, plain, transformed) =>
      lcm([Some(Period::whole(n)), plain.period(), transformed.period()])
    Stack(children) => lcm(children.map(child => child.period()))
    Product(inner, outer) => lcm([inner.period(), outer.period()])
    Merge(presence, left, right) =>
      lcm([presence.period(), left.period(), right.period()])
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
/// The trace moved as `placement` moves events, as `Controls::placed` does.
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
  self.signal.period()
}

///|
/// The cycle at which a trace containing a one-shot signal finishes its
/// one-shot change (at least 0), when finite. `None` when the trace has no
/// one-shot signal or contains an unbounded signal.
pub fn ControlTrace::change_end(self : ControlTrace) -> @time.Rational? {
  match self.signal.signal_span() {
    Finite(end) | Mixed(end, _) =>
      Some(if end.num > 0L { end } else { @time.Rational::from_int(0) })
    Constant | Periodic(_) | Unbounded => None
  }
}

///|
/// The cycles after which the trace repeats once any one-shot change has
/// ended. `None` when the trace settles to a constant or is unbounded.
pub fn ControlTrace::tail_period(self : ControlTrace) -> Period? {
  match self.signal.signal_span() {
    Periodic(period) | Mixed(_, period) => Some(period)
    Constant | Finite(_) | Unbounded => None
  }
}

///|
/// How a signal varies over `[0, ∞)`: constant everywhere, repeating every
/// `Period`, a one-shot whose change finishes at `end`, a one-shot finishing
/// at `end` combined with a repeating `Period`, or unbounded. `end` may be
/// `<= 0` before clamping at the root so outer time shifts compose accurately.
priv enum SignalSpan {
  Constant
  Periodic(Period)
  Finite(@time.Rational)
  Mixed(@time.Rational, Period)
  Unbounded
}

///|
fn SignalSpan::combine(self : SignalSpan, other : SignalSpan) -> SignalSpan {
  fn max_r(a : @time.Rational, b : @time.Rational) -> @time.Rational {
    if a >= b {
      a
    } else {
      b
    }
  }
  match (self, other) {
    (Unbounded, _) | (_, Unbounded) => Unbounded
    (Constant, x) | (x, Constant) => x
    (Periodic(p1), Periodic(p2)) =>
      match p1.lcm(p2).bind(bounded_period) {
        Some(p) => Periodic(p)
        None => Unbounded
      }
    (Finite(e1), Finite(e2)) => Finite(max_r(e1, e2))
    (Finite(e), Periodic(p)) | (Periodic(p), Finite(e)) => Mixed(e, p)
    (Mixed(e1, p), Finite(e2)) | (Finite(e2), Mixed(e1, p)) =>
      Mixed(max_r(e1, e2), p)
    (Mixed(e, p1), Periodic(p2)) | (Periodic(p2), Mixed(e, p1)) =>
      match p1.lcm(p2).bind(bounded_period) {
        Some(p) => Mixed(e, p)
        None => Unbounded
      }
    (Mixed(e1, p1), Mixed(e2, p2)) =>
      match p1.lcm(p2).bind(bounded_period) {
        Some(p) => Mixed(max_r(e1, e2), p)
        None => Unbounded
      }
  }
}

///|
fn ceil_cycle(end : @time.Rational) -> @time.Rational {
  let quotient = end.num / end.den
  let ceil = if end.num % end.den > 0L { quotient + 1L } else { quotient }
  @time.Rational(ceil, 1L)
}

///|
fn BusSignal::signal_span(self : BusSignal) -> SignalSpan {
  match self {
    Absent | Const(_) => Constant
    Continuous(_, Some(period)) => Periodic(period)
    Continuous(_, None) => Unbounded
    Once(_, Some(duration)) => Finite(duration)
    Once(_, None) => Unbounded
    Entered(child, entry) =>
      match child.signal_span() {
        Finite(end) =>
          match end.checked_add(entry) {
            Some(t) => Finite(t)
            None => Unbounded
          }
        Mixed(end, p) =>
          match end.checked_add(entry) {
            Some(t) => Mixed(t, p)
            None => Unbounded
          }
        span => span
      }
    Mapped(map, children) =>
      match map {
        Affine(at) => {
          let scale = at.rate.factor
          fn map_end(end : @time.Rational) -> @time.Rational? {
            end.checked_div(scale).bind(diff => diff.checked_add(at.origin))
          }
          fn map_period(p : Period) -> Period? {
            p.cycles
            .checked_div(scale)
            .map(cycles => Period::{ cycles, })
            .bind(bounded_period)
          }
          match children[0].signal_span() {
            Constant => Constant
            Unbounded => Unbounded
            Periodic(p) =>
              match map_period(p) {
                Some(p) => Periodic(p)
                None => Unbounded
              }
            Finite(end) =>
              match map_end(end) {
                Some(end) => Finite(end)
                None => Unbounded
              }
            Mixed(end, p) =>
              match (map_end(end), map_period(p)) {
                (Some(end), Some(p)) => Mixed(end, p)
                _ => Unbounded
              }
          }
        }
        LoopCycles(span) =>
          match children[0].signal_span() {
            Constant => Constant
            _ =>
              match bounded_period(Period::whole(span.cycles)) {
                Some(p) => Periodic(p)
                None => Unbounded
              }
          }
        ScrambleSlots(scramble) =>
          match children[0].signal_span() {
            Constant => Constant
            span => if scramble.is_identity() { span } else { Unbounded }
          }
        MirrorCycles | RotateCycles(_) => {
          let base_period = match map {
            RotateCycles(cycles) => Period::whole(cycles)
            _ => Period::one()
          }
          match children[0].signal_span() {
            Constant => Constant
            Unbounded => Unbounded
            Periodic(p) =>
              match p.lcm(base_period).bind(bounded_period) {
                Some(p) => Periodic(p)
                None => Unbounded
              }
            Finite(end) => Finite(ceil_cycle(end))
            Mixed(end, p) =>
              match p.lcm(base_period).bind(bounded_period) {
                Some(p) => Mixed(ceil_cycle(end), p)
                None => Unbounded
              }
          }
        }
        Slots(_) => {
          if children.is_empty() {
            return Constant
          }
          if children.length() == 1 {
            return children[0].signal_span()
          }
          let mut combined = Periodic(Period::one())
          for child in children {
            combined = combined.combine(child.signal_span())
          }
          match combined {
            Mixed(end, p) => Mixed(ceil_cycle(end), p)
            other => other
          }
        }
      }
    Every(n, plain, transformed) =>
      match bounded_period(Period::whole(n)) {
        Some(p) =>
          Periodic(p)
          .combine(plain.signal_span())
          .combine(transformed.signal_span())
        None => Unbounded
      }
    Stack(children) => {
      let mut combined = Constant
      for child in children {
        combined = combined.combine(child.signal_span())
      }
      combined
    }
    Product(inner, outer) => inner.signal_span().combine(outer.signal_span())
    Merge(presence, left, right) =>
      presence
      .signal_span()
      .combine(left.signal_span())
      .combine(right.signal_span())
  }
}

///|
fn BusSignal::is_constant(self : BusSignal) -> Bool {
  match self {
    Absent | Const(_) => true
    Mapped(Slots(_), _) => false
    Mapped(_, children) => children[0].is_constant()
    _ => false
  }
}

///|
/// Whether a one-shot signal is inside.
fn BusSignal::has_once(self : BusSignal) -> Bool {
  match self {
    Once(_, _) | Entered(_, _) => true
    Absent | Const(_) | Continuous(_, _) => false
    Mapped(_, children) | Stack(children) =>
      children.iter().any(c => c.has_once())
    Every(_, plain, transformed) => plain.has_once() || transformed.has_once()
    Product(inner, outer) => inner.has_once() || outer.has_once()
    Merge(presence, left, right) =>
      presence.has_once() || left.has_once() || right.has_once()
  }
}

///|
fn BusSignal::delayed(self : BusSignal, delay : @time.Rational) -> BusSignal {
  match self {
    Entered(child, _) =>
      if delay.num == 0L {
        child
      } else {
        Entered(child, delay)
      }
    _ =>
      if delay.num != 0L && self.has_once() {
        Entered(self, delay)
      } else {
        self
      }
  }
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
/// Every key a control-provider subtree can set, in first-seen order.
fn[A : WithControls] control_keys(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  keys : Array[@control.Control],
) -> Unit raise PatternDocError {
  guard nodes.get(id.value()) is Some(entry) else {
    raise PatternDocError::MissingNode(id.value())
  }
  fn add(key : @control.Control) {
    if !keys.contains(key) {
      keys.push(key)
    }
  }
  match entry.node {
    Reference(definition, _, ..) =>
      control_keys(definition.nodes, definition.root, keys)
    Continuous(_, key, _, _) => add(key)
    Pure(value) | Atom(_, value, _) =>
      value.controls().each((key, _) => add(key))
    Silence => ()
    Fast(child, _)
    | Slow(child, _)
    | Rev(child)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _)
    | Ply(child, _)
    | Euclid(child, _)
    | DegradeBy(child, _, _)
    | FilterMap(child, _, _) => control_keys(nodes, child, keys)
    Every(plain, _, transformed) | Jux(plain, transformed, _) => {
      control_keys(nodes, plain, keys)
      control_keys(nodes, transformed, keys)
    }
    MergeControl(left, right) => {
      control_keys(nodes, left, keys)
      control_keys(right.nodes, right.root, keys)
    }
    // Their values are sampled at onsets, so they cannot follow a bus.
    RetriggerControl(_, _, _) | MergeValues(_, _) =>
      raise UnsupportedControl(id)
    Sequence(children) | Stack(children, ..) | WeightedSequence(children, _) =>
      for child in children {
        control_keys(nodes, child, keys)
      }
  }
}

///|
/// Compile one key of a control-provider subtree into its signal. With
/// `key=None`, compile its presence instead: `0` wherever the subtree has an
/// event, whichever keys it sets, and `Absent` elsewhere.
fn[A : WithControls] compile_signal(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  key : @control.Control?,
) -> BusSignal raise PatternDocError {
  guard nodes.get(id.value()) is Some(entry) else {
    raise PatternDocError::MissingNode(id.value())
  }
  fn sub(child : @identity.PatternNodeId) -> BusSignal raise PatternDocError {
    compile_signal(nodes, child, key)
  }
  match entry.node {
    Reference(definition, _, ..) =>
      compile_signal(definition.nodes, definition.root, key)
    Continuous(_, k, signal, _) =>
      match key {
        None => Const(0.0)
        Some(key) => if k == key { signal } else { Absent }
      }
    Pure(value) | Atom(_, value, _) =>
      match key {
        None => Const(0.0)
        Some(key) =>
          match value.controls().get(key) {
            Some(v) => BusSignal::of_value(v)
            None => Absent
          }
      }
    Silence => Absent
    Fast(child, factor) =>
      sub(child).through(TimeTransform::Fast(factor).time_map())
    Slow(child, factor) =>
      sub(child).through(TimeTransform::Slow(factor).time_map())
    Rev(child) => sub(child).through(MirrorCycles)
    Iter(child, cycles) =>
      match TimeMap::rotate(cycles) {
        Some(map) => sub(child).through(map)
        None => sub(child)
      }
    LoopCycle(child, span) => sub(child).through(LoopCycles(span))
    Scramble(child, scramble) => sub(child).through(ScrambleSlots(scramble))
    Ply(child, _) => sub(child)
    Euclid(child, rhythm) => euclid_slots(rhythm, sub(child))
    Every(plain, n, transformed) => Every(n, sub(plain), sub(transformed))
    Sequence(children) =>
      Mapped(TimeMap::sequence(children.length()), children.map(sub))
    WeightedSequence(children, weights) =>
      Mapped(TimeMap::weighted(weights), children.map(sub))
    Stack(children, ..) => Stack(children.map(sub))
    MergeControl(left, right) =>
      match key {
        None => sub(left)
        Some(key) => {
          let inner = sub(left)
          Merge(
            compile_signal(nodes, left, None),
            inner,
            nested_signal(
              key.nesting(),
              inner,
              compile_signal(right.nodes, right.root, Some(key)),
            ),
          )
        }
      }
    DegradeBy(_, _, _)
    | FilterMap(_, _, _)
    | Jux(_, _, _)
    | RetriggerControl(_, _, _)
    | MergeValues(_, _) => raise UnsupportedControl(id)
  }
}
