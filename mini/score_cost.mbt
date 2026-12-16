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
fn ScoreCost::plus(self : ScoreCost, b : ScoreCost) -> ScoreCost {
  {
    calls: add_visits(self.calls, b.calls),
    passes: add_visits(self.passes, b.passes),
    emitted: add_visits(self.emitted, b.emitted),
    events: add_visits(self.events, b.events),
    reads: add_visits(self.reads, b.reads),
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
  let cap = CONSTRUCTION_LIMIT + 1
  {
    calls: (self.calls * n).min(cap),
    passes: (self.passes * n).min(cap),
    emitted: (self.emitted * n).min(cap),
    events: (self.events * n).min(cap),
    reads: (self.reads * n).min(cap),
    depth: self.depth,
  }
}

///|
fn score_fraction(w : FixedArray[Int32], p : Int32) -> @time.Rational {
  @time.Rational(score_i64(w, p), score_i64(w, p + 2))
}

///|
fn count_pieces(width : @time.Rational) -> Int32 {
  let q = width.floor().min(CONSTRUCTION_LIMIT.to_int64())
  (q.to_int() + (if width.den == 1L { 1 } else { 2 })).min(
    CONSTRUCTION_LIMIT + 1,
  )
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
      raise clock_limit()
    }
    span
  }
  let children : ScoreCost = match tag {
    0 => empty_cost
    1 | 2 | 3 | 4 | 5 | 6 | 8 => {
      let tones = if tag == 4 && choice == 0 { w[p + 2] } else { 1 }
      { ..empty_cost, events: tones, emitted: tones, }.times(cycles)
    }
    10 | 11 | 19 =>
      self.query(w[p + 4], choice, width, contained, depth + 1, growth)
    12 | 21 =>
      if tag == 12 && choice != 0 {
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
    13 | 14 | 18 => {
      let n = if tag == 18 { w[p + 2] } else { w[p + 1] }
      let total = (if tag == 14 { w[p + 3 + 2 * n] } else { n }).to_int64()
      let span = scaled(total, 1L)
      let k = count_pieces(span)
      let mut worst = empty_cost
      let mut sum = empty_cost
      // Every Euclidean hit has the same operand. Visit it just once.
      for i in 0..<(if tag == 18 { 1 } else { n }) {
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
      let full = if tag == 18 { upper } else { sum.times(cycles) }
      {
        calls: add_visits(k, upper.calls.min(full.calls)),
        passes: upper.passes.min(full.passes),
        events: upper.events.min(full.events),
        emitted: upper.emitted.min(full.emitted),
        reads: upper.reads.min(full.reads),
        depth: upper.depth,
      }
    }
    15 | 16 => {
      let n = score_i64(w, p + 5)
      let d = score_i64(w, p + 7)
      let span = if tag == 15 { scaled(n, d) } else { scaled(d, n) }
      self.query(
        w[p + 4],
        choice,
        span,
        contained && n == d,
        depth + 2,
        growth.child(w, p, 0),
      )
    }
    17 =>
      self.query(w[p + 4], choice, piece, true, depth + 2, growth).times(cycles)
    // Unlike a mirror, a translated piece can straddle a child cycle.
    26 =>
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
    27 => {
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
        passes: add_visits(child.passes, 3 * split.events),
        emitted: add_visits(child.emitted, (n - 1) * child.events),
      }
    }
    20 =>
      self
      .query(w[p + 4], 0, piece, true, depth + 1, growth)
      .peak(self.query(w[p + 5], 0, piece, true, depth + 1, growth))
      .times(cycles)
    22 | 23 => {
      let first = if tag == 22 { 4 } else { 5 }
      let a = self.query(
        w[p + first],
        if tag == 22 {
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
        events: if tag == 22 {
          a.events
        } else {
          b.events
        },
        passes: if tag == 22 {
          both.passes
        } else {
          add_visits(both.passes, add_visits(a.events, 2 * b.events))
        },
      }
    }
    24 | 25 => {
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
      let provider = if tag == 24 {
        1
      } else {
        let visits = self.provider(w[p + 5], 1, growth)
        w[p + 7] = visits
        visits
      }
      let cost = {
        ..empty_cost,
        reads: add_visits(score_controls.length() + depth, provider),
      }
      base.plus(cost.times(base.events))
    }
    _ => abort("not a score expression")
  }
  // These operators walk each returned row once, even for a unit rate.
  match tag {
    10 | 11 | 13 | 14 | 15 | 16 | 17 | 18 | 19 | 21 | 22 | 26 =>
      { ..unit, passes: children.events, }.plus(children)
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
      add_visits(children, child)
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
  add_visits(1 + comparisons, children)
}
