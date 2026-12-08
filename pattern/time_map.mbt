///|
/// How a time transform maps outer time onto its children's time
/// (ADR-0024). Outer time is cut into pieces, and on each piece child time is
/// `a·t + b` with `a ≠ 0`. The coefficients and the piece boundaries are
/// written here and nowhere else. Event queries (`TimeMap::query`) and bus
/// signals (`BusSignal::Mapped`) both read them; they are scalars so that a
/// signal read stays allocation-free.
priv enum TimeMap {
  /// One piece: child time = `scale·t + offset` (`fast`, `slow`, placement).
  Affine(Rational, Rational)
  /// One piece per cycle c: child time = `2c + 1 − t` (`rev`).
  MirrorCycles
  /// One piece per slot k of each cycle c, for child k. `bounds` holds the
  /// n + 1 cumulative slot weights; slot k of cycle c shows its child's
  /// cycle c, `[c, c + 1)`.
  Slots(Array[Int64])
}

///|
/// `fast(scale)`.
fn TimeMap::scaled(scale : TimeScale) -> TimeMap {
  Affine(scale.factor, Rational::from_int(0))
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
/// From the outer clock to the local clock: `(t − origin) · rate`.
fn Placement::time_map(self : Placement) -> TimeMap {
  Affine(self.rate, self.offset())
}

///|
/// `b` of the placement's map: `−origin · rate`.
fn Placement::offset(self : Placement) -> Rational {
  if self.origin.num == 0L {
    return rational_zero
  }
  rational_zero - self.origin * self.rate
}

///|
/// Where slot `k` of cycle `cycle` begins, over the denominator
/// `bounds[n]`: `cycle + bounds[k] / bounds[n]`. Slot `n` is where the cycle
/// ends.
fn slot_bound(bounds : Array[Int64], cycle : Int64, k : Int32) -> Int64 {
  cycle * bounds[bounds.length() - 1] + bounds[k]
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
  cycle : Int64,
) -> Int32 {
  guard self is Slots(bounds) else { return 0 }
  let scaled = num * bounds[bounds.length() - 1]
  // The last slot whose bound comes before the time; slot 0 always does.
  let mut low = 0
  let mut high = bounds.length() - 2
  while low < high {
    let mid = (low + high + 1) / 2
    let bound = slot_bound(bounds, cycle, mid) * den
    if (if left { bound < scaled } else { bound <= scaled }) {
      low = mid
    } else {
      high = mid - 1
    }
  }
  low
}

///|
/// The cycle whose piece holds exact time `num / den`, as `offset_num` and
/// `slot_at` take it. A map with one piece needs none.
fn TimeMap::cycle_at(
  self : TimeMap,
  num : Int64,
  den : Int64,
  left : Bool,
) -> Int64 {
  match self {
    Affine(_, _) => 0L
    MirrorCycles | Slots(_) => time_floor(num, den, left)
  }
}

///|
/// The floor of `num / den`. With `left`, the limit from below: an exact
/// integer belongs to the previous unit, because a sample at `t` stands for
/// `[t, t + ε)` and mirroring turns that into `(t' - ε, t']`.
fn time_floor(num : Int64, den : Int64, left : Bool) -> Int64 {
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
    Slots(bounds) => bounds[bounds.length() - 1]
  }
}

///|
/// Denominator of `a` on slot `slot`.
fn TimeMap::scale_den(self : TimeMap, slot : Int32) -> Int64 {
  match self {
    Affine(scale, _) => scale.den
    MirrorCycles => 1L
    Slots(bounds) => bounds[slot + 1] - bounds[slot]
  }
}

///|
/// Numerator of `b` on slot `slot` of cycle `cycle`.
fn TimeMap::offset_num(self : TimeMap, cycle : Int64, slot : Int32) -> Int64 {
  match self {
    Affine(_, offset) => offset.num
    MirrorCycles => 2L * cycle + 1L
    Slots(bounds) =>
      cycle * (bounds[slot + 1] - bounds[slot]) -
      slot_bound(bounds, cycle, slot)
  }
}

///|
/// Denominator of `b` on slot `slot`.
fn TimeMap::offset_den(self : TimeMap, slot : Int32) -> Int64 {
  match self {
    Affine(_, offset) => offset.den
    MirrorCycles | Slots(_) => self.scale_den(slot)
  }
}

///|
/// `a` and `b` on slot `slot` of cycle `cycle`, as rationals. An affine map
/// already holds them reduced.
fn TimeMap::coefficients(
  self : TimeMap,
  cycle : Int64,
  slot : Int32,
) -> (Rational, Rational) {
  match self {
    Affine(scale, offset) => (scale, offset)
    MirrorCycles | Slots(_) =>
      (
        Rational(self.scale_num(), self.scale_den(slot)),
        Rational(self.offset_num(cycle, slot), self.offset_den(slot)),
      )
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
    }
  })
}

