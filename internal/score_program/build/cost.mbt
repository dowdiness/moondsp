///|
/// What a score costs to play at most, and proof that its times fit in their numbers.
/// Only the compiler needs it, so `core` and `read` do not have it.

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
/// `share + fixed`. `share` grows with the query's width: of notes, it adds up how
/// much of each whole lies in the query. `fixed` does not: of notes, it counts the
/// cuts, the ends that the query clips. Splitting notes multiplies only their share.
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
/// Notes after each whole is split into `n`.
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
/// What asking a score for its notes takes at most. It is measured in `Amount`, and
/// admitted and recorded in `Int32`.
pub(all) struct ScoreCost[N] {
  /// How many nodes are visited.
  node_visits : N
  /// How often a note that was found is gone through again.
  note_visits : N
  /// How many notes are made, with those that are only looked up or left out.
  notes_made : N
  /// How many are left.
  notes : N
  /// How many reads their controls cost.
  reads : N
  /// How many nodes are entered at one time.
  depth : Int32
}

///|
let nothing : Amount = Amount::fixed(Cost(0))

///|
pub let empty_cost : ScoreCost[Amount] = {
  node_visits: nothing,
  note_visits: nothing,
  notes_made: nothing,
  notes: nothing,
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
    node_visits: f(self.node_visits),
    note_visits: f(self.note_visits),
    notes_made: f(self.notes_made),
    notes: f(self.notes),
    reads: f(self.reads),
    depth: self.depth,
  }
}

///|
/// Each amount put together with the same one of `other`.
fn ScoreCost::zip(
  self : ScoreCost[Amount],
  other : ScoreCost[Amount],
  f : (Amount, Amount) -> Amount,
) -> ScoreCost[Amount] {
  {
    node_visits: f(self.node_visits, other.node_visits),
    note_visits: f(self.note_visits, other.note_visits),
    notes_made: f(self.notes_made, other.notes_made),
    notes: f(self.notes, other.notes),
    reads: f(self.reads, other.reads),
    depth: self.depth.max(other.depth),
  }
}

///|
pub impl Add for ScoreCost[Amount] with fn add(self, other) {
  self.zip(other, (a, b) => a + b)
}

