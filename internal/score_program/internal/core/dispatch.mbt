///|
/// Only whole boundaries enter here. The inverse section rate is included
/// in their growth bound. The placement phase, in contrast, divides the
/// joint grid, so its product with the reduced tick scale also fits.
fn projected_tick(
  boundary : Position,
  negative_origin : Position,
  ticks : Int64,
) -> Int64 {
  let g = gcd(negative_origin.den, ticks)
  let offset = negative_origin.num * (ticks / g)
  let d = negative_origin.den / g
  let phase = boundary.num * ticks
  let extra = compare_slot(offset % d, boundary.den, d, phase % boundary.den) <
    0
  let delta = phase / boundary.den - offset / d + (if extra { 1L } else { 0L })
  let borrow = delta < 0L
  let cycles = boundary.cycle -
    negative_origin.cycle -
    (if borrow { 1L } else { 0L })
  let rest = if borrow { ticks + delta } else { delta }
  let limit = @clock_grid.last_tick(ticks)
  guard cycles >= 0L && cycles <= (limit - rest) / ticks else { return -1L }
  cycles * ticks + rest
}

///|
struct Span {
  mut start : Int64
  mut finish : Int64
}

///|
pub fn span() -> Span {
  { start: 0L, finish: 0L, }
}

///|
pub fn start_tick(s : Span) -> Int64 {
  s.start
}

///|
pub fn finish_tick(s : Span) -> Int64 {
  s.finish
}

///|
fn ScoreQuery::project(self : ScoreQuery, t : Position) -> Int64 {
  let a = self.time
  a.set_cycle(t.cycle, t.num, t.den)
  if self.placement != 0 {
    apply_section_rate(a, self.image, self.placement, to=SongTime)
  }
  projected_tick(a, self.negative_origin, self.ticks)
}

///|
/// The whole release may extend past the occurrence or the transport
/// horizon. Never publish half of a span on exhaustion.
pub fn project_span(
  q : ScoreQuery,
  i : Int32,
  out : Span,
) -> @meter.ClockStatus {
  let r = q.notes[i]
  let start = q.project(r.starts)
  let finish = q.project(r.ends)
  guard start >= 0L && finish >= 0L else { return Exhausted }
  out.start = start
  out.finish = finish
  Completed
}
