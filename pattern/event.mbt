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
  whole : TimeSpan?
  part : TimeSpan
  value : A
}

///|
pub fn[A] Event::shift(self : Event[A], offset : @time.Rational) -> Event[A] {
  if offset.num == 0L {
    return self
  }
  {
    whole: match self.whole {
      Some(whole) => Some(whole.shift(offset))
      None => None
    },
    part: self.part.shift(offset),
    value: self.value,
  }
}

///|
/// Checked `Event::placed`, returning `None` if placing `whole` or `part`
/// overflows `Int64`.
pub fn[A] Event::checked_placed(
  self : Event[A],
  placement : Placement,
) -> Event[A]? {
  if placement.is_identity() {
    return Some(self)
  }
  guard placement.checked_span(self.part) is Some(part) else { return None }
  let whole = match self.whole {
    Some(whole) =>
      match placement.checked_span(whole) {
        Some(placed) => Some(placed)
        None => return None
      }
    None => None
  }
  Some({ whole, part, value: self.value, })
}

///|
/// This event from a local clock on the outer clock of `placement`.
pub fn[A] Event::placed(self : Event[A], placement : Placement) -> Event[A] {
  if placement.is_identity() {
    return self
  }
  {
    whole: self.whole.map(whole => placement.span(whole)),
    part: placement.span(self.part),
    value: self.value,
  }
}

///|
pub impl[A : Debug] Show for Event[A] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend Event with Debug::{to_repr}

///|
pub extend Event with Show::{to_string, output}
