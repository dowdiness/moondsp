///|
/// A value positioned in time with both "ideal" and "actual" spans.
///
/// WHY two spans:
/// - `whole` — the event's ideal duration (e.g., a full cycle for a pure value).
///   Phase 5 uses this to determine gate-on/gate-off timing for note events.
/// - `part` — the portion of the event intersecting the query arc. When a query
///   slices through the middle of an event, `part` is the intersection.
/// - `whole` is None for continuous (non-onset) signals that don't trigger notes.
///
/// All combinators must transform both `whole` and `part` independently.
#derive(Debug)
pub struct Event[A] {
  whole : @time.Span?
  part : @time.Span
  value : A
}

///|
pub fn[A] Event::shift(
  self : Event[A],
  offset : @time.Rational,
) -> Event[A] raise QueryError {
  if offset.is_zero() {
    return self
  }
  let whole = match self.whole {
    Some(w) => Some(w.shift(offset) catch { _ => raise TimeOverflow })
    None => None
  }
  let part = self.part.shift(offset) catch { _ => raise TimeOverflow }
  { whole, part, value: self.value, }
}

///|
/// Move the whole event and its visible fragment together.
pub fn[A] Event::placed(
  self : Event[A],
  placement : Placement,
) -> Event[A] raise QueryError {
  if placement.is_identity() {
    return self
  }
  {
    whole: self.whole.map(whole => placement.to_parent_time(whole)),
    part: placement.to_parent_time(self.part),
    value: self.value,
  }
}

///|
pub impl[A : Debug] Show for Event[A] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend Event with Show::{to_string, output}
