///|
/// Single-source static cost witness, clock-growth proof, and follower-bound
/// analyzer for flat Int32 score images. Owned directly by `build` so the
/// playback-side `core`/`read` packages never carry compile-time cost code,
/// and callers (`mini`) use `Cost`, `ScoreCost`, `ClockPath`, `CostError`, and
/// `CostWitness` directly with zero wrapper types.

///|
/// A sum of two saturated costs still fits `Int32`.
pub const COST_LIMIT : Int32 = 0x3FFFFFFF

///|
/// A count of query work that saturates instead of wrapping. A figure below
/// `COST_LIMIT` is exact; one that reaches it is only known to be at least that.
#derive(Eq, Compare)
pub(all) struct Cost(Int32)

///|
pub impl Default for Cost with fn default() {
  Cost(0)
}

///|
pub impl Add for Cost with fn add(self, other) {
  Cost((self.0 + other.0).min(COST_LIMIT))
}

///|
pub impl Mul for Cost with fn mul(self, other) {
  let product = self.0.to_int64() * other.0.to_int64()
  Cost(product.min(COST_LIMIT.to_int64()).to_int())
}

///|
pub fn Cost::max(self : Cost, other : Cost) -> Cost {
  Cost(self.0.max(other.0))
}

///|
pub fn Cost::min(self : Cost, other : Cost) -> Cost {
  Cost(self.0.min(other.0))
}

///|
pub fn Cost::raw(self : Cost) -> Int32 {
  self.0
}

///|
/// Cap a cost just above `limit` for recording in a compiled score image.
pub fn Cost::admitted(self : Cost, limit : Int32) -> Int32 {
  self.0.min(limit + 1)
}

///|
/// How much of one thing a query spends, at most `count` and at most
/// `share + fixed`. `share` grows with the query's width: of rows, it adds up how
/// much of each whole lies in the query. `fixed` does not: of rows, it counts the
/// cuts, the ends that the query clips. Splitting rows multiplies only their share.
pub(all) struct Amount {
  count : Cost
  share : Double
  fixed : Cost
}

///|
/// An amount that is spent whatever the width.
pub fn Amount::fixed(count : Cost) -> Amount {
  { count, share: 0.0, fixed: count, }
}

///|
pub impl Add for Amount with fn add(self, b) {
  {
    count: self.count + b.count,
    share: self.share + b.share,
    fixed: self.fixed + b.fixed,
  }
}

///|
fn Amount::max(self : Amount, b : Amount) -> Amount {
  {
    count: self.count.max(b.count),
    share: self.share.max(b.share),
    fixed: self.fixed.max(b.fixed),
  }
}

///|
/// Both bound the same amount. The share stays the first one's, since a query
/// cut into pieces divides it by width, which the smaller of two would not obey.
fn Amount::min(self : Amount, b : Amount) -> Amount {
  {
    count: self.count.min(b.count),
    share: self.share,
    fixed: self.fixed.min(b.fixed),
  }
}

///|
pub fn Amount::times(self : Amount, n : Cost) -> Amount {
  self.pieces(n, n.0.to_double())
}

///|
/// `n` uses that follow one another in one query, and so divide its width.
pub fn Amount::in_turn(self : Amount, n : Cost) -> Amount {
  self.pieces(n, 1.0)
}

///|
/// `n` queries that together are `ratio` times as wide as this one.
fn Amount::pieces(self : Amount, n : Cost, ratio : Double) -> Amount {
  { count: self.count * n, share: self.share * ratio, fixed: self.fixed * n, }
}

///|
/// Rows after each whole is split into `n`.
fn Amount::split(self : Amount, n : Int32) -> Amount {
  let split = {
    ..self,
    count: self.count * Cost(n),
    share: self.share * n.to_double(),
  }
  { ..split, count: split.most(), }
}

///|
/// The least cost that is no less than `amount`.
pub fn Cost::at_least(amount : Double) -> Cost {
  if amount < COST_LIMIT.to_double() {
    Cost(amount.ceil().to_int())
  } else {
    Cost(COST_LIMIT)
  }
}

