///|
/// Offsets borrow the queried image. A row is live only until the next query.
/// Voice and slice providers use the same scratch rows as sounding atoms.
struct ScoreRow {
  start : Position
  finish : Position
  lo : Position
  hi : Position
  mut atom : Int32
  mut tone : Int32
  mut voice : Int32
  mut slice : Int32
  mut pan : Int32
  mut route : Int32
  mut frame : Int32
  mut source_start : Double
  refs : FixedArray[Int32]
  mut count : Int32
}

///|
pub fn control(
  query : ScoreQuery,
  index : Int32,
  bus : BusReader,
  key : @control.Control,
) -> @control.ControlValue {
  let row = query.rows[index]
  let w = query.image
  let value = image_read_mixed(
    bus,
    w,
    row.route,
    key,
    row.lo.c,
    row.lo.num,
    row.lo.den,
    query.entry_tick,
    query.ticks,
  )
  if !value.is_absent() {
    return value
  }
  if key == Pan && row.pan != 0 {
    return @control.ControlValue(row.pan.to_double())
  }
  if row.slice != 0 && (key == Begin || key == End) {
    let index = w[row.slice + 5] + (if key == End { 1 } else { 0 })
    return @control.ControlValue(
      index.to_double() / w[row.slice + 4].to_double(),
    )
  }
  value
}

///|
struct ScoreQuery {
  mut image : Image
  mut placement : Int32
  mut lap : Int64
  rows : FixedArray[ScoreRow]
  time : Position
  negative_origin : Position
  mut entry_tick : Int64
  mut ticks : Int64
  mut used : Int32
  mut calls : Int32
  mut passes : Int32
  mut deepest : Int32
  mut emitted : Int32
}

///|
pub fn query_buffer() -> ScoreQuery {
  let rows = FixedArray::makei(SCORE_ROWS, _ => ScoreRow::{
    start: Position(),
    finish: Position(),
    lo: Position(),
    hi: Position(),
    atom: 0,
    tone: 0,
    voice: 0,
    slice: 0,
    pan: 0,
    route: 0,
    frame: 0,
    source_start: 0.0,
    refs: FixedArray::make(DEPTH_LIMIT, 0),
    count: 0,
  })
  {
    image: no_image,
    placement: 0,
    lap: 0L,
    rows,
    time: Position(),
    negative_origin: Position(),
    entry_tick: 0L,
    ticks: 1L,
    used: 0,
    calls: 0,
    passes: 0,
    deepest: 0,
    emitted: 0,
  }
}

///|
fn ScoreQuery::move_row(self : ScoreQuery, from : Int32, to : Int32) -> Unit {
  if from != to {
    let temp = self.rows[to]
    self.rows[to] = self.rows[from]
    self.rows[from] = temp
  }
}

///|
fn reflect_pair(a : Position, b : Position, anchor~ : Int64) -> Unit {
  reflect_time(a, anchor~)
  reflect_time(b, anchor~)
  let c = a.c
  let x = a.num
  let y = a.den
  a.mixed(b.c, b.num, b.den)
  b.mixed(c, x, y)
}

///|
/// Reflect both endpoints and reverse their order. The side of a point flips.
fn ScoreQuery::query_reversed(
  self : ScoreQuery,
  w : Image,
  child : Int32,
  lc : Int64,
  ln : Int64,
  ld : Int64,
  hc : Int64,
  hn : Int64,
  hd : Int64,
  before : Bool,
  anchor~ : Int64,
  route : Int32,
  choice : Int32,
  depth : Int32,
) -> Unit {
  let t = self.time
  t.mixed(lc, ln, ld)
  reflect_time(t, anchor~)
  let c = t.c
  let x = t.num
  let y = t.den
  t.mixed(hc, hn, hd)
  reflect_time(t, anchor~)
  let base = self.used
  self.visit(
    w,
    child,
    t.c,
    t.num,
    t.den,
    c,
    x,
    y,
    lc == hc && ln == hn && ld == hd && !before,
    route,
    choice,
    depth + 1,
  )
  for i in base..<self.used {
    self.passes += 1
    let e = self.rows[i]
    reflect_pair(e.start, e.finish, anchor~)
    reflect_pair(e.lo, e.hi, anchor~)
  }
}

///|
/// A positive rate preserves endpoint order.
fn ScoreQuery::query_scaled(
  self : ScoreQuery,
  w : Image,
  child : Int32,
  lc : Int64,
  ln : Int64,
  ld : Int64,
  hc : Int64,
  hn : Int64,
  hd : Int64,
  before : Bool,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64,
  anchor~ : Int64,
  route : Int32,
  choice : Int32,
  depth : Int32,
) -> Unit {
  let t = self.time
  t.mixed(lc, ln, ld)
  retime(t, rate_num~, rate_den~, offset~, anchor~)
  let c = t.c
  let x = t.num
  let y = t.den
  t.mixed(hc, hn, hd)
  retime(t, rate_num~, rate_den~, offset~, anchor~)
  let base = self.used
  self.visit(
    w,
    child,
    c,
    x,
    y,
    t.c,
    t.num,
    t.den,
    before,
    route,
    choice,
    depth + 1,
  )
  for i in base..<self.used {
    self.passes += 1
    let e = self.rows[i]
    retime(
      e.start,
      rate_num=rate_den,
      rate_den=rate_num,
      offset=-offset,
      anchor~,
    )
    retime(
      e.finish,
      rate_num=rate_den,
      rate_den=rate_num,
      offset=-offset,
      anchor~,
    )
    retime(e.lo, rate_num=rate_den, rate_den=rate_num, offset=-offset, anchor~)
    retime(e.hi, rate_num=rate_den, rate_den=rate_num, offset=-offset, anchor~)
  }
}

