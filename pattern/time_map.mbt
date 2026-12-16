///|
/// How a time transform maps outer time onto its children's time
/// (ADR-0024). Outer time is cut into pieces, and on each piece child time is
/// `a·t + b` with `a ≠ 0`. The coefficients and the piece boundaries are
/// written here and nowhere else. Event queries (`TimeMap::query`) and bus
/// signals (`BusSignal::Mapped`) both read them; they are scalars so that a
/// signal read stays allocation-free.
priv enum TimeMap {
  /// One piece: child time = `scale·t + offset` (`fast`, `slow`, placement).
  Affine(@time.Rational, @time.Rational)
  /// One piece per cycle c: child time = `2c + 1 − t` (`rev`).
  MirrorCycles
  /// One piece per cycle c: child time = `t + (c mod n) / n` (`iter(n)`).
  RotateCycles(@time.CycleCount)
  /// One piece per slot k of each cycle c, for child k. `bounds` holds the
  /// n + 1 cumulative slot weights; slot k of cycle c shows its child's
  /// cycle c, `[c, c + 1)`.
  Slots(Array[Int64])
}

///|
/// `fast(scale)`.
fn TimeMap::scaled(scale : TimeScale) -> TimeMap {
  Affine(scale.factor, @time.Rational::from_int(0))
}

///|
/// `iter(cycles)`, or `None` when `cycles == 1` (identity).
fn TimeMap::rotate(cycles : @time.CycleCount) -> TimeMap? {
  if cycles.count() == 1 {
    None
  } else {
    Some(RotateCycles(cycles))
  }
}

///|
/// Non-negative Euclidean cycle offset numerator `(cycle mod n)` in `[0, n)`.
fn rotate_offset_num(cycle : Int64, cycles : @time.CycleCount) -> Int64 {
  let n64 = cycles.count().to_int64()
  let r = cycle % n64
  if r < 0L {
    r + n64
  } else {
    r
  }
}

///|
/// `n` equal slots.
fn TimeMap::sequence(n : Int32) -> TimeMap {
  Slots(Array::makei(n + 1, i => i.to_int64()))
}

///|
/// One slot per weight, as wide as its share of the total.
fn TimeMap::weighted(weights : Array[Int32]) -> TimeMap {
  let bounds = [0L]
  for weight in weights {
    bounds.push(bounds[bounds.length() - 1] + weight.to_int64())
  }
  Slots(bounds)
}

///|
/// The map of a known transform.
fn TimeTransform::time_map(self : TimeTransform) -> TimeMap {
  match self {
    Fast(scale) => TimeMap::scaled(scale)
    Slow(scale) => TimeMap::scaled(scale.inverse())
    Reverse => MirrorCycles
  }
}

///|
/// From the outer clock to the local clock: `(t − origin) · rate`, or `None`
/// on overflow.
fn Placement::checked_time_map(self : Placement) -> TimeMap? {
  match self.checked_offset() {
    Some(offset) => Some(Affine(self.rate, offset))
    None => None
  }
}

///|
/// `b` of the placement's map: `−origin · rate`, or `None` on overflow.
fn Placement::checked_offset(self : Placement) -> @time.Rational? {
  if self.origin.num == 0L {
    return Some(rational_zero)
  }
  guard self.origin.checked_mul(self.rate) is Some(prod) else { return None }
  prod.checked_neg()
}

///|
/// `b` of the placement's map: `−origin · rate`.
fn Placement::offset(self : Placement) -> @time.Rational {
  match self.checked_offset() {
    Some(offset) => offset
    None => abort("Rational: Int64 overflow")
  }
}

///|
/// Checked slot boundary: where slot `k` of cycle `cycle` begins over the
/// denominator `bounds[n]`, returning `None` if `cycle * bounds[n] + bounds[k]`
/// would overflow `Int64`.
fn slot_bound_overflows(
  bounds : Array[Int64],
  cycle : Int64,
  k : Int32,
) -> Bool {
  let total = bounds[bounds.length() - 1]
  if mul_i64_overflows(cycle, total) {
    return true
  }
  add_i64_overflows(cycle * total, bounds[k])
}

