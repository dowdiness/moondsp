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
let rational_zero : @time.Rational = @time.Rational::zero()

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
  self.origin.is_zero() && self.rate.factor == @time.Rational::one()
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
  span : @time.Span,
) -> @time.Span raise QueryError {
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
  span : @time.Span,
) -> @time.Span raise QueryError {
  if self.is_identity() {
    span
  } else {
    self.segment().convert_span(span, to=Local)
  }
}
