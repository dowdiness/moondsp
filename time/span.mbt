///|
/// Half-open musical time interval `[start, end)` with exact `Rational`
/// boundaries.
///
/// Adjacent cycle spans do not overlap: `[0, 1)` and `[1, 2)` are disjoint
/// because boundary point `1` belongs to the second span only. A span with
/// `start >= end` represents an empty interval.
#valtype
#derive(Eq, Compare, Hash, Debug)
pub struct Span {
  start : Rational
  end : Rational
}

///|
pub fn Span::Span(start : Rational, end : Rational) -> Span {
  { start, end, }
}

///|
/// Whole-cycle span `[start, end)`.
pub fn Span::cycles(start : Int32, end : Int32) -> Span {
  { start: Rational::from_int(start), end: Rational::from_int(end), }
}

///|
pub fn Span::is_empty(self : Span) -> Bool {
  self.start >= self.end
}

///|
/// Non-negative length of the interval (`0` when `self.is_empty()`).
pub fn Span::length(self : Span) -> Rational raise RationalError {
  if self.start >= self.end {
    return Rational::zero()
  }
  self.end.sub_checked(self.start)
}

///|
pub fn Span::contains(self : Span, point : Rational) -> Bool {
  self.start <= point && point < self.end
}

///|
/// Intersection of two spans, or `None` when they do not overlap.
pub fn Span::overlap(self : Span, other : Span) -> Span? {
  let start_from_self = self.start >= other.start
  let end_from_self = self.end <= other.end
  let start = if start_from_self { self.start } else { other.start }
  let end = if end_from_self { self.end } else { other.end }
  if start < end {
    if start_from_self && end_from_self {
      Some(self)
    } else if !start_from_self && !end_from_self {
      Some(other)
    } else {
      Some({ start, end, })
    }
  } else {
    None
  }
}

///|
/// Translate both endpoints by `offset`, raising `Overflow` if either endpoint
/// exceeds `Int64`.
pub fn Span::shift(self : Span, offset : Rational) -> Span raise RationalError {
  guard !offset.is_zero() else { return self }
  { start: self.start.add_checked(offset), end: self.end.add_checked(offset), }
}

///|
/// Visit each non-empty slice of `self` clipped to whole-cycle boundaries
/// `[k, k + 1)` without allocating an intermediate array.
pub fn Span::each_cycle(self : Span, f : (Span) -> Unit raise?) -> Unit raise? {
  guard self.start < self.end else { return }
  let mut cycle = self.start.floor()
  let mut cycle_start = Rational::from_int64(cycle)
  while cycle_start < self.end {
    let next_cycle = cycle + 1L
    let cycle_end = Rational::from_int64(next_cycle)
    let slice_start = if self.start > cycle_start {
      self.start
    } else {
      cycle_start
    }
    let slice_end = if self.end < cycle_end { self.end } else { cycle_end }
    if slice_start < slice_end {
      f({ start: slice_start, end: slice_end, })
    }
    cycle = next_cycle
    cycle_start = cycle_end
  }
}

///|
/// Split `self` into non-empty slices clipped to whole-cycle boundaries
/// `[k, k + 1)`.
pub fn Span::whole_cycles(self : Span) -> Array[Span] {
  let result : Array[Span] = []
  self.each_cycle(slice => result.push(slice))
  result
}

///|
pub impl Show for Span with fn output(self, logger) {
  logger.write_char('[')
  Show::output(self.start, logger)
  logger.write_string(", ")
  Show::output(self.end, logger)
  logger.write_char(')')
}