///|
/// The smaller of its two bounds.
pub fn Amount::most(self : Amount) -> Cost {
  self.count.min(self.fixed + Cost::at_least(self.share))
}

///|
/// At least what a query `ratio` times as wide spends of its share.
pub fn Amount::widened(self : Amount, ratio : Double) -> Amount {
  { ..self, share: self.share * ratio, }
}

///|
/// Measured in `Amount`, admitted and recorded in `Int32`.
pub(all) struct ScoreCost[N] {
  calls : N
  passes : N
  emitted : N
  events : N
  reads : N
  depth : Int32
}

///|
let nothing : Amount = Amount::fixed(Cost(0))

///|
pub let empty_cost : ScoreCost[Amount] = {
  calls: nothing,
  passes: nothing,
  emitted: nothing,
  events: nothing,
  reads: nothing,
  depth: 0,
}

///|
pub impl Default for ScoreCost[Amount] with fn default() {
  empty_cost
}

///|
/// The same measurement of every amount.
pub fn[A, B] ScoreCost::map(self : ScoreCost[A], f : (A) -> B) -> ScoreCost[B] {
  {
    calls: f(self.calls),
    passes: f(self.passes),
    emitted: f(self.emitted),
    events: f(self.events),
    reads: f(self.reads),
    depth: self.depth,
  }
}

