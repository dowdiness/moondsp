///|
/// Half-open time interval [begin, end) with rational boundaries.
///
/// WHY half-open: adjacent cycle arcs must not overlap. [0,1) and [1,2) are
/// disjoint — the boundary point 1 belongs to the second arc only. This
/// prevents double-counting events at cycle boundaries.
///
/// WHY `end_` not `end`: avoids potential keyword collision in MoonBit.
#valtype
#derive(Eq, Debug)
pub struct TimeSpan {
  begin : @time.Rational
  end_ : @time.Rational
}

///|
pub impl Show for TimeSpan with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub fn TimeSpan::TimeSpan(
  begin : @time.Rational,
  end_ : @time.Rational,
) -> TimeSpan {
  { begin, end_, }
}

///|
pub fn TimeSpan::duration(self : TimeSpan) -> @time.Rational {
  self.end_ - self.begin
}

///|
pub fn TimeSpan::shift(self : TimeSpan, offset : @time.Rational) -> TimeSpan {
  if offset.num == 0L {
    return self
  }
  TimeSpan(self.begin + offset, self.end_ + offset)
}

///|
/// Where a local clock sits on an outer clock: local time `t` is outer time
/// `t / rate + origin` (`rate > 0`). Events and the buses they follow are
/// placed with the same value, so they stay on one clock.
#valtype
pub struct Placement {
  priv origin : @time.Rational
  priv rate : @time.Rational
}

///|
let rational_zero : @time.Rational = @time.Rational::from_int(0)

///|
let rational_one : @time.Rational = @time.Rational::from_int(1)

///|
let identity_placement : Placement = {
  origin: rational_zero,
  rate: rational_one,
}

///|
pub fn Placement::Placement(
  origin~ : @time.Rational = rational_zero,
  rate~ : @time.Rational = rational_one,
) -> Placement {
  if origin.num == 0L && rate.num == 1L && rate.den == 1L {
    identity_placement
  } else {
    { origin, rate, }
  }
}

///|
fn Placement::is_identity(self : Placement) -> Bool {
  self.origin.num == 0L && self.rate.num == 1L && self.rate.den == 1L
}

///|
/// Checked `self` followed by `outer`, returning `None` on `Int64` overflow.
fn Placement::checked_then(self : Placement, outer : Placement) -> Placement? {
  if self.is_identity() {
    return Some(outer)
  }
  if outer.is_identity() {
    return Some(self)
  }
  guard self.origin.checked_div(outer.rate) is Some(shifted) &&
    shifted.checked_add(outer.origin) is Some(origin) &&
    self.rate.checked_mul(outer.rate) is Some(rate) else {
    return None
  }
  Some({ origin, rate, })
}

///|
/// This placement followed by `outer`.
fn Placement::then(self : Placement, outer : Placement) -> Placement {
  match self.checked_then(outer) {
    Some(placed) => placed
    None => abort("Rational: Int64 overflow")
  }
}

///|
/// Checked `span` from the local clock on the outer clock, returning `None` on
/// `Int64` overflow.
fn Placement::checked_span(self : Placement, span : TimeSpan) -> TimeSpan? {
  if self.is_identity() {
    return Some(span)
  }
  guard self.checked_offset() is Some(offset) &&
    checked_inverse_affine(self.rate, offset) is Some((a, b)) else {
    return None
  }
  checked_map_span(span, a, b)
}

///|
/// `span` from the local clock on the outer clock.
fn Placement::span(self : Placement, span : TimeSpan) -> TimeSpan {
  if self.is_identity() {
    return span
  }
  let (a, b) = inverse_affine(self.rate, self.offset())
  map_span(span, a, b)
}

///|
/// Checked `span` from the outer clock on the local clock, returning `None` on
/// `Int64` overflow.
pub fn Placement::checked_local_span(
  self : Placement,
  span : TimeSpan,
) -> TimeSpan? {
  if self.is_identity() {
    return Some(span)
  }
  guard self.checked_offset() is Some(offset) else { return None }
  checked_map_span(span, self.rate, offset)
}

///|
/// `span` from the outer clock on the local clock.
pub fn Placement::local_span(self : Placement, span : TimeSpan) -> TimeSpan {
  if self.is_identity() {
    return span
  }
  map_span(span, self.rate, self.offset())
}

///|
pub fn TimeSpan::contains(self : TimeSpan, time : @time.Rational) -> Bool {
  self.begin <= time && time < self.end_
}

///|
pub fn TimeSpan::intersect(self : TimeSpan, other : TimeSpan) -> TimeSpan? {
  let begin_from_self = self.begin >= other.begin
  let end_from_self = self.end_ <= other.end_
  let begin = if begin_from_self { self.begin } else { other.begin }
  let end_ = if end_from_self { self.end_ } else { other.end_ }
  if begin < end_ {
    if begin_from_self && end_from_self {
      Some(self)
    } else if !begin_from_self && !end_from_self {
      Some(other)
    } else {
      Some({ begin, end_, })
    }
  } else {
    None
  }
}

///|
pub fn TimeSpan::whole_cycles(self : TimeSpan) -> Array[TimeSpan] {
  let result : Array[TimeSpan] = []
  let one = rational_one
  // first cycle: cycle containing begin
  let mut cycle_start = @time.Rational(self.begin.floor(), 1L)
  while cycle_start < self.end_ {
    guard cycle_start.checked_add(one) is Some(cycle_end) else { break }
    let arc = TimeSpan(cycle_start, cycle_end)
    match arc.intersect(self) {
      Some(intersection) => result.push(intersection)
      None => ()
    }
    cycle_start = cycle_end
  }
  result
}

///|
pub extend TimeSpan with Debug::{to_repr}

///|
pub extend TimeSpan with Eq::{not_equal, equal}

///|
pub extend TimeSpan with Show::{to_string, output}