///|
/// The slot holding exact time `num / den` (`den > 0`) of cycle `cycle`.
/// With `left`, the limit from below: a slot boundary belongs to the slot
/// before it. Allocates nothing.
fn TimeMap::slot_at(
  self : TimeMap,
  num : Int64,
  den : Int64,
  left : Bool,
  _cycle : Int64,
) -> Int32 {
  guard self is Slots(bounds) else { return 0 }
  let total = bounds[bounds.length() - 1]
  // Reduce num/den modulo 1 cycle: num/den = cycle + rem/den with 0 <= rem <= den.
  // Comparing (cycle + bounds[mid]/total) vs (cycle + rem/den) is equivalent to
  // comparing bounds[mid] * den vs rem * total without overflowing on large cycles.
  let r = num % den
  let rem = if r < 0L { r + den } else if left && r == 0L { den } else { r }
  let rem_u = rem.reinterpret_as_uint64()
  let den_u = den.reinterpret_as_uint64()
  let total_u = total.reinterpret_as_uint64()
  let mask : UInt64 = 0xFFFFFFFFUL
  let r_lo = rem_u & mask
  let r_hi = rem_u >> 32
  let t_lo = total_u & mask
  let t_hi = total_u >> 32
  let sp0 = r_lo * t_lo
  let sp1 = r_lo * t_hi
  let sp2 = r_hi * t_lo
  let sp3 = r_hi * t_hi
  let smid = (sp0 >> 32) + (sp1 & mask) + (sp2 & mask)
  let scaled_lo = (sp0 & mask) | (smid << 32)
  let scaled_hi = sp3 + (sp1 >> 32) + (sp2 >> 32) + (smid >> 32)
  let d_lo = den_u & mask
  let d_hi = den_u >> 32
  // The last slot whose bound comes before the time; slot 0 always does.
  let mut low = 0
  let mut high = bounds.length() - 2
  while low < high {
    let mid = (low + high + 1) / 2
    let b_u = bounds[mid].reinterpret_as_uint64()
    let b_lo = b_u & mask
    let b_hi = b_u >> 32
    let bp0 = b_lo * d_lo
    let bp1 = b_lo * d_hi
    let bp2 = b_hi * d_lo
    let bp3 = b_hi * d_hi
    let bmid = (bp0 >> 32) + (bp1 & mask) + (bp2 & mask)
    let bound_lo = (bp0 & mask) | (bmid << 32)
    let bound_hi = bp3 + (bp1 >> 32) + (bp2 >> 32) + (bmid >> 32)
    let cmp = cmp_u128(bound_hi, bound_lo, scaled_hi, scaled_lo)
    if (if left { cmp < 0 } else { cmp <= 0 }) {
      low = mid
    } else {
      high = mid - 1
    }
  }
  low
}

///|
/// Checked floor of `num / den`. With `left`, the limit from below: an exact
/// integer belongs to the previous unit, because a sample at `t` stands for
/// `[t, t + ε)` and mirroring turns that into `(t' - ε, t']`. Returns `None`
/// if decrementing at `Int64::min_value` would underflow.
fn time_floor_underflows(num : Int64, den : Int64, left : Bool) -> Bool {
  let q = num / den
  let r = num % den
  let q = if r < 0L { q - 1L } else { q }
  left && r == 0L && q == I64_MIN
}

///|
fn time_floor_unchecked(num : Int64, den : Int64, left : Bool) -> Int64 {
  let q = num / den
  let r = num % den
  let q = if r < 0L { q - 1L } else { q }
  if left && r == 0L {
    q - 1L
  } else {
    q
  }
}

///|
/// Numerator of `a`, the same on every slot.
fn TimeMap::scale_num(self : TimeMap) -> Int64 {
  match self {
    Affine(scale, _) => scale.num
    MirrorCycles => -1L
    RotateCycles(_) => 1L
    Slots(bounds) => bounds[bounds.length() - 1]
  }
}

