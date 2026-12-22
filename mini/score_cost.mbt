///|
/// Includes temporary structure and voice rows. No query needs more live rows
/// than the number of atoms it emits, even when a filter discards everything.
const SCORE_ROWS : Int32 = @build.SCORE_ROWS

///|
const SCORE_WORDS : Int32 = 16384

///|
const SCORE_COMPARE_WORDS : Int32 = 32768

///|
priv struct ScoreCost {
  calls : Int32
  passes : Int32
  emitted : Int32
  events : Int32
  reads : Int32
  depth : Int32
}

///|
let empty_cost : ScoreCost = {
  calls: 0,
  passes: 0,
  emitted: 0,
  events: 0,
  reads: 0,
  depth: 0,
}

///|
/// Costs saturate here, so that a sum of two still fits `Int32`. A figure
/// below it is exact; one that reaches it is only known to be at least that.
const COST_LIMIT : Int32 = 0x3FFFFFFF

///|
fn add_cost(a : Int32, b : Int32) -> Int32 {
  (a + b).min(COST_LIMIT)
}

///|
fn scale_cost(a : Int32, n : Int32) -> Int32 {
  (a.to_int64() * n.to_int64()).min(COST_LIMIT.to_int64()).to_int()
}

///|
/// The figure to report: infinite, hence `Overflow`, when it saturated.
fn reported_cost(n : Int32) -> Double {
  if n < COST_LIMIT {
    n.to_double()
  } else {
    1.0 / 0.0
  }
}

///|
fn ScoreCost::plus(self : ScoreCost, b : ScoreCost) -> ScoreCost {
  {
    calls: add_cost(self.calls, b.calls),
    passes: add_cost(self.passes, b.passes),
    emitted: add_cost(self.emitted, b.emitted),
    events: add_cost(self.events, b.events),
    reads: add_cost(self.reads, b.reads),
    depth: self.depth.max(b.depth),
  }
}

///|
fn ScoreCost::peak(self : ScoreCost, b : ScoreCost) -> ScoreCost {
  {
    calls: self.calls.max(b.calls),
    passes: self.passes.max(b.passes),
    emitted: self.emitted.max(b.emitted),
    events: self.events.max(b.events),
    reads: self.reads.max(b.reads),
    depth: self.depth.max(b.depth),
  }
}

///|
fn ScoreCost::times(self : ScoreCost, n : Int32) -> ScoreCost {
  {
    calls: scale_cost(self.calls, n),
    passes: scale_cost(self.passes, n),
    emitted: scale_cost(self.emitted, n),
    events: scale_cost(self.events, n),
    reads: scale_cost(self.reads, n),
    depth: self.depth,
  }
}

///|
/// The figures admission decides on and a score image records. They stop just
/// above `CONSTRUCTION_LIMIT`, which is below the work limit of an export.
fn ScoreCost::admitted(self : ScoreCost) -> ScoreCost {
  let cap = CONSTRUCTION_LIMIT + 1
  {
    calls: self.calls.min(cap),
    passes: self.passes.min(cap),
    emitted: self.emitted.min(cap),
    events: self.events.min(cap),
    reads: self.reads.min(cap),
    depth: self.depth,
  }
}

///|
fn score_fraction(w : FixedArray[Int32], p : Int32) -> @time.Rational {
  @time.Rational(score_i64(w, p), score_i64(w, p + 2))
}

///|
fn count_pieces(width : @time.Rational) -> Int32 {
  let q = width.floor().min(COST_LIMIT.to_int64())
  add_cost(q.to_int(), if width.den == 1L { 1 } else { 2 })
}

///|
priv struct Costing {
  words : FixedArray[Int32]
  at : Int32
  mut remaining : Int32
}

///|
fn Costing::charge(self : Costing, n : Int32) -> Unit raise SourceProblem {
  guard n <= self.remaining else { raise OverLimit(ConstructionWork(self.at)) }
  self.remaining -= n
}

