///|
/// Only whole boundaries enter here. The inverse section rate is included
/// in their growth bound. The phase of the start, in contrast, divides the
/// joint grid, so its product with the reduced tick scale also fits.
fn projected_tick(
  boundary : Position,
  negative_start : Position,
  ticks : Int64,
) -> Int64 {
  let g = gcd(negative_start.den, ticks)
  let offset = negative_start.num * (ticks / g)
  let d = negative_start.den / g
  let phase = boundary.num * ticks
  let extra = compare_slot(offset % d, boundary.den, d, phase % boundary.den) <
    0
  let delta = phase / boundary.den - offset / d + (if extra { 1L } else { 0L })
  let borrow = delta < 0L
  let cycles = boundary.cycle -
    negative_start.cycle -
    (if borrow { 1L } else { 0L })
  let rest = if borrow { ticks + delta } else { delta }
  let limit = @clock_grid.last_tick(ticks)
  guard cycles >= 0L && cycles <= (limit - rest) / ticks else { return -1L }
  cycles * ticks + rest
}

///|
/// From when until when a note sounds, in ticks.
struct Span {
  mut start : Int64
  mut finish : Int64
}

///|
pub fn span() -> Span {
  { start: 0L, finish: 0L, }
}

///|
pub fn start_tick(span : Span) -> Int64 {
  span.start
}

///|
pub fn finish_tick(span : Span) -> Int64 {
  span.finish
}

///|
pub fn copy_span(span : Span, to~ : Span) -> Unit {
  to.start = span.start
  to.finish = span.finish
}

///|
/// Remember where the current part starts, for `tick_of`.
fn ScoreQuery::locate_start(self : ScoreQuery) -> Unit {
  let { image, row, lap, negative_start, .. } = self
  negative_start.set_cycle(0L, 0L, 1L)
  if row is Some(row) {
    subtract_laps(negative_start, image, lap)
    subtract(negative_start, row.start_num(image), row.start_den(image))
  }
}

///|
/// The tick of a position on the clock of the section.
fn ScoreQuery::tick_of(self : ScoreQuery, position : Position) -> Int64 {
  let { image, row, time, negative_start, ticks, .. } = self
  time.copy_from(position)
  if row is Some(row) {
    row.section(image).leave_clock(image, time)
  }
  projected_tick(time, negative_start, ticks)
}

///|
/// The whole release may extend past the part or the transport
/// horizon. Never publish half of a span on exhaustion.
pub fn project_span(
  query : ScoreQuery,
  i : Int32,
  out : Span,
) -> @meter.ClockStatus {
  let { starts, ends, .. } = query.notes[i]
  let start = query.tick_of(starts)
  let finish = query.tick_of(ends)
  guard start >= 0L && finish >= 0L else { return Exhausted }
  out.start = start
  out.finish = finish
  Completed
}