///|
/// The larger of each amount.
fn ScoreCost::max(
  self : ScoreCost[Amount],
  other : ScoreCost[Amount],
) -> ScoreCost[Amount] {
  self.zip(other, Amount::max)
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
/// With one more visit of each note that is left.
fn ScoreCost::and_each_note(self : ScoreCost[Amount]) -> ScoreCost[Amount] {
  { ..self, note_visits: self.notes + self.note_visits, }
}

///|
/// With the visits of its steps, for each of which a node counts once more.
fn ScoreCost::and_steps(
  self : ScoreCost[Amount],
  steps : Amount,
) -> ScoreCost[Amount] {
  { ..self, node_visits: steps + self.node_visits, }
}

///|
/// Errors raised by static cost and clock-path admission.
pub suberror CostError {
  /// More work than this.
  BudgetExhausted(Int32)
  NestingLimit(Int32)
  MagnitudeLimit(Double?)
}

///|
pub fn common_grid(a : Int64, b : Int64) -> Int64 raise CostError {
  let h = a / @clock_grid.gcd(a, b)
  guard h <= @clock_grid.MAX_TIME / b else { raise MagnitudeLimit(None) }
  h * b
}

///|
/// Only one part, and one lap if the song repeats, participate in
/// converting a tick to local time. Independent parts never share a grid.
pub fn placement_grid(
  start_den : Int64,
  end_den : Int64,
  lap_den : Int64,
) -> Int64 raise CostError {
  let grid = common_grid(common_grid(start_den, end_den), lap_den)
  guard grid <= @core.FINEST_GRID else {
    raise MagnitudeLimit(Some(grid.to_double()))
  }
  grid
}

///|
/// How large the numbers of a time can get on the clock of a node.
#valtype
pub struct TimeBounds {
  /// Every reduced denominator of a tick divides it.
  grid : Int64
  /// It bounds the denominators that whole notes bring in, whatever the grid is.
  finest_division : Int64
  /// The part of it from shifts that nothing divided since. Another shift that fits on the
  /// same grid makes it no finer.
  shifts : Int64
  /// How far from the cycle of the tick the clock of the node can be.
  farthest_cycle : Int64
}

///|
/// Those of the clock on which `grid` ticks are one cycle.
pub fn TimeBounds::TimeBounds(grid : Int64) -> TimeBounds {
  { grid, finest_division: 1L, shifts: 1L, farthest_cycle: 0L, }
}

///|
/// Divide whole notes by `factor` more.
fn TimeBounds::divided(
  self : TimeBounds,
  factor : Int64,
) -> TimeBounds raise CostError {
  guard factor <= @core.FINEST_GRID / self.finest_division else {
    raise MagnitudeLimit(None)
  }
  { ..self, finest_division: self.finest_division * factor, shifts: 1L, }
}

///|
/// Those of a clock on another grid, with this farthest cycle.
fn TimeBounds::on_grid(
  self : TimeBounds,
  grid : Int64,
  farthest_cycle~ : Int64,
) -> TimeBounds raise CostError {
  guard farthest_cycle <= @clock_grid.MAX_TIME / grid else {
    raise MagnitudeLimit(None)
  }
  { ..self, grid, farthest_cycle, }
}

///|
/// For a denominator dividing D, the uncancelled factor divides H = D/gcd(D,n).
/// Both terms in the phase sum fit together. On the inverse path the child
/// denominator divides H*d, so cancelling d recovers at most H again.
pub fn TimeBounds::scaled(
  self : TimeBounds,
  num~ : Int64,
  den~ : Int64,
) -> TimeBounds raise CostError {
  let factor = num.max(den)
  let divided = self.divided(factor)
  if factor == 1L {
    return self
  }
  let h = self.grid / @clock_grid.gcd(self.grid, num)
  guard h <= @clock_grid.MAX_TIME / (num + den) else {
    raise MagnitudeLimit(None)
  }
  let farthest = self.farthest_cycle
  let farthest_cycle = if farthest == 0L || num <= den {
    farthest
  } else {
    guard farthest <= @clock_grid.MAX_TIME / num else {
      raise MagnitudeLimit(None)
    }
    (farthest * num - 1L) / den + 1L
  }
  divided.on_grid(h * den, farthest_cycle~)
}

///|
/// Those of the clock `num / den` cycles later or earlier.
fn TimeBounds::shifted(
  self : TimeBounds,
  num~ : Int64,
  den~ : Int64,
) -> TimeBounds raise CostError {
  let finer = den / @clock_grid.gcd(self.shifts, den)
  let divided = { ..self.divided(finer), shifts: self.shifts * finer, }
  let grid = common_grid(self.grid, den)
  let distance = num.abs()
  guard distance >= 0L else { raise MagnitudeLimit(None) }
  let whole = distance / den + (if distance % den != 0L { 1L } else { 0L })
  guard self.farthest_cycle <= @clock_grid.MAX_TIME - whole else {
    raise MagnitudeLimit(None)
  }
  divided.on_grid(grid, farthest_cycle=self.farthest_cycle + whole)
}

///|
/// Those of the clock of child `i` of `node`.
fn TimeBounds::of_child(
  self : TimeBounds,
  image : @layout.ScoreImage,
  node : @layout.Node,
  i : Int32,
) -> TimeBounds raise CostError {
  match node.operation(image) {
    Signal =>
      self.scaled(
        num=node.signal_rate_num(image),
        den=node.signal_rate_den(image),
      )
    Sequence | Weighted | Euclid => {
      let ends = node.step_ends(image)
      let total = ends.end(image, node.step_count(image) - 1)
      let weight = ends.end(image, i) - ends.start(image, i)
      self.scaled(num=total.to_int64(), den=weight.to_int64())
    }
    Fast => self.scaled(num=node.rate_num(image), den=node.rate_den(image))
    Iter => {
      let pieces = node.iter_pieces(image)
      self.scaled(num=pieces, den=pieces)
    }
    Scramble => {
      let slots = node.scramble_slots(image).to_int64()
      self.scaled(num=slots, den=slots)
    }
    // The clock of a part stands still in the turns of the others, and goes on for a note
    // that sounds on after its own. So it can be a whole lap further.
    Turns => {
      let count = node.step_count(image)
      let lap = node.step_ends(image).end(image, count - 1).to_int64()
      guard self.farthest_cycle <= @clock_grid.MAX_TIME - lap else {
        raise MagnitudeLimit(None)
      }
      self.on_grid(self.grid, farthest_cycle=self.farthest_cycle + lap)
    }
    // Only whole notes are divided. The child has the same window.
    Ply => self.divided(node.ply_copies(image).to_int64())
    Shift => self.shifted(num=node.shift_num(image), den=node.shift_den(image))
    LoopCycle => {
      // Time is in one of these cycles, however far away it was. The progress of the
      // pattern does not go through the loop.
      let farthest_cycle = self.farthest_cycle.max(
        node.loop_start(image) + node.loop_length(image),
      )
      guard farthest_cycle <= @clock_grid.MAX_TIME / self.finest_division else {
        raise MagnitudeLimit(None)
      }
      self.on_grid(self.grid, farthest_cycle~)
    }
    _ => self
  }
}

///|
/// Those of the clock of step `i` of `node`, for a note that sounds after the step. By the
/// time that the step comes again, the clock is as many cycles further as the step goes into
/// two cycles of `node`.
fn TimeBounds::ringing_on(
  self : TimeBounds,
  image : @layout.ScoreImage,
  node : @layout.Node,
  i : Int32,
) -> TimeBounds raise CostError {
  let ends = node.step_ends(image)
  let total = ends.end(image, node.step_count(image) - 1).to_int64()
  let weight = (ends.end(image, i) - ends.start(image, i)).to_int64()
  let further = 2L * total / weight + 1L
  guard self.farthest_cycle <= @clock_grid.MAX_TIME - further else {
    raise MagnitudeLimit(None)
  }
  self.on_grid(self.grid, farthest_cycle=self.farthest_cycle + further)
}

///|
/// The route of child `i` of a sequence. A `Euclid` has one child for all of its pulses,
/// and their routes cost the same.
fn @layout.Route::of_step_child(
  self : @layout.Route,
  image : @layout.ScoreImage,
  node : @layout.Node,
  i : Int32,
) -> @layout.Route {
  if node.operation(image) is Euclid {
    for step in 0..<node.step_count(image) {
      if node.child_at_step(image, step) is Some(_) {
        return self.branch(image, step)
      }
    }
  }
  self.branch(image, i)
}

///|
let one_cycle : @time.Rational = @time.Rational::from_int(1)

///|
let moment : @time.Rational = @time.Rational::from_int(0)

///|
/// How many cycles a window of `width` can touch.
fn count_cycles(width : @time.Rational) -> Cost {
  let whole = width.floor().min(COST_LIMIT.to_int64())
  Cost(whole.to_int()) + Cost(if width.denominator == 1L { 1 } else { 2 })
}

///|
fn cycles_met(width : @time.Rational) -> Amount {
  { count: count_cycles(width), share: width.to_double(), fixed: Cost(2), }
}

///|
/// How often `piece` goes into `width`. A moment is one piece.
fn ratio(width : @time.Rational, piece : @time.Rational) -> Double {
  if piece.is_positive() {
    width.to_double() / piece.to_double()
  } else {
    1.0
  }
}

///|
/// What a node is asked, whatever the time is: a window so many cycles wide. A width of 0
/// is a look at one moment.
priv struct Question {
  width : @time.Rational
  /// Whether the window is in one cycle. After a node cut it at the cycles, another one
  /// does not cut the same piece again. A change of rate can, even when it makes the
  /// window shorter than a cycle.
  is_in_one_cycle : Bool
  layers : @layout.LayerPath
  /// What applies to the notes, which is read for each that is made.
  route : @layout.Route
  depth : Int32
  time : TimeBounds
}

///|
/// The same one, asked of a child.
fn Question::through(self : Question) -> Question {
  { ..self, depth: self.depth + 1, }
}

///|
/// The part of it in one cycle, asked of a child, whose clock is `time`. `ScoreQuery`
/// goes two levels deeper to change the rate.
fn Question::cycle_by_cycle(self : Question, time : TimeBounds) -> Question {
  {
    ..self,
    width: self.piece(),
    is_in_one_cycle: true,
    depth: self.depth + 2,
    time,
  }
}

///|
fn Question::cycles(self : Question) -> Cost {
  if self.is_in_one_cycle {
    Cost(1)
  } else {
    count_cycles(self.width)
  }
}

///|
/// How wide the part in one cycle is at most.
fn Question::piece(self : Question) -> @time.Rational {
  if self.width > one_cycle {
    one_cycle
  } else {
    self.width
  }
}

///|
/// How wide it is on a clock that goes at another rate.
fn Question::width_at_rate(
  self : Question,
  num : Int64,
  den : Int64,
) -> @time.Rational raise CostError {
  self.width.mul_checked(@time.Rational(num, den)) catch {
    _ => raise MagnitudeLimit(None)
  }
}

///|
/// `cost` of the part in one cycle, for all of its cycles.
fn Question::for_each_cycle(
  self : Question,
  cost : ScoreCost[Amount],
) -> ScoreCost[Amount] {
  cost.pieces(self.cycles(), ratio(self.width, self.piece()))
}

///|
/// Measures what the patterns of one score cost, and gives up when that takes too long.
pub struct CostAnalyzer {
  image : @layout.ScoreImage
  budget : Int32
  mut remaining : Int32
}

///|
pub fn CostAnalyzer::CostAnalyzer(
  image : @layout.ScoreImage,
  budget~ : Int32,
) -> CostAnalyzer {
  { image, budget, remaining: budget, }
}

///|
pub fn CostAnalyzer::spent_budget(self : CostAnalyzer) -> Int32 {
  self.budget - self.remaining
}

///|
fn CostAnalyzer::enter_node(
  self : CostAnalyzer,
  depth : Int32,
) -> Unit raise CostError {
  guard self.remaining >= 1 else { raise BudgetExhausted(self.budget) }
  self.remaining -= 1
  guard depth <= @core.DEPTH_LIMIT else {
    raise NestingLimit(@core.DEPTH_LIMIT)
  }
}

///|
/// What it costs to ask the pattern at `root` for the notes of one member, in a window
/// that is `width` cycles wide.
pub fn CostAnalyzer::cost_of_pattern(
  self : CostAnalyzer,
  root~ : @layout.Node,
  route~ : @layout.Route,
  layers~ : @layout.LayerPath = @layout.every_layer,
  width~ : @time.Rational,
  time~ : TimeBounds,
) -> ScoreCost[Amount] raise CostError {
  self.cost_of_notes(root, {
    width,
    is_in_one_cycle: false,
    layers,
    route,
    depth: 1,
    time,
  })
}

///|
/// The same cases as in `ScoreQuery::find_notes`.
fn CostAnalyzer::cost_of_notes(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  self.enter_node(asked.depth)
  let image = self.image
  let below = match node.operation(image) {
    Silence => empty_cost
    Note | Chord | Voice | Trigger => self.cost_of_sounds(node, asked)
    Stack | Jux => self.cost_of_layers(node, asked)
    Sequence | Weighted | Euclid =>
      self.cost_of_steps(node, asked).and_each_note()
    Every => self.cost_of_branches(node, asked)
    Fast => self.cost_at_rate(node, asked).and_each_note()
    Shift =>
      self
      .cost_of_child(node, {
        ..asked.through(),
        is_in_one_cycle: false,
        time: asked.time.of_child(image, node, 0),
      })
      .and_each_note()
    Turns => self.cost_of_turns(node, asked).and_each_note()
    Rev | LoopCycle => {
      let in_cycle = asked.cycle_by_cycle(asked.time.of_child(image, node, 0))
      let cost = self.cost_of_child(node, in_cycle)
      asked.for_each_cycle(cost).and_each_note()
    }
    Iter => {
      // Unlike a mirrored piece, one that moved can be in two cycles.
      let in_cycle = {
        ..asked.cycle_by_cycle(asked.time.of_child(image, node, 0)),
        is_in_one_cycle: asked.width.is_zero(),
      }
      let cost = self.cost_of_child(node, in_cycle)
      asked.for_each_cycle(cost).and_each_note()
    }
    Scramble => self.cost_of_slots(node, asked).and_each_note()
    Ply => self.cost_of_copies(node, asked)
    Frame | Reference | Degrade =>
      self.cost_of_child(node, asked.through()).and_each_note()
    Instruments => self.cost_of_replacing(node, asked).and_each_note()
    Retrigger => self.cost_of_retriggered(node, asked)
    Control => self.cost_of_setting(node, asked)
    Number | Signal => abort("not a pattern of notes")
  }
  let visit = { ..empty_cost, node_visits: Amount::fixed(Cost(1)), }
  { ..(visit + below), depth: asked.depth.max(below.depth), }
}

///|
fn CostAnalyzer::cost_of_child(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  self.cost_of_notes(node.child(self.image, 0), asked)
}

///|
fn CostAnalyzer::cost_of_sounds(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] {
  let image = self.image
  let is_whole_chord = asked.layers.is_every_layer() &&
    node.operation(image) is Chord
  let tones = if is_whole_chord { node.tone_count(image) } else { 1 }
  let notes = {
    count: asked.cycles(),
    share: asked.width.to_double(),
    fixed: Cost(if asked.width.is_positive() { 2 } else { 1 }),
  }.times(Cost(tones))
  // Each reads what applies to it once.
  let reads = notes.times(Cost(@core.onset_reads_on_route(image, asked.route)))
  { ..empty_cost, notes, notes_made: notes, reads, }
}

///|
/// Of a `Stack` the layer that is asked, and all of them if none is.
fn CostAnalyzer::cost_of_layers(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  if node.operation(image) is Stack && !asked.layers.is_every_layer() {
    let layer = asked.layers.layer(image)
    return self.cost_of_notes(node.child(image, layer), {
      ..asked.through(),
      layers: asked.layers.below(),
      route: asked.route.branch(image, layer),
    })
  }
  let mut sum = empty_cost
  for i in 0..<node.child_count(image) {
    sum = sum +
      self.cost_of_notes(node.child(image, i), {
        ..asked.through(),
        layers: @layout.every_layer,
        route: asked.route.branch(image, i),
      })
  }
  sum
}

///|
fn CostAnalyzer::cost_of_steps(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  let total = node.step_ends(image).end(image, node.step_count(image) - 1)
  let span = asked.width_at_rate(total.to_int64(), 1L)
  let step = if span > one_cycle { one_cycle } else { span }
  let mut dearest = empty_cost
  let mut sum = empty_cost
  // A `Euclid` has one child for all of its steps.
  for i in 0..<node.child_count(image) {
    let time = asked.time.of_child(image, node, i)
    let cost = self.cost_of_notes(node.child(image, i), {
      width: step,
      is_in_one_cycle: true,
      layers: @layout.every_layer,
      route: asked.route.of_step_child(image, node, i),
      depth: asked.depth + 2,
      time: if asked.route.is_table() {
        time.ringing_on(image, node, i)
      } else {
        time
      },
    })
    dearest = dearest.max(cost)
    sum = sum + cost
  }
  let by_step = dearest.pieces(count_cycles(span), ratio(span, step))
  let cost = if node.operation(image) is Euclid {
    by_step
  } else {
    let by_cycle = sum.map(amount => amount.times(asked.cycles()))
    by_step.zip(by_cycle, Amount::min)
  }
  cost.and_steps(cycles_met(span))
}

///|
/// One child plays in each cycle.
fn CostAnalyzer::cost_of_turns(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  let mut dearest = empty_cost
  for i in 0..<node.child_count(image) {
    let cost = self.cost_of_notes(node.child(image, i), {
      ..asked.cycle_by_cycle(asked.time.of_child(image, node, i)),
      layers: @layout.every_layer,
      route: asked.route.branch(image, i),
    })
    dearest = dearest.max(cost)
  }
  asked.for_each_cycle(dearest)
}

///|
fn CostAnalyzer::cost_of_slots(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  let slots = node.scramble_slots(image).to_int64()
  let span = asked.width_at_rate(slots, 1L)
  let slot = @time.Rational(1L, slots)
  let width = if asked.piece() < slot { asked.piece() } else { slot }
  let cost = self.cost_of_child(node, {
    ..asked.cycle_by_cycle(asked.time.of_child(image, node, 0)),
    width,
  })
  cost
  .pieces(count_cycles(span), ratio(asked.width, width))
  .and_steps(cycles_met(span))
}

///|
fn CostAnalyzer::cost_of_branches(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  let cost_of_branch = i => {
    self.cost_of_notes(node.child(image, i), {
      ..asked.through(),
      width: asked.piece(),
      is_in_one_cycle: true,
      layers: @layout.every_layer,
      route: asked.route.branch(image, i),
    })
  }
  asked.for_each_cycle(cost_of_branch(0).max(cost_of_branch(1)))
}

///|
fn CostAnalyzer::cost_at_rate(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  let num = node.rate_num(image)
  let den = node.rate_den(image)
  let width = asked.width_at_rate(num, den)
  self.cost_of_child(node, {
    ..asked,
    width,
    is_in_one_cycle: asked.is_in_one_cycle && num == den,
    depth: asked.depth + 2,
    time: asked.time.of_child(image, node, 0),
  })
}

///|
fn CostAnalyzer::cost_of_copies(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  let copies = node.ply_copies(image)
  let cost = self.cost_of_child(node, {
    ..asked.through(),
    time: asked.time.of_child(image, node, 0),
  })
  let notes = cost.notes.split(copies)
  // Halving the copies down to none, for each end of what is kept.
  let mut tests = 0
  for left = copies; left > 0; left = left >> 1 {
    tests += 2
  }
  let added = (cost.notes.count * Cost(copies - 1)).min(notes.count)
  {
    ..cost,
    notes,
    reads: cost.reads.split(copies),
    note_visits: cost.note_visits + cost.notes.times(Cost(tests)) + notes,
    notes_made: cost.notes_made + { ..notes, count: added, },
  }
}

///|
/// `cost`, and that of looking at `child` once for each of its notes. With it the number
/// of notes that are there at one moment.
fn CostAnalyzer::with_lookups(
  self : CostAnalyzer,
  cost : ScoreCost[Amount],
  child : @layout.Node,
  asked : Question,
) -> (ScoreCost[Amount], Cost) raise CostError {
  let lookup = self.cost_of_notes(child, {
    ..asked.through(),
    width: moment,
    is_in_one_cycle: true,
    layers: @layout.every_layer,
  })
  let for_each_note = lookup.map(amount => cost.notes.times(amount.count))
  ({ ..(cost + for_each_note), notes: cost.notes, }, lookup.notes.count)
}

///|
fn CostAnalyzer::cost_of_replacing(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let notes = self.cost_of_child(node, asked.through())
  let without_route = { ..asked, route: @layout.no_route, }
  self.with_lookups(notes, node.child(self.image, 1), without_route).0
}

///|
fn CostAnalyzer::cost_of_retriggered(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  let steps = self.cost_of_notes(node.child(image, 1), {
    ..asked.through(),
    layers: @layout.every_layer,
    route: @layout.no_route,
  })
  let (cost, body) = self.with_lookups(steps, node.child(image, 0), asked)
  let notes = steps.notes.times(body)
  {
    ..cost,
    notes,
    note_visits: cost.note_visits + steps.notes + notes.times(Cost(2)),
  }
}

///|
/// The notes read it on their route, so that its provider is measured before them.
fn CostAnalyzer::cost_of_setting(
  self : CostAnalyzer,
  node : @layout.Node,
  asked : Question,
) -> ScoreCost[Amount] raise CostError {
  let image = self.image
  // Every use of a provider costs the same to read. The proof that its times fit, unlike
  // the cost, depends on where it is.
  if node.has_provider(image) {
    let reads = self.cost_of_value(node.provider(image), 1, asked.time)
    node.set_provider_reads(image, reads.admitted(self.budget))
  }
  self.cost_of_child(node, asked.through())
}

///|
/// How many reads a value costs that `node` gives.
fn CostAnalyzer::cost_of_value(
  self : CostAnalyzer,
  node : @layout.Node,
  depth : Int32,
  time : TimeBounds,
) -> Cost raise CostError {
  self.enter_node(depth)
  let image = self.image
  let operation = node.operation(image)
  if operation is Signal {
    ignore(time.of_child(image, node, 0))
  }
  let mut children = Cost(0)
  for i in 0..<node.child_count(image) {
    let child = self.cost_of_value(
      node.child(image, i),
      depth + 1,
      time.of_child(image, node, i),
    )
    // The last layer with a value counts, so that all may be read. Else one child is.
    children = if operation is Stack {
      children + child
    } else {
      children.max(child)
    }
  }
  // A step is found by halving.
  let mut comparisons = 0
  if operation is (Sequence | Weighted | Turns | Euclid) {
    for left = node.step_count(image) - 1; left > 0; left = left >> 1 {
      comparisons += 1
    }
  }
  Cost(1 + comparisons) + children
}