///|
fn image_branch_route(w : Image, route : Int32, index : Int32) -> Int32 {
  if route > 0 {
    w[route + index]
  } else {
    route
  }
}

///|
/// A nonempty half-open window or, internally, a single onset (lo == hi).
/// Points let slice and instrument merges sample outside the current fragment
/// without a guessed epsilon or a second implementation of the time maps.
fn ScoreQuery::visit(
  self : ScoreQuery,
  w : Image,
  p : Int32,
  lc : Int64,
  ln : Int64,
  ld : Int64,
  hc : Int64,
  hn : Int64,
  hd : Int64,
  before : Bool,
  route : Int32,
  choice : Int32,
  depth : Int32,
) -> Unit {
  self.calls += 1
  self.deepest = self.deepest.max(depth)
  let tag = w[p]
  let base = self.used
  let point = lc == hc && ln == hn && ld == hd
  let child = if w[p + 1] == 0 { 0 } else { w[p + 4] }
  match tag {
    0 => ()
    1 | 2 | 3 | 4 | 5 | 6 | 8 | 13 | 14 | 17 | 18 | 20 | 26 => {
      let t = self.time
      t.mixed(lc, ln, ld)
      let initial = t.cycle(before)
      let mut cycle = initial
      let slots = tag == 13 || tag == 14 || tag == 18
      let count = if tag == 18 { w[p + 2] } else { w[p + 1] }
      let ends = p + 4 + w[p + 1]
      let total = (if tag == 14 { w[ends + count - 1] } else { count }).to_int64()
      let mut first = if slots { slot_index(t, w, p, before) } else { 0 }
      t.mixed(hc, hn, hd)
      let last = if point { initial } else { t.cycle(true) }
      while cycle <= last {
        let ac = if cycle == initial { lc } else { cycle }
        let a = if cycle == initial { ln } else { 0L }
        let ad = if cycle == initial { ld } else { 1L }
        let bc = if cycle == last { hc } else { cycle + 1L }
        let b = if cycle == last { hn } else { 0L }
        let bd = if cycle == last { hd } else { 1L }
        if slots {
          t.mixed(bc, b, bd)
          let final_slot = if point { first } else { slot_index(t, w, p, true) }
          for i in first..<=final_slot {
            self.calls += 1
            let start = (if tag == 14 && i > 0 { w[ends + i - 1] } else { i }).to_int64()
            let end = (if tag == 14 { w[ends + i] } else { i + 1 }).to_int64()
            if tag != 18 || w[p + 5 + i] != 0 {
              let gx = gcd(start, total)
              let gy = gcd(end, total)
              let width = end - start
              self.query_scaled(
                w,
                if tag == 18 {
                  child
                } else {
                  w[p + 4 + i]
                },
                if i == first {
                  ac
                } else {
                  cycle
                },
                if i == first {
                  a
                } else {
                  start / gx
                },
                if i == first {
                  ad
                } else {
                  total / gx
                },
                if i == final_slot {
                  bc
                } else {
                  cycle
                },
                if i == final_slot {
                  b
                } else {
                  end / gy
                },
                if i == final_slot {
                  bd
                } else {
                  total / gy
                },
                before,
                rate_num=total,
                rate_den=width,
                offset=-start,
                anchor=cycle,
                route,
                0,
                depth + 1,
              )
            }
            if point {
              break
            }
          }
          first = 0
        } else if tag == 26 {
          let n = w[p + 5].to_int64()
          self.query_scaled(
            w,
            child,
            ac,
            a,
            ad,
            bc,
            b,
            bd,
            before,
            rate_num=n,
            rate_den=n,
            offset=rotation(cycle, n),
            anchor=cycle,
            route,
            choice,
            depth + 1,
          )
        } else if tag == 17 {
          self.query_reversed(
            w,
            child,
            ac,
            a,
            ad,
            bc,
            b,
            bd,
            before,
            anchor=cycle,
            route,
            choice,
            depth + 1,
          )
        } else if tag == 20 {
          let i = if cycle % w[p + 6].to_int64() == 0L { 1 } else { 0 }
          self.visit(
            w,
            w[p + 4 + i],
            ac,
            a,
            ad,
            bc,
            b,
            bd,
            before,
            image_branch_route(w, route, i),
            0,
            depth + 1,
          )
        } else {
          let tones = if tag == 4 && choice == 0 { w[p + 2] } else { 1 }
          for i in 0..<tones {
            let e = self.rows[self.used]
            self.used += 1
            self.emitted += 1
            e.start.set(cycle, 1L)
            e.finish.set(cycle + 1L, 1L)
            e.lo.mixed(ac, a, ad)
            e.hi.mixed(bc, b, bd)
            e.atom = p
            e.tone = if choice == 0 { i } else { w[choice] }
            e.voice = 0
            e.pan = 0
            e.slice = 0
            e.route = route
            e.frame = 0
            e.count = 0
          }
        }
        if point {
          break
        }
        cycle += 1L
      }
    }
    12 | 21 => {
      let selected = tag == 12 && choice != 0
      let first = if selected { w[choice] } else { 0 }
      let end = if selected { first + 1 } else { w[p + 1] }
      for i in first..<end {
        let at = self.used
        self.visit(
          w,
          w[p + 4 + i],
          lc,
          ln,
          ld,
          hc,
          hn,
          hd,
          before,
          image_branch_route(w, route, i),
          if selected {
            choice + 1
          } else {
            0
          },
          depth + 1,
        )
        if tag == 21 {
          for j in at..<self.used {
            self.passes += 1
            self.rows[j].pan = 2 * i - 1
          }
        }
      }
    }
    15 | 16 =>
      self.query_scaled(
        w,
        child,
        lc,
        ln,
        ld,
        hc,
        hn,
        hd,
        before,
        rate_num=rate_numerator(w, p),
        rate_den=rate_denominator(w, p),
        offset=0L,
        anchor=0L,
        route,
        choice,
        depth + 1,
      )
    27 => {
      self.visit(
        w,
        child,
        lc,
        ln,
        ld,
        hc,
        hn,
        hd,
        before,
        route,
        choice,
        depth + 1,
      )
      self.ply(base, w[p + 5], point, before)
    }
    23 => {
      self.visit(w, w[p + 5], lc, ln, ld, hc, hn, hd, before, 0, 0, depth + 1)
      let end = self.used
      for i in base..<end {
        self.passes += 1
        let step = self.rows[i]
        let at = self.used
        self.visit(
          w,
          child,
          step.start.c,
          step.start.num,
          step.start.den,
          step.start.c,
          step.start.num,
          step.start.den,
          false,
          route,
          0,
          depth + 1,
        )
        for j in at..<self.used {
          self.passes += 1
          let e = self.rows[j]
          e.start.mixed(step.start.c, step.start.num, step.start.den)
          e.finish.mixed(step.finish.c, step.finish.num, step.finish.den)
          e.lo.mixed(step.lo.c, step.lo.num, step.lo.den)
          e.hi.mixed(step.hi.c, step.hi.num, step.hi.den)
          e.slice = step.atom
        }
      }
      for i in end..<self.used {
        self.passes += 1
        self.move_row(i, base + (i - end))
      }
      self.used -= end - base
    }
    10 | 11 | 19 | 22 | 24 | 25 => {
      self.visit(
        w,
        child,
        lc,
        ln,
        ld,
        hc,
        hn,
        hd,
        before,
        route,
        choice,
        depth + 1,
      )
      if tag == 24 || tag == 25 {
        return
      }
      let mut dst = base
      for i in base..<self.used {
        self.passes += 1
        let e = self.rows[i]
        match tag {
          10 => {
            e.frame = p
            e.source_start = if w[p + 3] == 4 {
              e.start.within(image_score_i64(w, p + 7))
            } else {
              e.start.numerator().to_double() / e.start.den.to_double()
            }
          }
          11 => {
            e.refs[e.count] = p
            e.count += 1
          }
          19 =>
            if @random.draw_pair_u53(
                seed=w[p + 5],
                first=e.start.numerator(),
                second=e.start.den,
              ) <
              image_score_i64(w, p + 6).reinterpret_as_uint64() {
              continue
            }
          _ => {
            let at = self.used
            self.visit(
              w,
              w[p + 5],
              e.start.c,
              e.start.num,
              e.start.den,
              e.start.c,
              e.start.num,
              e.start.den,
              false,
              0,
              0,
              depth + 1,
            )
            if self.used > at {
              e.voice = self.rows[self.used - 1].atom
            }
            self.used = at
          }
        }
        self.move_row(i, dst)
        dst += 1
      }
      self.used = dst
    }
    _ => abort("signal in an event position")
  }
}

///|
/// Scheduler-facing unit: a member window already on the material clock.
pub fn query_entry(
  query : ScoreQuery,
  m : Material,
  index : Int32,
  lo : Position,
  hi : Position,
  entry_tick : Int64,
) -> Unit {
  let w = m.image
  let material = m.root
  query.image = w
  query.placement = m.placement
  query.lap = 0L
  let choices = image_member_choices(w, w[material + 2 + index])
  query.used = 0
  query.emitted = 0
  query.calls = 0
  query.passes = 0
  query.deepest = 0
  query.entry_tick = if m.placement == 0 { entry_tick } else { 0L }
  query.ticks = m.ticks
  query.visit(
    w,
    w[material],
    lo.c,
    lo.num,
    lo.den,
    hi.c,
    hi.num,
    hi.den,
    false,
    image_route_root(w, material),
    choices,
    1,
  )
}
