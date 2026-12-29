///|
/// Includes temporary structure and voice rows. No query needs more live rows
/// than the number of atoms it emits, even when a filter discards everything.
const SCORE_ROWS : Int32 = @build.SCORE_ROWS

///|
const SCORE_WORDS : Int32 = 16384

///|
const SCORE_COMPARE_WORDS : Int32 = 32768

///|
/// A count of query work that saturates instead of wrapping. A figure below
/// `COST_LIMIT` is exact; one that reaches it is only known to be at least that.
#derive(Eq, Compare)
priv struct Cost(Int32)

///|
/// A sum of two saturated costs still fits `Int32`.
const COST_LIMIT : Int32 = 0x3FFFFFFF

///|
impl Add for Cost with fn add(self, other) {
  Cost((self.0 + other.0).min(COST_LIMIT))
}

///|
impl Mul for Cost with fn mul(self, other) {
  let product = self.0.to_int64() * other.0.to_int64()
  Cost(product.min(COST_LIMIT.to_int64()).to_int())
}

///|
fn Cost::max(self : Cost, other : Cost) -> Cost {
  Cost(self.0.max(other.0))
}

///|
fn Cost::min(self : Cost, other : Cost) -> Cost {
  Cost(self.0.min(other.0))
}

///|
/// The figure to report. A saturated one is not a measurement.
fn Cost::usage(self : Cost) -> BudgetUsage {
  match self.0 {
    COST_LIMIT..<_ => Overflow
    n => Measured(n.to_double())
  }
}

///|
/// The figure a score image records. It stops just above `CONSTRUCTION_LIMIT`,
/// which is above every limit that a compiled score has to keep.
fn Cost::admitted(self : Cost) -> Int32 {
  self.0.min(CONSTRUCTION_LIMIT + 1)
}

///|
/// Measured in `Cost`, admitted and recorded in `Int32`.
priv struct ScoreCost[N] {
  calls : N
  passes : N
  emitted : N
  events : N
  reads : N
  depth : Int32
}

///|
let empty_cost : ScoreCost[Cost] = {
  calls: Cost(0),
  passes: Cost(0),
  emitted: Cost(0),
  events: Cost(0),
  reads: Cost(0),
  depth: 0,
}

///|
impl Add for ScoreCost[Cost] with fn add(self, b) {
  {
    calls: self.calls + b.calls,
    passes: self.passes + b.passes,
    emitted: self.emitted + b.emitted,
    events: self.events + b.events,
    reads: self.reads + b.reads,
    depth: self.depth.max(b.depth),
  }
}

