///|
/// Subtract phases on their joint grid, never absolute numerators. For a
/// placement the compiler includes both the repeat and the part in that grid.
fn subtract(position : Position, n : Int64, d : Int64) -> Unit {
  guard position.try_shift(n, d, subtract=true) else {
    abort("score placement proof violated")
  }
}

///|
fn add_shift(position : Position, n : Int64, d : Int64) -> Unit {
  guard position.try_shift(n, d, subtract=false) else {
    abort("score shift proof violated")
  }
}

///|
/// For period n/d, floor(t / period) = floor(floor(t*d) / n).
/// Only the fractional tick remainder is multiplied by d.
fn lap_at(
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
fn subtract_origin(
  position : Position,
  w : FixedArray[Int32],
  placement : Int32,
  lap : Int64,
) -> Unit {
  if placement == 0 {
    return
  }
  if lap != 0L {
    let p = w[15]
    subtract(position, lap * score_i64(w, p), score_i64(w, p + 2))
  }
  subtract(position, score_i64(w, placement + 2), score_i64(w, placement + 4))
}

///|
/// Scratch is owned by the scheduler. A cursor enumerates laps in time
/// order, then occurrences in authored order, then projected members.
priv struct PartCursor {
  view : PartContent
  lo : Position
  hi : Position
  mut begin : Int64
  mut end_tick : Int64
  mut lap : Int64
  mut last : Int64
  mut occurrence : Int32
  mut index : Int32
}

///|
fn cursor() -> PartCursor {
  {
    lo: Position(),
    view: blank(),
    hi: Position(),
    begin: 0L,
    end_tick: 0L,
    lap: 0L,
    last: -1L,
    occurrence: 0,
    index: 0,
  }
}

///|
/// The admitted block length is a ceiling. A short output buffer must
/// query only its own interval so onsets stay with the block that plays them.
pub fn begin_block(
  run : Performance,
  tick : Int64,
  tempo : @meter.Tempo,
  up_to~ : @meter.BlockFrames = run.frames,
) -> @meter.ClockStatus {
  let c = run.scratch
  c.last = -1L
  c.view.image = no_image
  clear_query(run.query)
  guard run.program is Some(p) else { return Completed }
  let grid = run.grid.ticks_per_cycle()
  let width = run.grid
    .block_ticks(run.frames, tempo)
    .min(run.grid.block_ticks(up_to, tempo))
  guard width <= run.grid.last_tick() - tick else { return Exhausted }
  c.begin = tick
  c.end_tick = c.begin + width
  c.occurrence = 0
  c.index = 0
  if p.image[14] == 2 {
    let table = p.image[15]
    let n = score_i64(p.image, table)
    let d = score_i64(p.image, table + 2)
    c.lap = lap_at(c.begin, grid, n, d, false)
    c.last = lap_at(c.end_tick, grid, n, d, true)
  } else {
    c.lap = 0L
    c.last = 0L
  }
  Completed
}

///|
fn PartCursor::place(self : PartCursor, m : PartContent) -> Bool {
  let w = m.image
  let a = self.lo
  let b = self.hi
  a.from_tick(self.begin, m.ticks)
  b.from_tick(self.end_tick, m.ticks)
  if m.placement == 0 {
    return true
  }
  if self.lap != 0L {
    let n = self.lap * score_i64(w, w[15])
    let d = score_i64(w, w[15] + 2)
    subtract(a, n, d)
    subtract(b, n, d)
  }
  let p = m.placement
  let start = score_i64(w, p + 2)
  let sd = score_i64(w, p + 4)
  let stop = score_i64(w, p + 6)
  let ed = score_i64(w, p + 8)
  if at_or_after(a, stop, ed) {
    return false
  }
  if at_or_after(b, stop, ed) {
    b.set_fraction(stop, ed)
  }
  subtract(b, start, sd)
  if b.cycle < 0L || (b.cycle == 0L && b.num == 0L) {
    return false
  }
  subtract(a, start, sd)
  if a.cycle < 0L {
    a.set_cycle(0L, 0L, 1L)
  }
  apply_section_rate(a, w, p, to=SectionTime)
  apply_section_rate(b, w, p, to=SectionTime)
  true
}

///|
priv enum SectionClock {
  SongTime
  SectionTime
}

///|
/// Convert a distance from the start of a section. The occurrence and
/// repetition offsets are handled by the caller on the song clock.
fn apply_section_rate(
  t : Position,
  w : FixedArray[Int32],
  placement : Int32,
  to~ : SectionClock,
) -> Unit {
  let section = w[placement + 1]
  let n = score_i64(w, section + 1)
  let d = score_i64(w, section + 3)
  match to {
    SectionTime => change_rate(t, rate_num=n, rate_den=d)
    SongTime => change_rate(t, rate_num=d, rate_den=n)
  }
}

///|
fn at_or_after(position : Position, n : Int64, d : Int64) -> Bool {
  if position.cycle != n / d {
    return position.cycle > n / d
  }
  let g = gcd(position.den, d)
  position.num * (d / g) >= n % d * (position.den / g)
}

///|
let no_image : FixedArray[Int32] = []

///|
fn clear_query(q : ScoreQuery) -> Unit {
  q.note_count = 0
  q.image = no_image
}

///|
pub fn next_member(run : Performance) -> Bool {
  let c = run.scratch
  let q = run.query
  guard run.program is Some(p) else { return false }
  while c.lap <= c.last {
    while c.occurrence < part_count(p) {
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
        find_member_notes(q, m, c.index, c.lo, c.hi, entry_tick(run, c.index))
        q.occurrence = if m.placement == 0 { -1 } else { c.occurrence }
        q.lap = c.lap
        let origin = q.negative_origin
        origin.set_cycle(0L, 0L, 1L)
        subtract_origin(origin, m.image, m.placement, c.lap)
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
  let r = q.notes[i]
  r.starts.cycle == r.seen_from.cycle &&
  r.starts.num == r.seen_from.num &&
  r.starts.den == r.seen_from.den
}