///|
/// Denominator of `a` on slot `slot`.
fn TimeMap::scale_den(self : TimeMap, slot : Int32) -> Int64 {
  match self {
    Affine(scale, _) => scale.den
    MirrorCycles | RotateCycles(_) => 1L
    Slots(bounds) => bounds[slot + 1] - bounds[slot]
  }
}

///|
/// Denominator of `b` on slot `slot`.
fn TimeMap::offset_den(self : TimeMap, slot : Int32) -> Int64 {
  match self {
    Affine(_, offset) => offset.den
    RotateCycles(cycles) => cycles.count().to_int64()
    MirrorCycles | Slots(_) => self.scale_den(slot)
  }
}

///|
/// `a` and `b` on slot `slot` of cycle `cycle`, as rationals, returning `None`
/// if computing the coefficients would overflow `Int64`. An affine map already
/// holds them reduced.
fn TimeMap::checked_coefficients(
  self : TimeMap,
  cycle : Int64,
  slot : Int32,
) -> (@time.Rational, @time.Rational)? {
  match self {
    Affine(scale, offset) => Some((scale, offset))
    MirrorCycles => {
      if mul_i64_overflows(2L, cycle) {
        return None
      }
      let twice = 2L * cycle
      if add_i64_overflows(twice, 1L) {
        return None
      }
      Some((@time.Rational(-1L, 1L), @time.Rational(twice + 1L, 1L)))
    }
    RotateCycles(cycles) =>
      Some(
        (
          @time.Rational(1L, 1L),
          @time.Rational(
            rotate_offset_num(cycle, cycles),
            cycles.count().to_int64(),
          ),
        ),
      )
    Slots(bounds) => {
      let total = bounds[bounds.length() - 1]
      let width = bounds[slot + 1] - bounds[slot]
      if mul_i64_overflows(cycle, width) ||
        slot_bound_overflows(bounds, cycle, slot) {
        return None
      }
      let cw = cycle * width
      let sb = cycle * total + bounds[slot]
      if sub_i64_overflows(cw, sb) {
        return None
      }
      Some((@time.Rational(total, width), @time.Rational(cw - sb, width)))
    }
  }
}

///|
/// The length after which the mapped pattern repeats, given the common
/// period of its children (`Rational::lcm`). Cycle maps repeat every cycle, so
/// they also need a whole number of cycles.
fn TimeMap::period(self : TimeMap, children : Period?) -> Period? {
  children.bind(children => {
    match self {
      Affine(scale, _) =>
        children.cycles.checked_div(scale).map(cycles => Period::{ cycles, })
      MirrorCycles | Slots(_) => children.lcm(Period::one())
      RotateCycles(cycles) => children.lcm(Period::whole(cycles))
    }
  })
}

///|
/// Checked `span` under the map `t -> a·t + b`, returning `None` on overflow.
/// Only `rev` decreases, with `a = −1`, which swaps the ends and skips the
/// multiplication.
fn checked_map_span(
  span : TimeSpan,
  a : @time.Rational,
  b : @time.Rational,
) -> TimeSpan? {
  if a.den == 1L && a.num == -1L {
    guard b.checked_sub(span.end_) is Some(begin) &&
      b.checked_sub(span.begin) is Some(end_) else {
      return None
    }
    return Some(TimeSpan(begin, end_))
  }
  guard a.checked_mul(span.begin) is Some(ab) &&
    ab.checked_add(b) is Some(begin) &&
    a.checked_mul(span.end_) is Some(ae) &&
    ae.checked_add(b) is Some(end_) else {
    return None
  }
  Some(TimeSpan(begin, end_))
}

///|
/// `span` under the map `t -> a·t + b`.
fn map_span(
  span : TimeSpan,
  a : @time.Rational,
  b : @time.Rational,
) -> TimeSpan {
  match checked_map_span(span, a, b) {
    Some(mapped) => mapped
    None => abort("Rational: Int64 overflow")
  }
}