///|
/// `span` under the map `t -> a·t + b`. Only `rev` decreases, with
/// `a = −1`, which swaps the ends and skips the multiplication.
fn map_span(span : TimeSpan, a : Rational, b : Rational) -> TimeSpan {
  if a.den == 1L && a.num == -1L {
    return TimeSpan(b - span.end_, b - span.begin)
  }
  TimeSpan(a * span.begin + b, a * span.end_ + b)
}

///|
/// The inverse of `t -> a·t + b`, as its coefficients.
fn inverse_affine(a : Rational, b : Rational) -> (Rational, Rational) {
  // A mirror is its own inverse.
  if a.den == 1L && a.num == -1L {
    return (a, b)
  }
  // `a` is reduced and otherwise positive, so its reciprocal and a
  // negation need no gcd.
  let inverse : Rational = { num: a.den, den: a.num, }
  let back = b * inverse
  (inverse, { num: -back.num, den: back.den, })
}

///|
fn[A] append_mapped_events(
  result : Array[Event[A]],
  child : Pat[A],
  piece : TimeSpan,
  a : Rational,
  b : Rational,
) -> Unit {
  let (back_a, back_b) = inverse_affine(a, b)
  for ev in child.query(map_span(piece, a, b)) {
    let whole = match ev.whole {
      Some(whole) => Some(map_span(whole, back_a, back_b))
      None => None
    }
    result.push({
      whole,
      part: map_span(ev.part, back_a, back_b),
      value: ev.value,
    })
  }
}

///|
/// Query `children` through the map: each piece queries its slot's child
/// over the mapped span, and its events are mapped back.
fn[A] TimeMap::query(
  self : TimeMap,
  children : Array[Pat[A]],
  arc : TimeSpan,
) -> Array[Event[A]] {
  let result : Array[Event[A]] = []
  match self {
    Affine(a, b) => append_mapped_events(result, children[0], arc, a, b)
    MirrorCycles => {
      let mut cycle = arc.begin.floor()
      while arc.end_.compare_fraction(cycle, 1L) > 0 {
        let cycle_arc = TimeSpan(Rational(cycle, 1L), Rational(cycle + 1L, 1L))
        if cycle_arc.intersect(arc) is Some(piece) {
          let (a, b) = self.coefficients(cycle, 0)
          append_mapped_events(result, children[0], piece, a, b)
        }
        cycle += 1L
      }
    }
    Slots(bounds) => {
      let total = bounds[bounds.length() - 1]
      let mut cycle = arc.begin.floor()
      while arc.end_.compare_fraction(cycle, 1L) > 0 {
        let cycle_arc = TimeSpan(Rational(cycle, 1L), Rational(cycle + 1L, 1L))
        if cycle_arc.intersect(arc) is Some(intersected) {
          let begin = intersected.begin
          let first = self.slot_at(begin.num, begin.den, false, cycle)
          for slot in first..<(bounds.length() - 1) {
            let slot_start_num = slot_bound(bounds, cycle, slot)
            if intersected.end_.compare_fraction(slot_start_num, total) <= 0 {
              break
            }
            let slot_arc = TimeSpan(
              Rational(slot_start_num, total),
              Rational(slot_bound(bounds, cycle, slot + 1), total),
            )
            if slot_arc.intersect(arc) is Some(piece) {
              let (a, b) = self.coefficients(cycle, slot)
              append_mapped_events(result, children[slot], piece, a, b)
            }
          }
        }
        cycle += 1L
      }
    }
  }
  result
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
  // Mirrored pieces are the map's only ones cut at cycle boundaries.
  fn pieces(scales : Array[Double], mirror : Bool) -> NodeCost {
    let per_cycle = mirror
    {
      events: WidthBound::pieces(
        children.mapi((k, child) => (child.events, scales[k])),
        per_cycle~,
        mirror~,
      ),
      work: WidthBound::pieces(
        children.mapi((k, child) => (child.work, scales[k])),
        per_cycle~,
        mirror~,
      ),
      depth,
      magnitude,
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
    MirrorCycles => pieces([1.0], true)
    Slots(bounds) => {
      let total = bounds[bounds.length() - 1].to_double()
      {
        ..pieces(
          Array::makei(children.length(), k => {
            total / (bounds[k + 1] - bounds[k]).to_double()
          }),
          false,
        ),
        magnitude: magnitude * total,
      }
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
    Slots(bounds) => bounds[bounds.length() - 1].to_double()
  }
}