///|
/// Width zero denotes a point lookup. After splitting at a cycle boundary,
/// another mirror or every cannot split the same piece again. A rate change
/// can, even when its output is shorter than a cycle.
fn Costing::query(
  self : Costing,
  p : Int32,
  choice : Int32,
  width : @time.Rational,
  contained : Bool,
  depth : Int32,
  growth : ClockPath,
) -> ScoreCost raise SourceProblem {
  self.charge(1)
  guard depth <= PLAYBACK_DEPTH_LIMIT else {
    raise OverLimit(Nesting(PLAYBACK_DEPTH_LIMIT))
  }
  let w = self.words
  let tag = w[p]
  let cycles = if contained { 1 } else { count_pieces(width) }
  let piece = if width > one_cycle { one_cycle } else { width }
  let point = @time.Rational::from_int(0)
  let unit = { ..empty_cost, calls: 1, depth, }
  fn scaled(n : Int64, d : Int64) -> @time.Rational raise SourceProblem {
    guard width.checked_mul(@time.Rational(n, d)) is Some(span) else {
      raise magnitude_limit_error()
    }
    span
  }
  let children : ScoreCost = match tag {
    @build.TAG_SILENCE => empty_cost
    @build.TAG_HIT
    | @build.TAG_SAMPLE
    | @build.TAG_NOTE
    | @build.TAG_CHORD
    | @build.TAG_INSTRUMENT
    | @build.TAG_SAMPLE_VOICE
    | @build.TAG_SLICE_INDEX => {
      let tones = if tag == @build.TAG_CHORD && choice == 0 {
        w[p + 2]
      } else {
        1
      }
      { ..empty_cost, events: tones, emitted: tones, }.times(cycles)
    }
    @build.TAG_FRAME | @build.TAG_REFERENCE | @build.TAG_DEGRADE =>
      self.query(w[p + 4], choice, width, contained, depth + 1, growth)
    @build.TAG_STACK | @build.TAG_JUX =>
      if tag == @build.TAG_STACK && choice != 0 {
        self.query(
          w[p + 4 + w[choice]],
          choice + 1,
          width,
          contained,
          depth + 1,
          growth,
        )
      } else {
        let mut sum = empty_cost
        for i in 0..<w[p + 1] {
          sum = sum.plus(
            self.query(w[p + 4 + i], 0, width, contained, depth + 1, growth),
          )
        }
        sum
      }
    @build.TAG_SEQUENCE | @build.TAG_WEIGHTED | @build.TAG_EUCLID => {
      let n = if tag == @build.TAG_EUCLID { w[p + 2] } else { w[p + 1] }
      let total = (if tag == @build.TAG_WEIGHTED {
        w[p + 3 + 2 * n]
      } else {
        n
      }).to_int64()
      let span = scaled(total, 1L)
      let k = count_pieces(span)
      let mut worst = empty_cost
      let mut sum = empty_cost
      // Every Euclidean hit has the same operand. Visit it just once.
      for i in 0..<(if tag == @build.TAG_EUCLID { 1 } else { n }) {
        let child = self.query(
          w[p + 4 + i],
          0,
          if span > one_cycle {
            one_cycle
          } else {
            span
          },
          true,
          depth + 2,
          growth.child(w, p, i),
        )
        worst = worst.peak(child)
        sum = sum.plus(child)
      }
      let upper = worst.times(k)
      let full = if tag == @build.TAG_EUCLID {
        upper
      } else {
        sum.times(cycles)
      }
      {
        calls: add_cost(k, upper.calls.min(full.calls)),
        passes: upper.passes.min(full.passes),
        events: upper.events.min(full.events),
        emitted: upper.emitted.min(full.emitted),
        reads: upper.reads.min(full.reads),
        depth: upper.depth,
      }
    }
    @build.TAG_FAST | @build.TAG_SLOW => {
      let n = score_i64(w, p + 5)
      let d = score_i64(w, p + 7)
      let span = if tag == @build.TAG_FAST {
        scaled(n, d)
      } else {
        scaled(d, n)
      }
      self.query(
        w[p + 4],
        choice,
        span,
        contained && n == d,
        depth + 2,
        growth.child(w, p, 0),
      )
    }
    @build.TAG_REV =>
      self.query(w[p + 4], choice, piece, true, depth + 2, growth).times(cycles)
    // Unlike a mirror, a translated piece can straddle a child cycle.
    @build.TAG_ITER =>
      self
      .query(
        w[p + 4],
        choice,
        piece,
        width.num == 0L,
        depth + 2,
        growth.child(w, p, 0),
      )
      .times(cycles)
    @build.TAG_PLY => {
      let n = w[p + 5]
      let child = self.query(
        w[p + 4],
        choice,
        width,
        contained,
        depth + 1,
        growth.child(w, p, 0),
      )
      let split = child.times(n)
      // Each candidate costs a test, at most one copy and one move.
      {
        ..child,
        events: split.events,
        reads: split.reads,
        passes: add_cost(child.passes, scale_cost(split.events, 3)),
        emitted: add_cost(child.emitted, scale_cost(child.events, n - 1)),
      }
    }
    @build.TAG_EVERY =>
      self
      .query(w[p + 4], 0, piece, true, depth + 1, growth)
      .peak(self.query(w[p + 5], 0, piece, true, depth + 1, growth))
      .times(cycles)
    @build.TAG_INSTRUMENTS | @build.TAG_SLICE => {
      let first = if tag == @build.TAG_INSTRUMENTS { 4 } else { 5 }
      let a = self.query(
        w[p + first],
        if tag == @build.TAG_INSTRUMENTS {
          choice
        } else {
          0
        },
        width,
        contained,
        depth + 1,
        growth,
      )
      let b = self
        .query(w[p + 9 - first], 0, point, true, depth + 1, growth)
        .times(a.events)
      let both = a.plus(b)
      {
        ..both,
        events: if tag == @build.TAG_INSTRUMENTS {
          a.events
        } else {
          b.events
        },
        passes: if tag == @build.TAG_INSTRUMENTS {
          both.passes
        } else {
          add_cost(both.passes, add_cost(a.events, scale_cost(b.events, 2)))
        },
      }
    }
    @build.TAG_SCALAR | @build.TAG_CONTROL => {
      let base = self.query(
        w[p + 4],
        choice,
        width,
        contained,
        depth + 1,
        growth,
      )
      // Every occurrence of the same provider has identical lookup work.
      // Its clock proof, unlike the cost, depends on the enclosing path.
      let provider = if tag == @build.TAG_SCALAR {
        1
      } else {
        let visits = self.provider(w[p + 5], 1, growth)
        // The image keeps the capped figure that it has always recorded.
        w[p + 7] = visits.min(CONSTRUCTION_LIMIT + 1)
        visits
      }
      let cost = {
        ..empty_cost,
        reads: add_cost(score_controls.length() + depth, provider),
      }
      base.plus(cost.times(base.events))
    }
    _ => abort("not a score expression")
  }
  // These operators walk each returned row once, even for a unit rate.
  match tag {
    @build.TAG_FRAME
    | @build.TAG_REFERENCE
    | @build.TAG_SEQUENCE
    | @build.TAG_WEIGHTED
    | @build.TAG_FAST
    | @build.TAG_SLOW
    | @build.TAG_REV
    | @build.TAG_EUCLID
    | @build.TAG_DEGRADE
    | @build.TAG_JUX
    | @build.TAG_INSTRUMENTS
    | @build.TAG_ITER => { ..unit, passes: children.events, }.plus(children)
    _ => unit.plus(children)
  }
}

///|
fn Costing::provider(
  self : Costing,
  p : Int32,
  depth : Int32,
  growth : ClockPath,
) -> Int32 raise SourceProblem {
  self.charge(1)
  guard depth <= PLAYBACK_DEPTH_LIMIT else {
    raise OverLimit(Nesting(PLAYBACK_DEPTH_LIMIT))
  }
  let w = self.words
  if w[p] == 9 {
    ignore(growth.child(w, p, 0))
  }
  let mut children = 0
  for i in 0..<w[p + 1] {
    let child = self.provider(w[p + 4 + i], depth + 1, growth.child(w, p, i))
    children = if w[p] == 12 {
      add_cost(children, child)
    } else {
      children.max(child)
    }
  }
  // Slot lookup is a binary search followed by just one child. An overlay
  // can visit every child when the last provider with a value is the first.
  let mut comparisons = 0
  if w[p] == 13 || w[p] == 14 || w[p] == 18 {
    let count = if w[p] == 18 { w[p + 2] } else { w[p + 1] }
    for remaining = count - 1; remaining > 0; remaining = remaining >> 1 {
      comparisons += 1
    }
  }
  add_cost(1 + comparisons, children)
}