///|
pub impl Add for ScoreCost[Amount] with fn add(self, b) {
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
  self : ScoreCost[Amount],
  b : ScoreCost[Amount],
) -> ScoreCost[Amount] {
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
fn ScoreCost::pieces(
  self : ScoreCost[Amount],
  n : Cost,
  ratio : Double,
) -> ScoreCost[Amount] {
  self.map(amount => amount.pieces(n, ratio))
}

///|
/// Errors raised by static cost and clock-path admission.
pub suberror CostError {
  BudgetExhausted
  NestingLimit(Int32)
  MagnitudeLimit(Double?)
}

///|
/// Errors raised while computing per-pool follower visit bounds.
pub suberror FollowerError {
  Exhausted
  PlaceConflict(Int32, Int32)
}

///|
/// Per-pool control keys and single-body flag needed by `follower_maxima`.
pub(all) struct PoolSpec {
  keys : ReadOnlyArray[@control.Control]
  has_body : Bool
}

///|
/// A compiled part's pattern root node and route root node for `follower_maxima`.
pub(all) struct PartRoute {
  root : Int32
  route : Int32
}

///|
/// Every reduced tick denominator divides `grid`. `growth` also bounds the
/// denominators introduced by whole events, independently of the tick grid.
#valtype
pub struct ClockPath {
  grid : Int64
  growth : Int64
  offset : Int64
}

///|
/// Create a root `ClockPath` on a validated tick grid.
pub fn ClockPath::ClockPath(grid : Int64) -> ClockPath {
  { grid, growth: 1L, offset: 0L, }
}

///|
pub fn ClockPath::grid(self : ClockPath) -> Int64 {
  self.grid
}

///|
pub fn common_grid(a : Int64, b : Int64) -> Int64 raise CostError {
  let h = a / @clock_grid.gcd(a, b)
  guard h <= @core.BUS_MAX / b else { raise MagnitudeLimit(None) }
  h * b
}

///|
/// Only one occurrence, and one lap if the song repeats, participate in
/// converting a tick to local time. Independent parts never share a grid.
pub fn placement_grid(
  start_den : Int64,
  end_den : Int64,
  repeat_den : Int64,
) -> Int64 raise CostError {
  let grid = common_grid(common_grid(start_den, end_den), repeat_den)
  guard grid <= @core.FINEST_GRID else {
    raise MagnitudeLimit(Some(grid.to_double()))
  }
  grid
}

///|
/// For a denominator dividing D, the uncancelled factor divides H = D/gcd(D,n).
/// Both terms in the phase sum fit together. On the inverse path the child
/// denominator divides H*d, so cancelling d recovers at most H again.
pub fn ClockPath::scaled(
  self : ClockPath,
  num~ : Int64,
  den~ : Int64,
) -> ClockPath raise CostError {
  let n = num
  let d = den
  let factor = n.max(d)
  guard factor <= @core.FINEST_GRID / self.growth else {
    raise MagnitudeLimit(None)
  }
  if factor == 1L {
    return self
  }
  let h = self.grid / @clock_grid.gcd(self.grid, n)
  guard h <= @core.BUS_MAX / (n + d) else { raise MagnitudeLimit(None) }
  let next_grid = h * d
  let next_offset = if self.offset == 0L || n <= d {
    self.offset
  } else {
    guard self.offset <= @core.BUS_MAX / n else { raise MagnitudeLimit(None) }
    (self.offset * n - 1L) / d + 1L
  }
  guard next_offset <= @core.BUS_MAX / next_grid else {
    raise MagnitudeLimit(None)
  }
  { grid: next_grid, growth: self.growth * factor, offset: next_offset, }
}

///|
fn ClockPath::child(
  self : ClockPath,
  w : FixedArray[Int32],
  p : Int32,
  i : Int32,
) -> ClockPath raise CostError {
  match w[p] {
    @core.TAG_SIGNAL =>
      self.scaled(
        num=@core.score_i64(w, p + @core.SIGNAL_RATE_NUM),
        den=@core.score_i64(w, p + @core.SIGNAL_RATE_DEN),
      )
    @core.TAG_SEQUENCE => self.scaled(num=w[p + 1].to_int64(), den=1L)
    @core.TAG_WEIGHTED => {
      let ends = p + 4 + w[p + 1]
      let start = if i == 0 { 0 } else { w[ends + i - 1] }
      self.scaled(
        num=w[ends + w[p + 1] - 1].to_int64(),
        den=(w[ends + i] - start).to_int64(),
      )
    }
    @core.TAG_FAST =>
      self.scaled(num=@core.score_i64(w, p + 5), den=@core.score_i64(w, p + 7))
    @core.TAG_SLOW =>
      self.scaled(num=@core.score_i64(w, p + 7), den=@core.score_i64(w, p + 5))
    @core.TAG_EUCLID => self.scaled(num=w[p + 2].to_int64(), den=1L)
    @core.TAG_ITER => {
      let n = w[p + 5].to_int64()
      self.scaled(num=n, den=n)
    }
    @core.TAG_PLY => {
      // Only whole boundaries are subdivided. The child's tick window is unchanged.
      let n = w[p + 5].to_int64()
      guard n <= @core.FINEST_GRID / self.growth else {
        raise MagnitudeLimit(None)
      }
      { ..self, growth: self.growth * n, }
    }
    @core.TAG_SCRAMBLE => {
      let n = w[p + 5].to_int64()
      self.scaled(num=n, den=n)
    }
    @core.TAG_SHIFT => {
      let shift_num = @core.score_i64(w, p + 5)
      let shift_den = @core.score_i64(w, p + 7)
      guard shift_den <= @core.FINEST_GRID / self.growth else {
        raise MagnitudeLimit(None)
      }
      let next_grid = common_grid(self.grid, shift_den)
      let abs_num = shift_num.abs()
      guard abs_num >= 0L else { raise MagnitudeLimit(None) }
      let whole = abs_num / shift_den +
        (if abs_num % shift_den != 0L { 1L } else { 0L })
      guard self.offset <= @core.BUS_MAX - whole else {
        raise MagnitudeLimit(None)
      }
      let next_offset = self.offset + whole
      guard next_offset <= @core.BUS_MAX / next_grid else {
        raise MagnitudeLimit(None)
      }
      { grid: next_grid, growth: self.growth * shift_den, offset: next_offset, }
    }
    @core.TAG_LOOP_CYCLE => {
      // LoopCycle projects every parent cycle into [start, start + cycles),
      // so the parent's offset never propagates into the child.
      let bound = w[p + 5].to_int64() + w[p + 6].to_int64()
      guard bound <= @core.BUS_MAX / self.grid else {
        raise MagnitudeLimit(None)
      }
      guard bound <= @core.BUS_MAX / self.growth else {
        raise MagnitudeLimit(None)
      }
      { ..self, offset: bound, }
    }
    _ => self
  }
}

///|
let cost_one_cycle : @time.Rational = @time.Rational::from_int(1)

///|
fn count_pieces(width : @time.Rational) -> Cost {
  let q = width.floor().min(COST_LIMIT.to_int64())
  Cost(q.to_int()) + Cost(if width.denominator == 1L { 1 } else { 2 })
}

///|
fn cycles_met(width : @time.Rational) -> Amount {
  { count: count_pieces(width), share: width.to_double(), fixed: Cost(2), }
}

///|
/// How often `piece` goes into `width`. A point is one piece.
fn ratio(width : @time.Rational, piece : @time.Rational) -> Double {
  if piece.is_positive() {
    width.to_double() / piece.to_double()
  } else {
    1.0
  }
}

///|
/// Whether `ScoreQuery::visit` walks every returned row once for `tag`.
fn tag_walks_rows(tag : Int32) -> Bool {
  match tag {
    @core.TAG_FRAME
    | @core.TAG_REFERENCE
    | @core.TAG_SEQUENCE
    | @core.TAG_WEIGHTED
    | @core.TAG_FAST
    | @core.TAG_SLOW
    | @core.TAG_REV
    | @core.TAG_EUCLID
    | @core.TAG_DEGRADE
    | @core.TAG_JUX
    | @core.TAG_INSTRUMENTS
    | @core.TAG_ITER
    | @core.TAG_LOOP_CYCLE
    | @core.TAG_SCRAMBLE
    | @core.TAG_SHIFT => true
    _ => false
  }
}

///|
/// Compile-time cost witness bound to a single flat score image buffer.
pub struct CostWitness {
  words : FixedArray[Int32]
  depth_limit : Int32
  construction_limit : Int32
  mut remaining : Int32
}

///|
pub fn CostWitness::CostWitness(
  words : FixedArray[Int32],
  depth_limit~ : Int32,
  construction_limit~ : Int32,
) -> CostWitness {
  { words, depth_limit, construction_limit, remaining: construction_limit, }
}

///|
pub fn CostWitness::words(self : CostWitness) -> FixedArray[Int32] {
  self.words
}

///|
pub fn CostWitness::spent_budget(self : CostWitness) -> Int32 {
  self.construction_limit - self.remaining
}

///|
fn CostWitness::charge(self : CostWitness, n : Int32) -> Unit raise CostError {
  guard n <= self.remaining else { raise BudgetExhausted }
  self.remaining -= n
}

///|
/// Width zero denotes a point lookup. After splitting at a cycle boundary,
/// another mirror or every cannot split the same piece again. A rate change
/// can, even when its output is shorter than a cycle.
/// Measure the static query cost of `root` over a window of `width` cycles.
pub fn CostWitness::query(
  self : CostWitness,
  root~ : Int32,
  choice~ : Int32 = 0,
  width~ : @time.Rational,
  clock~ : ClockPath,
) -> ScoreCost[Amount] raise CostError {
  self.query_node(root, choice, width, false, 1, clock)
}

///|
fn CostWitness::query_node(
  self : CostWitness,
  p : Int32,
  choice : Int32,
  width : @time.Rational,
  contained : Bool,
  depth : Int32,
  growth : ClockPath,
) -> ScoreCost[Amount] raise CostError {
  self.charge(1)
  guard depth <= self.depth_limit else { raise NestingLimit(self.depth_limit) }
  let w = self.words
  let tag = w[p]
  let cycles = if contained { Cost(1) } else { count_pieces(width) }
  let piece = if width > cost_one_cycle { cost_one_cycle } else { width }
  let point = @time.Rational::from_int(0)
  let unit = { ..empty_cost, calls: Amount::fixed(Cost(1)), depth, }
  fn scaled(n : Int64, d : Int64) -> @time.Rational raise CostError {
    width.mul_checked(@time.Rational(n, d)) catch {
      _ => raise MagnitudeLimit(None)
    }
  }
  let children : ScoreCost[Amount] = match tag {
    @core.TAG_SILENCE => empty_cost
    @core.TAG_NOTE
    | @core.TAG_CHORD
    | @core.TAG_VOICE
    | @core.TAG_SLICE_INDEX => {
      let tones = if tag == @core.TAG_CHORD && choice == 0 {
        Cost(w[p + 2] - 1)
      } else {
        Cost(1)
      }
      let rows = {
        count: cycles,
        share: width.to_double(),
        fixed: Cost(if width.is_positive() { 2 } else { 1 }),
      }.times(tones)
      { ..empty_cost, events: rows, emitted: rows, }
    }
    @core.TAG_FRAME | @core.TAG_REFERENCE | @core.TAG_DEGRADE =>
      self.query_node(w[p + 4], choice, width, contained, depth + 1, growth)
    @core.TAG_STACK | @core.TAG_JUX =>
      if tag == @core.TAG_STACK && choice != 0 {
        self.query_node(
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
            self.query_node(
              w[p + 4 + i],
              0,
              width,
              contained,
              depth + 1,
              growth,
            )
        }
        sum
      }
    @core.TAG_SEQUENCE | @core.TAG_WEIGHTED | @core.TAG_EUCLID => {
      let n = if tag == @core.TAG_EUCLID { w[p + 2] } else { w[p + 1] }
      let total = (if tag == @core.TAG_WEIGHTED { w[p + 3 + 2 * n] } else { n }).to_int64()
      let span = scaled(total, 1L)
      let slot = if span > cost_one_cycle { cost_one_cycle } else { span }
      let k = count_pieces(span)
      let mut worst = empty_cost
      let mut sum = empty_cost
      // Every Euclidean hit has the same operand. Visit it just once.
      for i in 0..<(if tag == @core.TAG_EUCLID { 1 } else { n }) {
        let child = self.query_node(
          w[p + 4 + i],
          0,
          slot,
          true,
          depth + 2,
          growth.child(w, p, i),
        )
        worst = worst.peak(child)
        sum = sum + child
      }
      let upper = worst.pieces(k, ratio(span, slot))
      if tag == @core.TAG_EUCLID {
        { ..upper, calls: cycles_met(span) + upper.calls, }
      } else {
        let full = sum.map(amount => amount.times(cycles))
        {
          calls: cycles_met(span) + upper.calls.min(full.calls),
          passes: upper.passes.min(full.passes),
          events: upper.events.min(full.events),
          emitted: upper.emitted.min(full.emitted),
          reads: upper.reads.min(full.reads),
          depth: upper.depth,
        }
      }
    }
    @core.TAG_FAST | @core.TAG_SLOW => {
      let n = @core.score_i64(w, p + 5)
      let d = @core.score_i64(w, p + 7)
      let span = if tag == @core.TAG_FAST { scaled(n, d) } else { scaled(d, n) }
      self.query_node(
        w[p + 4],
        choice,
        span,
        contained && n == d,
        depth + 2,
        growth.child(w, p, 0),
      )
    }
    @core.TAG_SHIFT =>
      self.query_node(
        w[p + 4],
        choice,
        width,
        false,
        depth + 1,
        growth.child(w, p, 0),
      )
    @core.TAG_REV =>
      self
      .query_node(w[p + 4], choice, piece, true, depth + 2, growth)
      .pieces(cycles, ratio(width, piece))
    @core.TAG_LOOP_CYCLE =>
      self
      .query_node(
        w[p + 4],
        choice,
        piece,
        true,
        depth + 2,
        growth.child(w, p, 0),
      )
      .pieces(cycles, ratio(width, piece))
    @core.TAG_SCRAMBLE => {
      let n = w[p + 5].to_int64()
      let span = scaled(n, 1L)
      let slot_width = @time.Rational(1L, n)
      let slot_span = if piece < slot_width { piece } else { slot_width }
      let child = self.query_node(
        w[p + 4],
        choice,
        slot_span,
        true,
        depth + 2,
        growth.child(w, p, 0),
      )
      let upper = child.pieces(count_pieces(span), ratio(width, slot_span))
      { ..upper, calls: cycles_met(span) + upper.calls, }
    }
    // Unlike a mirror, a translated piece can straddle a child cycle.
    @core.TAG_ITER =>
      self
      .query_node(
        w[p + 4],
        choice,
        piece,
        width.numerator == 0L,
        depth + 2,
        growth.child(w, p, 0),
      )
      .pieces(cycles, ratio(width, piece))
    @core.TAG_PLY => {
      let n = w[p + 5]
      let child = self.query_node(
        w[p + 4],
        choice,
        width,
        contained,
        depth + 1,
        growth.child(w, p, 0),
      )
      let rows = child.events.split(n)
      // Halving `n` copies down to none, for each end of what is kept.
      let mut tests = 0
      for left = n; left > 0; left = left >> 1 {
        tests += 2
      }
      let added = (child.events.count * Cost(n - 1)).min(rows.count)
      {
        ..child,
        events: rows,
        reads: child.reads.split(n),
        passes: child.passes + child.events.times(Cost(tests)) + rows,
        emitted: child.emitted + { ..rows, count: added, },
      }
    }
    @core.TAG_EVERY =>
      self
      .query_node(w[p + 4], 0, piece, true, depth + 1, growth)
      .peak(self.query_node(w[p + 5], 0, piece, true, depth + 1, growth))
      .pieces(cycles, ratio(width, piece))
    @core.TAG_INSTRUMENTS | @core.TAG_SLICE => {
      let first = if tag == @core.TAG_INSTRUMENTS { 4 } else { 5 }
      let a = self.query_node(
        w[p + first],
        if tag == @core.TAG_INSTRUMENTS {
          choice
        } else {
          0
        },
        width,
        contained,
        depth + 1,
        growth,
      )
      let b = self.query_node(
        w[p + 9 - first],
        0,
        point,
        true,
        depth + 1,
        growth,
      )
      let looked_up = {
        ..a,
        calls: a.calls + a.events.times(b.calls.count),
        passes: a.passes + a.events.times(b.passes.count),
        emitted: a.emitted + a.events.times(b.emitted.count),
        reads: a.reads + a.events.times(b.reads.count),
        depth: a.depth.max(b.depth),
      }
      if tag == @core.TAG_INSTRUMENTS {
        looked_up
      } else {
        let events = a.events.times(b.events.count)
        let passes = looked_up.passes + a.events + events.times(Cost(2))
        { ..looked_up, events, passes, }
      }
    }
    @core.TAG_CONTROL => {
      let base = self.query_node(
        w[p + 4],
        choice,
        width,
        contained,
        depth + 1,
        growth,
      )
      // Every occurrence of the same provider has identical lookup work.
      // Its clock proof, unlike the cost, depends on the enclosing path.
      let provider = if @core.control_has_provider(w[p + 1]) {
        let visits = self.provider(w[p + @core.CONTROL_PROVIDER], 1, growth)
        // The image keeps the capped figure plus the compile-time ramp bit.
        let work_slot = @core.control_work(p, w[p + 2])
        w[work_slot] = @core.encode_control_work(
          visits.admitted(self.construction_limit),
          has_ramp=@core.control_work_has_ramp(w[work_slot]),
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
      {
        ..base,
        reads: base.reads + base.events.times(Cost(1 + depth) + provider),
      }
    }
    _ => abort("not a score expression")
  }
  // Operators with `tag_walks_rows` walk each returned row once, even at unit rate.
  if tag_walks_rows(tag) {
    { ..unit, passes: children.events, } + children
  } else {
    unit + children
  }
}

///|
fn CostWitness::provider(
  self : CostWitness,
  p : Int32,
  depth : Int32,
  growth : ClockPath,
) -> Cost raise CostError {
  self.charge(1)
  guard depth <= self.depth_limit else { raise NestingLimit(self.depth_limit) }
  let w = self.words
  if w[p] == @core.TAG_SIGNAL {
    ignore(growth.child(w, p, 0))
  }
  let mut children = Cost(0)
  for i in 0..<w[p + 1] {
    let child = self.provider(w[p + 4 + i], depth + 1, growth.child(w, p, i))
    children = if w[p] == @core.TAG_STACK {
      children + child
    } else {
      children.max(child)
    }
  }
  // Slot lookup is a binary search followed by just one child. An overlay
  // can visit every child when the last provider with a value is the first.
  let mut comparisons = 0
  if w[p] == @core.TAG_SEQUENCE ||
    w[p] == @core.TAG_WEIGHTED ||
    w[p] == @core.TAG_EUCLID {
    let count = if w[p] == @core.TAG_EUCLID { w[p + 2] } else { w[p + 1] }
    for remaining = count - 1; remaining > 0; remaining = remaining >> 1 {
      comparisons += 1
    }
  }
  Cost(1 + comparisons) + children
}

///|
/// Upper bound on per-pool follower route visits across all active parts.
/// Bit zero of a selector means the underlying sound can pass through.
/// Remaining bits name the pools of possible overrides (up to 63 pools in UInt64).
pub fn CostWitness::follower_maxima(
  self : CostWitness,
  pools~ : ArrayView[PoolSpec],
  instrument_base~ : Int32,
  parts~ : ArrayView[PartRoute],
) -> FixedArray[Int32] raise FollowerError {
  let w = self.words
  let pool_count = pools.length()
  guard pool_count <= 63 else {
    abort("pool count exceeds UInt64 selector bitmask")
  }
  fn charge_one() -> Unit raise FollowerError {
    self.charge(1) catch {
      _ => raise Exhausted
    }
  }
  fn pool_of(code : Int32) -> Int32 {
    if code < 0 {
      0
    } else {
      instrument_base + code
    }
  }
  let peaks = FixedArray::make(pool_count, 0)
  let selectors : Map[Int32, UInt64] = Map([])
  fn selector(p : Int32) -> UInt64 raise FollowerError {
    charge_one()
    if selectors.get(p) is Some(mask) {
      return mask
    }
    let mask : UInt64 = match w[p] {
      @core.TAG_SILENCE => 1UL
      @core.TAG_VOICE => 2UL << pool_of(w[p + 4])
      _ => {
        let mut union : UInt64 = if w[p] == @core.TAG_EUCLID ||
          w[p] == @core.TAG_DEGRADE {
          1UL
        } else {
          0UL
        }
        for i in 0..<w[p + 1] {
          union = union | selector(w[p + 4 + i])
        }
        union
      }
    }
    selectors[p] = mask
    mask
  }
  let seen : Map[(Int32, Int32, UInt64), Unit] = Map([])
  fn visit(
    p : Int32,
    route : Int32,
    voices : UInt64,
  ) -> Unit raise FollowerError {
    if route == 0 {
      return
    }
    charge_one()
    let state = (p, route, voices)
    if seen.contains(state) {
      return
    }
    seen[state] = ()
    match w[p] {
      @core.TAG_SILENCE => ()
      @core.TAG_NOTE | @core.TAG_CHORD => {
        let mask : UInt64 = if (voices & 1UL) == 0UL {
          voices >> 1
        } else {
          (voices >> 1) | (1UL << pool_of(w[p + 4]))
        }
        for pool in 0..<pool_count {
          if (mask & (1UL << pool)) != 0UL {
            let n = @core.effect_on_route(w, route)
            if n >= 0 && pools[pool].has_body {
              raise PlaceConflict(n, pool)
            }
            let cost = @core.follower_read_cost(w, route, pools[pool].keys)
            peaks[pool] = peaks[pool].max(cost)
          }
        }
      }
      @core.TAG_STACK | @core.TAG_EVERY | @core.TAG_JUX =>
        for i in 0..<w[p + 1] {
          visit(w[p + 4 + i], @core.branch_route(w, route, i), voices)
        }
      @core.TAG_INSTRUMENTS => {
        let next = if (voices & 1UL) == 0UL {
          voices
        } else {
          (voices - 1UL) | selector(w[p + 5])
        }
        visit(w[p + 4], route, next)
      }
      @core.TAG_SLICE | @core.TAG_CONTROL => visit(w[p + 4], route, voices)
      _ =>
        for i in 0..<w[p + 1] {
          visit(w[p + 4 + i], route, voices)
        }
    }
  }
  for part in parts {
    visit(part.root, part.route, 1UL)
  }
  peaks
}
