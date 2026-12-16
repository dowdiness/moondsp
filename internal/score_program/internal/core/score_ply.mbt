///|
/// The boundary is relative to the whole's first cycle. Its grid is bounded
/// by SCORE_GROWTH; the clipped endpoint can have a full-width tick grid.
fn BusTime::compare_boundary(
  self : BusTime,
  cycle : Int64,
  num : Int64,
  den : Int64,
) -> Int32 {
  let c = cycle + num / den
  if self.c != c {
    self.c.compare(c)
  } else {
    compare_slot(self.num, den, self.den, num % den)
  }
}

///|
fn BusTime::set_boundary(
  self : BusTime,
  cycle : Int64,
  num : Int64,
  den : Int64,
) -> Unit {
  let phase = num % den
  let g = bus_gcd(phase, den)
  self.mixed(cycle + num / den, phase / g, den / g)
}

///|
fn ScoreRow::copy_payload(self : ScoreRow, src : ScoreRow) -> Unit {
  self.atom = src.atom
  self.tone = src.tone
  self.voice = src.voice
  self.slice = src.slice
  self.pan = src.pan
  self.route = src.route
  self.frame = src.frame
  self.source_start = src.source_start
  self.count = src.count
  for i in 0..<src.count {
    self.refs[i] = src.refs[i]
  }
}

///|
/// From the back, input i writes no earlier than i*n relative to base.
/// A write can alias its own input only on the last subdivision processed.
fn ScoreQuery::ply(
  self : ScoreQuery,
  base : Int32,
  n : Int32,
  point : Bool,
  before : Bool,
) -> Unit {
  let end = base + (self.used - base) * n
  self.emitted += end - self.used
  let mut out = end
  for i = self.used - 1; i >= base; i = i - 1 {
    let src = self.rows[i]
    let a = src.start
    let b = src.finish
    let cycle = a.c
    // Both endpoints came through the same inverse maps. Their LCM
    // divides the path's grid even when they reduced by different factors.
    let g = bus_gcd(a.den, b.den)
    let grid = a.den / g * b.den
    let start = a.num * (b.den / g)
    let step = (b.c - cycle) * grid + b.num * (a.den / g) - start
    let den = grid * n.to_int64()
    let first = start * n.to_int64()
    for right = first + n.to_int64() * step; right > first; right = right - step {
      self.passes += 1
      let left = right - step
      let hi = src.hi.compare_boundary(cycle, left, den)
      if hi < 0 || (hi == 0 && !(point && !before)) {
        continue
      }
      let lo = src.lo.compare_boundary(cycle, right, den)
      if lo > 0 || (lo == 0 && !(point && before)) {
        break
      }
      out -= 1
      self.passes += 1
      let row = self.rows[out]
      if out != i {
        row.copy_payload(src)
      }
      row.start.set_boundary(cycle, left, den)
      row.finish.set_boundary(cycle, right, den)
      let begin = if src.lo.compare_boundary(cycle, left, den) > 0 {
        src.lo
      } else {
        row.start
      }
      let finish = if src.hi.compare_boundary(cycle, right, den) < 0 {
        src.hi
      } else {
        row.finish
      }
      row.lo.mixed(begin.c, begin.num, begin.den)
      row.hi.mixed(finish.c, finish.num, finish.den)
    }
  }
  self.used = base + (end - out)
  if out != base {
    for i in out..<end {
      self.passes += 1
      self.move_row(i, base + (i - out))
    }
  }
}