///|
fn ScoreCost::peak(
  self : ScoreCost[Cost],
  b : ScoreCost[Cost],
) -> ScoreCost[Cost] {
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
fn ScoreCost::times(self : ScoreCost[Cost], n : Cost) -> ScoreCost[Cost] {
  {
    calls: self.calls * n,
    passes: self.passes * n,
    emitted: self.emitted * n,
    events: self.events * n,
    reads: self.reads * n,
    depth: self.depth,
  }
}

///|
fn ScoreCost::admitted(self : ScoreCost[Cost]) -> ScoreCost[Int32] {
  {
    calls: self.calls.admitted(),
    passes: self.passes.admitted(),
    emitted: self.emitted.admitted(),
    events: self.events.admitted(),
    reads: self.reads.admitted(),
    depth: self.depth,
  }
}

///|
fn score_fraction(w : FixedArray[Int32], p : Int32) -> @time.Rational {
  @time.Rational(score_i64(w, p), score_i64(w, p + 2))
}

///|
fn count_pieces(width : @time.Rational) -> Cost {
  let q = width.floor().min(COST_LIMIT.to_int64())
  Cost(q.to_int()) + Cost(if width.denominator == 1L { 1 } else { 2 })
}

///|
priv struct Costing {
  words : FixedArray[Int32]
  at : Int32
  mut remaining : Int32
}

///|
fn Costing::charge(self : Costing, n : Int32) -> Unit raise SourceProblem {
  guard n <= self.remaining else {
    raise OverLimit(Exhausted(Construction, self.at))
  }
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
) -> ScoreCost[Cost] raise SourceProblem {
  self.charge(1)
  guard depth <= PLAYBACK_DEPTH_LIMIT else {
    raise OverLimit(Nesting(PLAYBACK_DEPTH_LIMIT))
  }
  let w = self.words
  let tag = w[p]
  let cycles = if contained { Cost(1) } else { count_pieces(width) }
  let piece = if width > one_cycle { one_cycle } else { width }
  let point = @time.Rational::from_int(0)
  let unit = { ..empty_cost, calls: Cost(1), depth, }
  fn scaled(n : Int64, d : Int64) -> @time.Rational raise SourceProblem {
    width.mul_checked(@time.Rational(n, d)) catch {
      _ => raise magnitude_limit_error()
    }
  }
  let children : ScoreCost[Cost] = match tag {
    @build.TAG_SILENCE => empty_cost
    @build.TAG_NOTE
    | @build.TAG_CHORD
    | @build.TAG_VOICE
    | @build.TAG_SLICE_INDEX => {
      let tones = if tag == @build.TAG_CHORD && choice == 0 {
        Cost(w[p + 2] - 1)
      } else {
        Cost(1)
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
          sum = sum +
            self.query(w[p + 4 + i], 0, width, contained, depth + 1, growth)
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
        sum = sum + child
      }
      let upper = worst.times(k)
      let full = if tag == @build.TAG_EUCLID {
        upper
      } else {
        sum.times(cycles)
      }
      {
        calls: k + upper.calls.min(full.calls),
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
    @build.TAG_SHIFT =>
      self.query(
        w[p + 4],
        choice,
        width,
        false,
        depth + 1,
        growth.child(w, p, 0),
      )
    @build.TAG_REV =>
      self.query(w[p + 4], choice, piece, true, depth + 2, growth).times(cycles)
    @build.TAG_LOOP_CYCLE =>
      self
      .query(w[p + 4], choice, piece, true, depth + 2, growth.child(w, p, 0))
      .times(cycles)
    @build.TAG_SCRAMBLE => {
      let n = w[p + 5].to_int64()
      let k = count_pieces(scaled(n, 1L))
      let slot_width = @time.Rational(1L, n)
      let slot_span = if piece < slot_width { piece } else { slot_width }
      let child = self.query(
        w[p + 4],
        choice,
        slot_span,
        true,
        depth + 2,
        growth.child(w, p, 0),
      )
      let upper = child.times(k)
      { ..upper, calls: k + upper.calls, }
    }
    // Unlike a mirror, a translated piece can straddle a child cycle.
    @build.TAG_ITER =>
      self
      .query(
        w[p + 4],
        choice,
        piece,
        width.numerator == 0L,
        depth + 2,
        growth.child(w, p, 0),
      )
      .times(cycles)
    @build.TAG_PLY => {
      let n = Cost(w[p + 5])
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
        passes: child.passes + Cost(3) * split.events,
        emitted: child.emitted + Cost(w[p + 5] - 1) * child.events,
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
      let both = a + b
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
          both.passes + a.events + Cost(2) * b.events
        },
      }
    }
    @build.TAG_CONTROL => {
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
      let provider = if @build.control_has_provider(w[p + 1]) {
        let visits = self.provider(w[p + @build.CONTROL_PROVIDER], 1, growth)
        // The image keeps the capped figure plus the compile-time ramp bit.
        let work_slot = @build.control_work(p, w[p + 2])
        w[work_slot] = @build.encode_control_work(
          visits.admitted(),
          has_ramp=@build.control_work_has_ramp(w[work_slot]),
        )
        visits
      } else {
        Cost(1)
      }
      // A value of an effect, which has no key. No note reads it.
      if w[p + 2] == 0 {
        return unit + base
      }
      // Single-pass onset collection visits each route link once regardless
      // of common control count or host-declared instrument parameters. What is
      // about sound after an effect is counted too, though a note only passes it.
      let cost = { ..empty_cost, reads: Cost(1 + depth) + provider, }
      base + cost.times(base.events)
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
    | @build.TAG_ITER
    | @build.TAG_LOOP_CYCLE
    | @build.TAG_SCRAMBLE
    | @build.TAG_SHIFT => { ..unit, passes: children.events, } + children
    _ => unit + children
  }
}

///|
fn Costing::provider(
  self : Costing,
  p : Int32,
  depth : Int32,
  growth : ClockPath,
) -> Cost raise SourceProblem {
  self.charge(1)
  guard depth <= PLAYBACK_DEPTH_LIMIT else {
    raise OverLimit(Nesting(PLAYBACK_DEPTH_LIMIT))
  }
  let w = self.words
  if w[p] == 9 {
    ignore(growth.child(w, p, 0))
  }
  let mut children = Cost(0)
  for i in 0..<w[p + 1] {
    let child = self.provider(w[p + 4 + i], depth + 1, growth.child(w, p, i))
    children = if w[p] == 12 { children + child } else { children.max(child) }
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
  Cost(1 + comparisons) + children
}