///|
/// Checked inverse of `t -> a·t + b`, as its coefficients.
fn checked_inverse_affine(
  a : @time.Rational,
  b : @time.Rational,
) -> (@time.Rational, @time.Rational)? {
  // A mirror is its own inverse.
  if a.den == 1L && a.num == -1L {
    return Some((a, b))
  }
  // `a` is reduced and otherwise positive, so its reciprocal needs no gcd.
  guard a.num > 0L else { return None }
  let inverse = @time.Rational(a.den, a.num)
  guard b.checked_mul(inverse) is Some(back) &&
    back.checked_neg() is Some(back_b) else {
    return None
  }
  Some((inverse, back_b))
}

///|
/// The inverse of `t -> a·t + b`, as its coefficients.
fn inverse_affine(
  a : @time.Rational,
  b : @time.Rational,
) -> (@time.Rational, @time.Rational) {
  match checked_inverse_affine(a, b) {
    Some(inv) => inv
    None => abort("Rational: Int64 overflow")
  }
}

///|
fn[A] append_mapped_events(
  result : Array[Event[A]],
  child : Pat[A],
  piece : TimeSpan,
  a : @time.Rational,
  b : @time.Rational,
) -> Unit {
  guard checked_inverse_affine(a, b) is Some((back_a, back_b)) &&
    checked_map_span(piece, a, b) is Some(child_span) else {
    return
  }
  let base = result.length()
  child.query_into(child_span, result)
  let mut write = base
  for i in base..<result.length() {
    let ev = result[i]
    guard checked_map_span(ev.part, back_a, back_b) is Some(part) else {
      continue
    }
    let whole = match ev.whole {
      Some(whole) =>
        match checked_map_span(whole, back_a, back_b) {
          Some(mapped) => Some(mapped)
          None => continue
        }
      None => None
    }
    result[write] = { whole, part, value: ev.value, }
    write += 1
  }
  result.truncate(write)
}

///|
/// Query `children` through the map directly into `result`: each piece queries
/// its slot's child over the mapped span, and its events are mapped back in
/// place. Pieces or events whose exact rational endpoints overflow `Int64` are
/// skipped rather than wrapping.
fn[A] TimeMap::query_into(
  self : TimeMap,
  children : Array[Pat[A]],
  arc : TimeSpan,
  result : Array[Event[A]],
) -> Unit {
  match self {
    Affine(a, b) => append_mapped_events(result, children[0], arc, a, b)
    MirrorCycles | RotateCycles(_) => {
      let mut cycle = arc.begin.floor()
      while arc.end_.compare_fraction(cycle, 1L) > 0 {
        if add_i64_overflows(cycle, 1L) {
          break
        }
        let next_cycle = cycle + 1L
        let cycle_arc = TimeSpan(
          @time.Rational(cycle, 1L),
          @time.Rational(next_cycle, 1L),
        )
        if cycle_arc.intersect(arc) is Some(piece) &&
          self.checked_coefficients(cycle, 0) is Some((a, b)) {
          append_mapped_events(result, children[0], piece, a, b)
        }
        cycle = next_cycle
      }
    }
    Slots(bounds) => {
      let total = bounds[bounds.length() - 1]
      let mut cycle = arc.begin.floor()
      while arc.end_.compare_fraction(cycle, 1L) > 0 {
        if add_i64_overflows(cycle, 1L) {
          break
        }
        let next_cycle = cycle + 1L
        let cycle_arc = TimeSpan(
          @time.Rational(cycle, 1L),
          @time.Rational(next_cycle, 1L),
        )
        if cycle_arc.intersect(arc) is Some(intersected) {
          let begin = intersected.begin
          let first = self.slot_at(begin.num, begin.den, false, cycle)
          for slot in first..<(bounds.length() - 1) {
            if slot_bound_overflows(bounds, cycle, slot) ||
              slot_bound_overflows(bounds, cycle, slot + 1) {
              break
            }
            let base = cycle * total
            let slot_start_num = base + bounds[slot]
            let slot_end_num = base + bounds[slot + 1]
            if intersected.end_.compare_fraction(slot_start_num, total) <= 0 {
              break
            }
            let slot_arc = TimeSpan(
              @time.Rational(slot_start_num, total),
              @time.Rational(slot_end_num, total),
            )
            if slot_arc.intersect(arc) is Some(piece) &&
              self.checked_coefficients(cycle, slot) is Some((a, b)) {
              append_mapped_events(result, children[slot], piece, a, b)
            }
          }
        }
        cycle = next_cycle
      }
    }
  }
}

