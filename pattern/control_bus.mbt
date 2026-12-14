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
/// `signal` at exact time `num / den`, without building it.
fn BusBinding::eval(
  self : BusBinding,
  own : ControlMap,
  bus : BusSignal,
  num : Int64,
  den : Int64,
) -> @control.ControlValue {
  let outer = bus.eval(num, den, false)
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
/// The authored signal a control-provider subtree compiles: the source of its
/// single continuous leaf, through time transforms and references.
fn[A] signal_source(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
) -> @identity.SourceAtomId? {
  guard nodes.get(id.value()) is Some(entry) else { return None }
  match entry.node {
    Continuous(_, _, _, source) => source
    Reference(definition, _) => signal_source(definition.nodes, definition.root)
    Fast(child, _)
    | Slow(child, _)
    | Rev(child)
    | Iter(child, _)
    | Ply(child, _) => signal_source(nodes, child)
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
) -> ControlMap {
  guard bindings.length() > 0 else { return value }
  let values : Map[@control.Control, Double] = Map([])
  for binding in bindings {
    let v = binding.eval(value, buses[binding.bus].signal, time.num, time.den)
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
  /// The material's own clock onto this event's clock: set where playback
  /// dispatches it (`Controls::on_playback_clock`), then moved with it.
  priv material : Placement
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
  material: identity_placement,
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
    material: identity_placement,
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
) -> Controls {
  if bindings.is_empty() {
    return Controls::fixed(own)
  }
  {
    values: project_controls(own, bindings, buses, onset),
    own,
    table: buses,
    bindings,
    placement: identity_placement,
    material: identity_placement,
  }
}

///|
/// The values at the onset, as the event's payload holds them.
pub fn Controls::values(self : Controls) -> ControlMap {
  self.values
}

///|
/// Checked `Controls::placed`, returning `None` if composing placements
/// overflows `Int64`.
pub fn Controls::checked_placed(
  self : Controls,
  placement : Placement,
) -> Controls? {
  if self.bindings.is_empty() || placement.is_identity() {
    return Some(self)
  }
  guard self.placement.checked_then(placement) is Some(next_placement) &&
    self.material.checked_then(placement) is Some(next_material) else {
    return None
  }
  Some({ ..self, placement: next_placement, material: next_material, })
}

///|
/// Follow the event when `placement` moves it, as `Event::placed` does.
pub fn Controls::placed(self : Controls, placement : Placement) -> Controls {
  if self.bindings.is_empty() {
    return self
  }
  {
    ..self,
    placement: self.placement.then(placement),
    material: self.material.then(placement),
  }
}

///|
/// Checked `Controls::on_playback_clock`, returning `None` on `Int64` overflow.
fn Controls::checked_on_playback_clock(
  self : Controls,
  origin : @time.Rational,
) -> Controls? {
  if self.bindings.is_empty() {
    return Some(self)
  }
  if origin.num == 0L && self.material.is_identity() {
    return Some(self)
  }
  let material = Placement(origin~)
  match self.placement.checked_then(material) {
    Some(placement) => Some({ ..self, placement, material, })
    None => None
  }
}

///|
/// Move the controls onto the playback clock of a material whose own clock
/// starts at `origin`, as playback moves the material's events.
pub fn Controls::on_playback_clock(
  self : Controls,
  origin : @time.Rational,
) -> Controls {
  if self.bindings.is_empty() {
    return self
  }
  if origin.num == 0L && self.material.is_identity() {
    return self
  }
  let material = Placement(origin~)
  { ..self, placement: self.placement.then(material), material, }
}

///|
/// Where the clock of the material that dispatched this event starts on the
/// event's clock: time `t` is material time `(t - material_origin) ×
/// material_rate`, for a song, song time.
pub fn Controls::material_origin(self : Controls) -> @time.Rational {
  self.material.origin
}

///|
/// Material cycles per cycle of this event's clock; see `material_origin`.
pub fn Controls::material_rate(self : Controls) -> @time.Rational {
  self.material.rate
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
/// `signal` on this event's clock.
fn Controls::place(self : Controls, signal : BusSignal) -> BusSignal {
  place_signal(signal, self.placement)
}

///|
/// `signal` moved as `placement` moves events, as `Event::placed` does.
fn place_signal(signal : BusSignal, placement : Placement) -> BusSignal {
  if placement.is_identity() {
    signal
  } else {
    match placement.checked_time_map() {
      Some(map) => Mapped(map, [signal])
      None => Absent
    }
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
/// The bus `key` follows, read at exact time `num / den` (`den > 0`) on this
/// event's clock. Reading allocates nothing. `None` when `key` follows no bus
/// or a constant one: the onset value already holds.
pub fn Controls::reader(
  self : Controls,
  key : @control.Control,
) -> ((Int64, Int64) -> @control.ControlValue)? {
  guard bus_binding_for(self.bindings, key) is Some(binding) else {
    return None
  }
  let signal = binding.signal(self.own, self.table[binding.bus].signal)
  guard !signal.is_constant() else { return None }
  let placed = self.place(signal)
  Some((num, den) => placed.eval(num, den, false))
}

///|
/// A control as a function of exact time, with gaps (`Absent`).
priv enum BusSignal {
  /// No value anywhere.
  Absent
  /// The same value everywhere; never `NaN` (see `BusSignal::of_value`).
  Const(Double)
  /// A time function `(cycles, before)`, as `PatternDoc::continuous` takes
  /// it, and the cycles after which it repeats, when it does. A `NaN` result
  /// counts as absent.
  Continuous((Double, Bool) -> Double, Period?)
  /// `(f, delay, duration)`: a one-shot time function of the time since its
  /// material entered, `f(t − delay, before)` (ADR-0025). `duration` is the
  /// active span in local cycles after which `f` holds its end value, when
  /// finite.
  Once((Double, Bool) -> Double, @time.Rational, @time.Rational?)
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
const I64_MAX : Int64 = 9223372036854775807L

///|
const I64_MIN : Int64 = -9223372036854775808L

///|
fn add_i64_overflows(a : Int64, b : Int64) -> Bool {
  (b > 0L && a > I64_MAX - b) || (b < 0L && a < I64_MIN - b)
}

///|
fn sub_i64_overflows(a : Int64, b : Int64) -> Bool {
  (b > 0L && a < I64_MIN + b) || (b < 0L && a > I64_MAX + b)
}

///|
fn mul_i64_overflows(a : Int64, b : Int64) -> Bool {
  if a == 0L || b == 0L {
    return false
  }
  if (a == -1L && b == I64_MIN) || (b == -1L && a == I64_MIN) {
    return true
  }
  if a > 0L {
    if b > 0L {
      a > I64_MAX / b
    } else {
      b < I64_MIN / a
    }
  } else if b > 0L {
    a < I64_MIN / b
  } else {
    a < I64_MAX / b
  }
}

///|
/// Allocation-free scalar equivalent of `map_signal_time` + `child.eval`:
/// avoids boxing `Int64?` and `(Int64, Int64)?` on wasm-gc so bus reads stay
/// allocation-free on every audio block.
fn eval_mapped_signal(
  child : BusSignal,
  num : Int64,
  den : Int64,
  an : Int64,
  ad : Int64,
  bn : Int64,
  bd : Int64,
  child_left : Bool,
) -> @control.ControlValue {
  if den <= 0L || ad <= 0L || bd <= 0L {
    return @control.ControlValue::absent()
  }
  if num == I64_MIN || an == I64_MIN || bn == I64_MIN {
    return @control.ControlValue::absent()
  }
  let mut an = an
  let mut ad = ad
  if an != 1L && an != -1L && ad != 1L {
    let g = gcd(an, ad)
    an = an / g
    ad = ad / g
  }
  let g1 = gcd(num, ad)
  let g2 = gcd(an, den)
  let a1 = num / g1
  let a2 = an / g2
  let d1 = den / g2
  let d2 = ad / g1
  if mul_i64_overflows(a1, a2) || mul_i64_overflows(d1, d2) {
    return @control.ControlValue::absent()
  }
  let p_num = a1 * a2
  let p_den = d1 * d2
  if p_den <= 0L {
    return @control.ControlValue::absent()
  }
  if bn == 0L {
    if p_num == I64_MIN {
      return @control.ControlValue::absent()
    }
    let g = if p_den == den { 1L } else { gcd(p_num, p_den) }
    return child.eval(p_num / g, p_den / g, child_left)
  }
  let mut bn = bn
  let mut bd = bd
  if bd != 1L {
    let g = gcd(bn, bd)
    bn = bn / g
    bd = bd / g
  }
  let common = gcd(p_den, bd)
  let p_den_red = p_den / common
  let bd_red = bd / common
  if mul_i64_overflows(p_num, bd_red) || mul_i64_overflows(bn, p_den_red) {
    return @control.ControlValue::absent()
  }
  let lhs = p_num * bd_red
  let rhs = bn * p_den_red
  if add_i64_overflows(lhs, rhs) {
    return @control.ControlValue::absent()
  }
  let n = lhs + rhs
  if n == 0L {
    return child.eval(0L, 1L, child_left)
  }
  if n == I64_MIN {
    return @control.ControlValue::absent()
  }
  let cancel = gcd(n, common)
  let n_red = n / cancel
  let bd_div = bd / cancel
  if mul_i64_overflows(p_den_red, bd_div) {
    return @control.ControlValue::absent()
  }
  let d_red = p_den_red * bd_div
  if d_red <= 0L {
    return @control.ControlValue::absent()
  }
  let g = gcd(n_red, d_red)
  child.eval(n_red / g, d_red / g, child_left)
}

///|
fn BusSignal::eval(
  self : BusSignal,
  num : Int64,
  den : Int64,
  left : Bool,
) -> @control.ControlValue {
  if den <= 0L {
    return @control.ControlValue::absent()
  }
  match self {
    Absent => @control.ControlValue::absent()
    Const(value) => @control.ControlValue(value)
    Continuous(f, _) =>
      @control.ControlValue(f(num.to_double() / den.to_double(), left))
    Once(f, delay, _) =>
      @control.ControlValue(
        f(num.to_double() / den.to_double() - delay.to_double(), left),
      )
    Mapped(map, children) => {
      let cycle = match map {
        Affine(_, _) => 0L
        MirrorCycles | RotateCycles(_) | Slots(_) => {
          if time_floor_underflows(num, den, left) {
            return @control.ControlValue::absent()
          }
          time_floor_unchecked(num, den, left)
        }
      }
      let slot = map.slot_at(num, den, left, cycle)
      // child = (an / ad)·(num / den) + bn / bd, reduced before multiplying.
      let an = map.scale_num()
      let ad = map.scale_den(slot)
      let bn = match map {
        Affine(_, offset) => offset.num
        MirrorCycles => {
          if mul_i64_overflows(2L, cycle) {
            return @control.ControlValue::absent()
          }
          let twice = 2L * cycle
          if add_i64_overflows(twice, 1L) {
            return @control.ControlValue::absent()
          }
          twice + 1L
        }
        RotateCycles(n) => {
          let n64 = n.to_int64()
          let r = cycle % n64
          if r < 0L {
            r + n64
          } else {
            r
          }
        }
        Slots(bounds) => {
          let total = bounds[bounds.length() - 1]
          let width = bounds[slot + 1] - bounds[slot]
          let delta = width - total
          if mul_i64_overflows(cycle, delta) {
            return @control.ControlValue::absent()
          }
          let v = cycle * delta
          let bound = bounds[slot]
          if sub_i64_overflows(v, bound) {
            return @control.ControlValue::absent()
          }
          v - bound
        }
      }
      let bd = map.offset_den(slot)
      // A decreasing map turns a limit from below into one from above.
      eval_mapped_signal(
        children[slot],
        num,
        den,
        an,
        ad,
        bn,
        bd,
        if an < 0L {
          !left
        } else {
          left
        },
      )
    }
    Every(n, plain, transformed) => {
      let n = n.count().to_int64()
      if time_floor_underflows(num, den, left) {
        return @control.ControlValue::absent()
      }
      let cycle = time_floor_unchecked(num, den, left)
      if (cycle % n + n) % n == 0L {
        transformed.eval(num, den, left)
      } else {
        plain.eval(num, den, left)
      }
    }
    Stack(children) => {
      let mut value = @control.ControlValue::absent()
      for child in children {
        value = child.eval(num, den, left).or_else(value)
      }
      value
    }
    Product(inner, outer) =>
      inner.eval(num, den, left).times(outer.eval(num, den, left))
    Merge(presence, left_signal, right_signal) => {
      if presence.eval(num, den, left).is_absent() {
        return @control.ControlValue::absent()
      }
      right_signal
      .eval(num, den, left)
      .or_else(left_signal.eval(num, den, left))
    }
  }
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
    Once(_, _, _) => None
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
) -> @control.ControlValue {
  self.signal.eval(time.num, time.den, false)
}

///|
/// The value just before `time`: its limit from below.
pub fn ControlTrace::value_before(
  self : ControlTrace,
  time : @time.Rational,
) -> @control.ControlValue {
  self.signal.eval(time.num, time.den, true)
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
    Once(_, delay, Some(duration)) =>
      if duration.num <= 0L {
        Finite(delay)
      } else {
        match delay.checked_add(duration) {
          Some(end) => Finite(end)
          None => Unbounded
        }
      }
    Once(_, _, None) => Unbounded
    Mapped(map, children) =>
      match map {
        Affine(scale, offset) => {
          guard scale.num > 0L else { return Unbounded }
          fn map_end(end : @time.Rational) -> @time.Rational? {
            end.checked_sub(offset).bind(diff => diff.checked_div(scale))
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
        MirrorCycles =>
          match children[0].signal_span() {
            Constant => Constant
            Unbounded => Unbounded
            Periodic(p) =>
              match p.lcm(Period::one()).bind(bounded_period) {
                Some(p) => Periodic(p)
                None => Unbounded
              }
            Finite(end) => Finite(ceil_cycle(end))
            Mixed(end, p) =>
              match p.lcm(Period::one()).bind(bounded_period) {
                Some(p) => Mixed(ceil_cycle(end), p)
                None => Unbounded
              }
          }
        RotateCycles(n) => {
          let iter_period = Period::{ cycles: @time.Rational::from_int(n), }
          match children[0].signal_span() {
            Constant => Constant
            Unbounded => Unbounded
            Periodic(p) =>
              match p.lcm(iter_period).bind(bounded_period) {
                Some(p) => Periodic(p)
                None => Unbounded
              }
            Finite(end) => Finite(ceil_cycle(end))
            Mixed(end, p) =>
              match p.lcm(iter_period).bind(bounded_period) {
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
    Once(_, _, _) => true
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
/// This signal for a material that entered `delay` after its origin: its
/// one-shot signals start `delay` later (ADR-0025). A rate scales the delay
/// for its children. A cycle map keeps it, because the delay is a whole
/// number of the material's periods, so a whole number of cycles there, and
/// shifting a cycle map's input by whole cycles shifts its output the same.
fn BusSignal::delayed(self : BusSignal, delay : @time.Rational) -> BusSignal {
  match self {
    Once(f, before, duration) =>
      match before.checked_add(delay) {
        Some(next) => Once(f, next, duration)
        None => Absent
      }
    Absent | Const(_) | Continuous(_, _) => self
    Mapped(map, children) => {
      let inner = match map {
        Affine(scale, _) =>
          match delay.checked_mul(scale) {
            Some(scaled) => scaled
            None => return if self.has_once() { Absent } else { self }
          }
        MirrorCycles | RotateCycles(_) | Slots(_) => delay
      }
      Mapped(map, children.map(child => child.delayed(inner)))
    }
    Stack(children) => Stack(children.map(child => child.delayed(delay)))
    Every(n, plain, transformed) =>
      Every(n, plain.delayed(delay), transformed.delayed(delay))
    Product(inner, outer) => Product(inner.delayed(delay), outer.delayed(delay))
    Merge(presence, left, right) =>
      Merge(presence, left.delayed(delay), right.delayed(delay))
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
/// This signal through `map`; `None` silences it.
fn BusSignal::through(self : BusSignal, map : TimeMap) -> BusSignal {
  Mapped(map, [self])
}

///|
fn euclid_slots(rhythm : EuclidRhythm, hit : BusSignal) -> BusSignal {
  Mapped(
    TimeMap::sequence(rhythm.steps),
    rhythm.onsets().map(on => if on { hit } else { Absent }),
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
    Reference(definition, _) =>
      control_keys(definition.nodes, definition.root, keys)
    Continuous(_, key, _, _) => add(key)
    Pure(value) | Atom(_, value, _) =>
      value.controls().each((key, _) => add(key))
    Silence => ()
    Fast(child, _)
    | Slow(child, _)
    | Rev(child)
    | Iter(child, _)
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
    Sequence(children) | Stack(children) | WeightedSequence(children, _) =>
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
    Reference(definition, _) =>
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
      if cycles.count() == 1 {
        sub(child)
      } else {
        sub(child).through(RotateCycles(cycles.count()))
      }
    Ply(child, _) => sub(child)
    Euclid(child, rhythm) => euclid_slots(rhythm, sub(child))
    Every(plain, n, transformed) => Every(n, sub(plain), sub(transformed))
    Sequence(children) =>
      Mapped(TimeMap::sequence(children.length()), children.map(sub))
    WeightedSequence(children, weights) =>
      Mapped(TimeMap::weighted(weights), children.map(sub))
    Stack(children) => Stack(children.map(sub))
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

///|
fn abs_u64(v : Int64) -> UInt64 {
  if v < 0L {
    0UL - v.reinterpret_as_uint64()
  } else {
    v.reinterpret_as_uint64()
  }
}

///|
fn gcd_u64(a : UInt64, b : UInt64) -> UInt64 {
  let mut x = a
  let mut y = b
  while y != 0UL {
    let t = y
    y = x % y
    x = t
  }
  x
}

///|
fn gcd(a : Int64, b : Int64) -> Int64 {
  let g = gcd_u64(abs_u64(a), abs_u64(b))
  if g > 9223372036854775807UL {
    abort("Rational: Int64 overflow")
  }
  g.reinterpret_as_int64()
}
