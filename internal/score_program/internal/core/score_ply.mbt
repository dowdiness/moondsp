///|
/// The boundary is relative to the whole's first cycle. Its grid is bounded
/// by SCORE_GROWTH; the clipped endpoint can have a full-width tick grid.
fn compare_boundary(
  position : Position,
  cycle : Int64,
  num : Int64,
  den : Int64,
) -> Int32 {
  let c = cycle + num / den
  if position.cycle != c {
    position.cycle.compare(c)
  } else {
    compare_slot(position.num, den, position.den, num % den)
  }
}

///|
fn set_boundary(
  position : Position,
  cycle : Int64,
  num : Int64,
  den : Int64,
) -> Unit {
  let phase = num % den
  let g = gcd(phase, den)
  position.set_cycle(cycle + num / den, phase / g, den / g)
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
/// The boundaries of the copies of one whole: number k is at
/// `cycle + (first + k * step) / den`. A buffer holds one for all of its rows,
/// since wasm-gc would allocate each that is returned.
priv struct Copies {
  mut cycle : Int64
  mut first : Int64
  mut step : Int64
  mut den : Int64
}

///|
fn Copies::Copies() -> Copies {
  { cycle: 0L, first: 0L, step: 0L, den: 1L, }
}

///|
/// Both endpoints came through the same inverse maps. Their LCM divides the
/// path's grid even when they reduced by different factors.
fn Copies::split(self : Copies, row : ScoreRow, n : Int32) -> Unit {
  let a = row.start
  let b = row.finish
  let g = gcd(a.den, b.den)
  let grid = a.den / g * b.den
  let start = a.num * (b.den / g)
  self.cycle = a.cycle
  self.first = start * n.to_int64()
  self.step = (b.cycle - a.cycle) * grid + b.num * (a.den / g) - start
  self.den = grid * n.to_int64()
}

///|
fn Copies::boundary(self : Copies, k : Int32) -> Int64 {
  self.first + k.to_int64() * self.step
}

///|
/// How many of the `n` boundaries from number `from` are before `position`, or
/// `at` it.
fn ScoreQuery::boundaries_passed(
  self : ScoreQuery,
  position : Position,
  n~ : Int32,
  from~ : Int32,
  at~ : Bool,
) -> Int32 {
  let copies = self.copies
  let mut low = 0
  let mut high = n
  while low < high {
    self.passes += 1
    let mid = (low + high) / 2
    let order = compare_boundary(
      position,
      copies.cycle,
      copies.boundary(from + mid),
      copies.den,
    )
    if order > 0 || (order == 0 && at) {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}

///|
/// Split each row into the copies that the query meets. The copies fill the
/// whole, so every row keeps at least one. Counted first and then written from
/// the back, a copy never lands on a row that is still to be read, and no more
/// rows are used than are kept.
fn ScoreQuery::ply(
  self : ScoreQuery,
  base : Int32,
  n : Int32,
  point : Bool,
  before : Bool,
) -> Unit {
  let copies = self.copies
  let mut kept = 0
  for i in base..<self.used {
    let row = self.rows[i]
    copies.split(row, n)
    let ended = self.boundaries_passed(
      row.lo,
      n~,
      from=1,
      at=!(point && before),
    )
    let begun = self.boundaries_passed(row.hi, n~, from=0, at=point && !before)
    row.first_copy = ended
    row.copies = begun - ended
    kept += row.copies
  }
  let mut out = base + kept
  for i = self.used - 1; i >= base; i = i - 1 {
    let src = self.rows[i]
    copies.split(src, n)
    let first = src.first_copy
    for k = first + src.copies - 1; k >= first; k = k - 1 {
      self.passes += 1
      out -= 1
      let row = self.rows[out]
      if out != i {
        row.copy_payload(src)
      }
      let left = copies.boundary(k)
      let right = copies.boundary(k + 1)
      set_boundary(row.start, copies.cycle, left, copies.den)
      set_boundary(row.finish, copies.cycle, right, copies.den)
      let begin = if compare_boundary(src.lo, copies.cycle, left, copies.den) >
        0 {
        src.lo
      } else {
        row.start
      }
      let finish = if compare_boundary(src.hi, copies.cycle, right, copies.den) <
        0 {
        src.hi
      } else {
        row.finish
      }
      row.lo.set_cycle(begin.cycle, begin.num, begin.den)
      row.hi.set_cycle(finish.cycle, finish.num, finish.den)
    }
  }
  self.emitted += base + kept - self.used
  self.used = base + kept
}