///|
/// What `query` costs, given what one query of each child costs in the
/// child's own cycles (ADR-0039). Its exact times grow by the map's
/// coefficients.
fn TimeMap::cost(self : TimeMap, children : Array[NodeCost]) -> NodeCost {
  let mut depth = 0
  let mut magnitude = 1.0
  let mut has_buses = false
  for child in children {
    depth = depth.max(child.depth)
    magnitude = magnitude.max(child.magnitude)
    if child.has_buses {
      has_buses = true
    }
  }
  fn pieces(
    items : Array[(NodeCost, Double)],
    per_cycle : Bool,
    mirror : Bool,
    growth : Double,
  ) -> NodeCost {
    {
      events: WidthBound::pieces(
        items.map(item => (item.0.events, item.1)),
        per_cycle~,
        mirror~,
      ),
      work: WidthBound::pieces(
        items.map(item => (item.0.work, item.1)),
        per_cycle~,
        mirror~,
      ),
      depth,
      magnitude: magnitude * growth,
      has_buses,
    }
  }
  match self {
    Affine(scale, offset) => {
      let child = children[0]
      let growth = scale.num.max(scale.den).max(offset.den).to_double()
      NodeCost::{
        events: child.events.mapped(scale, offset),
        work: child.work.mapped(scale, offset),
        depth,
        magnitude: magnitude * growth,
        has_buses,
      }
    }
    MirrorCycles => pieces([(children[0], 1.0)], true, true, 1.0)
    RotateCycles(cycles) => {
      let n = cycles.count()
      let unit = @time.Rational::from_int(1)
      let shift = @time.Rational(1L, n.to_int64())
      let child = children[0]
      let shifted : NodeCost = {
        ..child,
        events: child.events.mapped(unit, shift),
        work: child.work.mapped(unit, shift),
      }
      pieces([(shifted, 1.0)], true, false, n.to_double())
    }
    Slots(bounds) => {
      let total = bounds[bounds.length() - 1].to_double()
      pieces(
        children.mapi((k, child) => {
          (child, total / (bounds[k + 1] - bounds[k]).to_double())
        }),
        false,
        false,
        total,
      )
    }
  }
}

///|
/// How much one evaluation of `self` on a point time may grow its rational
/// numerator or denominator.
fn TimeMap::signal_magnitude_growth(self : TimeMap) -> Double {
  match self {
    Affine(scale, offset) =>
      scale.num.max(scale.den).max(offset.den).to_double()
    MirrorCycles => 1.0
    RotateCycles(cycles) => cycles.count().to_double()
    Slots(bounds) => bounds[bounds.length() - 1].to_double()
  }
}

///|
fn cmp_u128(
  a_hi : UInt64,
  a_lo : UInt64,
  b_hi : UInt64,
  b_lo : UInt64,
) -> Int32 {
  if a_hi < b_hi {
    -1
  } else if a_hi > b_hi {
    1
  } else if a_lo < b_lo {
    -1
  } else if a_lo > b_lo {
    1
  } else {
    0
  }
}

///|
fn position(t : @time.Rational) -> @clock_grid.Position {
  let result = @clock_grid.Position()
  result.set(t.num, t.den)
  result
}
