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
pub fn TimeSpan::duration(self : TimeSpan) -> @time.Rational raise QueryError {
  guard self.end_.checked_sub(self.begin) is Some(duration) else {
    raise TimeOverflow
  }
  duration
}

///|
pub fn TimeSpan::shift(
  self : TimeSpan,
  offset : @time.Rational,
) -> TimeSpan raise QueryError {
  Placement(origin=offset).to_parent_time(self)
}

///|
/// Where a local clock sits on its parent clock. Local time `t` becomes
/// `t / rate + origin` (`rate > 0`). Events and the buses they follow are
/// placed with the same value, so they stay on one clock.
#valtype
pub struct Placement {
  priv origin : @time.Rational
  priv rate : TimeScale
}

///|
let rational_zero : @time.Rational = @time.Rational::from_int(0)

///|
let identity_placement : Placement = {
  origin: rational_zero,
  rate: TimeScale::unit(),
}

///|
pub fn Placement::Placement(
  origin~ : @time.Rational = rational_zero,
  rate~ : TimeScale = TimeScale::unit(),
) -> Placement {
  { origin, rate, }
}

///|
fn Placement::is_identity(self : Placement) -> Bool {
  self.origin.num == 0L && self.rate.factor.num == self.rate.factor.den
}

///|
/// This placement followed by `outer`.
pub fn Placement::then(
  self : Placement,
  outer : Placement,
) -> Placement raise QueryError {
  if self.is_identity() {
    return outer
  }
  if outer.is_identity() {
    return self
  }
  guard self.rate.checked_times(outer.rate) is Some(rate) else {
    raise TimeOverflow
  }
  let origin = position(self.origin)
  outer.segment().convert_position(origin, to=Parent)
  { origin: as_rational(origin), rate, }
}

///|
/// Convert a span from the local clock to the parent clock.
pub fn Placement::to_parent_time(
  self : Placement,
  span : TimeSpan,
) -> TimeSpan raise QueryError {
  if self.is_identity() {
    span
  } else {
    self.segment().convert_span(span, to=Parent)
  }
}

///|
/// Convert a span from the parent clock to the local clock.
pub fn Placement::to_local_time(
  self : Placement,
  span : TimeSpan,
) -> TimeSpan raise QueryError {
  if self.is_identity() {
    span
  } else {
    self.segment().convert_span(span, to=Local)
  }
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
  // first cycle: cycle containing begin
  let mut cycle_start = @time.Rational(self.begin.floor(), 1L)
  while cycle_start < self.end_ {
    // The loop bound proves the next integer fits.
    let cycle_end = @time.Rational(cycle_start.num + 1L, 1L)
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
