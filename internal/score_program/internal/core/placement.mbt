///|
/// Subtract phases on their joint grid, never absolute numerators. For a
/// placement the compiler includes both the repeat and the part in that grid.
fn BusTime::subtract(self : BusTime, n : Int64, d : Int64) -> Unit {
  let h = self.den / bus_gcd(self.den, d)
  let den = h * d
  let diff = self.num * (den / self.den) - n % d * h
  let borrow = diff < 0L
  let phase = if borrow { diff + den } else { diff }
  let g = bus_gcd(phase, den)
  self.mixed(
    self.c - n / d - (if borrow { 1L } else { 0L }),
    phase / g,
    den / g,
  )
}

///|
fn BusTime::from_tick(self : BusTime, tick : Int64, grid : Int64) -> Unit {
  let g = bus_gcd(tick, grid)
  self.set(tick / g, grid / g)
}

///|
/// For period n/d, floor(t / period) = floor(floor(t*d) / n).
/// Only the fractional tick remainder is multiplied by d.
fn repetition(
  tick : Int64,
  grid : Int64,
  n : Int64,
  d : Int64,
  exclusive : Bool,
) -> Int64 {
  let phase = tick % grid * d
  let units = tick / grid * d + phase / grid
  (units - (if exclusive && phase % grid == 0L { 1L } else { 0L })) / n
}

///|
fn BusTime::subtract_origin(
  self : BusTime,
  w : Image,
  placement : Int32,
  lap : Int64,
) -> Unit {
  if placement == 0 {
    return
  }
  if lap != 0L {
    let p = w[15]
    self.subtract(lap * image_score_i64(w, p), image_score_i64(w, p + 2))
  }
  self.subtract(
    image_score_i64(w, placement + 2),
    image_score_i64(w, placement + 4),
  )
}

///|
/// Scratch is owned by the scheduler. A cursor enumerates laps in time
/// order, then occurrences in authored order, then projected members.
priv struct Cursor {
  view : Material
  lo : BusTime
  hi : BusTime
  mut begin : Int64
  mut end_tick : Int64
  mut lap : Int64
  mut last : Int64
  mut occurrence : Int32
  mut index : Int32
}

///|
fn cursor() -> Cursor {
  {
    lo: BusTime(),
    view: blank(),
    hi: BusTime(),
    begin: 0L,
    end_tick: 0L,
    lap: 0L,
    last: -1L,
    occurrence: 0,
    index: 0,
  }
}

///|
pub fn begin_window(run : Performance) -> @transport.ClockStatus {
  let c = run.scratch
  c.last = -1L
  c.view.image = no_image
  clear_query(run.query)
  guard run.program is Some(p) else { return Completed }
  let grid = run.clock.ticks_per_cycle()
  let width = run.clock.block_ticks(run.frames)
  guard width <= @clock_grid.last_tick(grid) - run.clock.tick() else {
    return Exhausted
  }
  c.begin = run.clock.tick()
  c.end_tick = c.begin + width
  c.occurrence = 0
  c.index = 0
  if p.image[14] == 2 {
    let table = p.image[15]
    let n = image_score_i64(p.image, table)
    let d = image_score_i64(p.image, table + 2)
    c.lap = repetition(c.begin, grid, n, d, false)
    c.last = repetition(c.end_tick, grid, n, d, true)
  } else {
    c.lap = 0L
    c.last = 0L
  }
  Completed
}

///|
fn Cursor::place(self : Cursor, m : Material) -> Bool {
  let w = m.image
  let a = self.lo
  let b = self.hi
  a.from_tick(self.begin, m.ticks)
  b.from_tick(self.end_tick, m.ticks)
  if m.placement == 0 {
    return true
  }
  if self.lap != 0L {
    let n = self.lap * image_score_i64(w, w[15])
    let d = image_score_i64(w, w[15] + 2)
    a.subtract(n, d)
    b.subtract(n, d)
  }
  let p = m.placement
  let start = image_score_i64(w, p + 2)
  let sd = image_score_i64(w, p + 4)
  let stop = image_score_i64(w, p + 6)
  let ed = image_score_i64(w, p + 8)
  if a.at_or_after(stop, ed) {
    return false
  }
  if b.at_or_after(stop, ed) {
    b.set(stop, ed)
  }
  b.subtract(start, sd)
  if b.c < 0L || (b.c == 0L && b.num == 0L) {
    return false
  }
  a.subtract(start, sd)
  if a.c < 0L {
    a.mixed(0L, 0L, 1L)
  }
  a.rate(w, w[p + 1] + 1, false)
  b.rate(w, w[p + 1] + 1, false)
  true
}

///|
fn BusTime::at_or_after(self : BusTime, n : Int64, d : Int64) -> Bool {
  if self.c != n / d {
    return self.c > n / d
  }
  let g = bus_gcd(self.den, d)
  self.num * (d / g) >= n % d * (self.den / g)
}

///|
let no_image : Image = Local([])

///|
fn clear_query(q : ScoreQuery) -> Unit {
  q.used = 0
  q.image = no_image
}

///|
pub fn next_entry(run : Performance) -> Bool {
  let c = run.scratch
  let q = run.query
  guard run.program is Some(p) else { return false }
  while c.lap <= c.last {
    while c.occurrence < occurrence_count(p) {
      let m = c.view
      if c.index == 0 {
        select(m, p, c.occurrence)
        if !c.place(m) {
          c.occurrence += 1
          continue
        }
        load_bounds(m, p)
      }
      if c.index < m.count {
        query_entry(q, m, c.index, c.lo, c.hi, entry_tick(run, c.index))
        q.lap = c.lap
        let origin = q.negative_origin
        origin.mixed(0L, 0L, 1L)
        origin.subtract_origin(m.image, m.placement, c.lap)
        c.index += 1
        return true
      }
      c.index = 0
      c.occurrence += 1
    }
    c.lap += 1L
    c.occurrence = 0
  }
  c.view.image = no_image
  clear_query(q)
  false
}

///|
pub fn is_onset(q : ScoreQuery, i : Int32) -> Bool {
  let r = q.rows[i]
  r.start.c == r.lo.c && r.start.num == r.lo.num && r.start.den == r.lo.den
}
