///|
/// What one query of a document's lowered pattern may cost (ADR-0039): an
/// upper bound on the query calls and returned events it counts, the events
/// it returns, how deep its calls nest, and how large its exact times grow.
/// The bound holds for `pat()` and both per-entry playback paths.
#derive(Debug)
pub struct QueryCost {
  /// Events one query returns.
  events : Double
  /// Query calls, the events each call returns, and each step of a merge's
  /// fold.
  work : Double
  /// Query calls nested inside one another.
  depth : Int32
  /// How many times larger than the query's own exact times the times it
  /// computes may grow.
  magnitude : Double
}

///|
/// An upper bound on one query `w` cycles wide, in a pattern's own cycles:
/// `q·w² + d·w + r`, where `r` depends on how the query lies on those
/// cycles. Each case holds for every query of its shape; `anywhere` holds for
/// all of them. Event bounds are linear; only a merge's fold makes work
/// quadratic.
priv struct WidthBound {
  q : Double
  d : Double
  /// Exactly one cycle, `[c, c + 1)`.
  cycle : Double
  /// Begins on a cycle boundary.
  from_start : Double
  /// Ends on a cycle boundary.
  to_end : Double
  /// Inside one cycle, narrower than it.
  inside : Double
  anywhere : Double
}

///|
fn WidthBound::constant(r : Double) -> WidthBound {
  {
    q: 0.0,
    d: 0.0,
    cycle: r,
    from_start: r,
    to_end: r,
    inside: r,
    anywhere: r,
  }
}

///|
fn WidthBound::plus(self : WidthBound, other : WidthBound) -> WidthBound {
  {
    q: self.q + other.q,
    d: self.d + other.d,
    cycle: self.cycle + other.cycle,
    from_start: self.from_start + other.from_start,
    to_end: self.to_end + other.to_end,
    inside: self.inside + other.inside,
    anywhere: self.anywhere + other.anywhere,
  }
}

///|
fn WidthBound::max_of(self : WidthBound, other : WidthBound) -> WidthBound {
  {
    q: self.q.max(other.q),
    d: self.d.max(other.d),
    cycle: self.cycle.max(other.cycle),
    from_start: self.from_start.max(other.from_start),
    to_end: self.to_end.max(other.to_end),
    inside: self.inside.max(other.inside),
    anywhere: self.anywhere.max(other.anywhere),
  }
}

///|
fn WidthBound::times(self : WidthBound, k : Double) -> WidthBound {
  {
    q: self.q * k,
    d: self.d * k,
    cycle: self.cycle * k,
    from_start: self.from_start * k,
    to_end: self.to_end * k,
    inside: self.inside * k,
    anywhere: self.anywhere * k,
  }
}

///|
/// The bound for a query whose position is unknown.
fn WidthBound::placed_anywhere(self : WidthBound) -> WidthBound {
  { ..WidthBound::constant(self.anywhere), q: self.q, d: self.d, }
}

///|
/// A fold of every event of one linear bound over every event of another,
/// both from the same query.
fn WidthBound::fold(self : WidthBound, over : WidthBound) -> WidthBound {
  let largest = (b : WidthBound) => {
    b.cycle.max(b.from_start).max(b.to_end).max(b.inside).max(b.anywhere)
  }
  {
    q: self.d * over.d,
    d: self.d * largest(over) + over.d * largest(self),
    cycle: self.cycle * over.cycle,
    from_start: self.from_start * over.from_start,
    to_end: self.to_end * over.to_end,
    inside: self.inside * over.inside,
    anywhere: self.anywhere * over.anywhere,
  }
}

///|
/// The bound for the child of a map `t -> scale·t + offset`.
fn WidthBound::mapped(
  self : WidthBound,
  scale : @time.Rational,
  offset : @time.Rational,
) -> WidthBound {
  let s = scale.to_double()
  let q = self.q * s * s
  let d = self.d * s
  let any = { ..WidthBound::constant(self.anywhere), q, d, }
  // Only a whole offset keeps cycle boundaries where the scale puts them.
  if offset.denominator != 1L {
    any
  } else if scale.denominator == 1L {
    // Outer boundaries land on child boundaries.
    {
      ..any,
      cycle: self.from_start.min(self.to_end),
      from_start: self.from_start,
      to_end: self.to_end,
    }
  } else if scale.numerator == 1L {
    // One outer cycle lies inside one child cycle.
    { ..any, cycle: self.inside, inside: self.inside, }
  } else {
    any
  }
}

///|
/// The bound for a map that cuts each query into pieces, each inside one
/// cycle of its child: `children` holds each child's bound and how many of
/// its cycles one outer cycle shows. With `per_cycle` the cuts are outer
/// cycle boundaries; with `mirror` each piece is reversed in its cycle.
fn WidthBound::pieces(
  children : Array[(WidthBound, Double)],
  per_cycle~ : Bool,
  mirror~ : Bool,
) -> WidthBound {
  let mut d = 0.0
  // The piece that begins on a child boundary, the one that ends on one,
  // and a lone piece.
  let mut last = 0.0
  let mut first = 0.0
  let mut single = 0.0
  for child in children {
    let (bound, scale) = child
    // Pieces at most one child cycle wide, x of them, cost at most
    // (q + d)·x plus each one's own r; whole ones count `cycle`.
    d = d.max(scale * (bound.q + bound.d + bound.cycle))
    last = last.max(bound.from_start.min(bound.inside).max(bound.cycle))
    first = first.max(bound.to_end.min(bound.inside).max(bound.cycle))
    single = single.max(bound.inside.max(bound.cycle))
  }
  let (from_start, to_end) = if mirror { (first, last) } else { (last, first) }
  let anywhere = single.max(first + last)
  {
    q: 0.0,
    d,
    cycle: 0.0,
    from_start,
    to_end,
    inside: if per_cycle {
      single
    } else {
      anywhere
    },
    anywhere,
  }
}

///|

///|
/// A `n`-slot scramble queries `n` pieces of width at most `1/n` per cycle.
fn WidthBound::scrambled(self : WidthBound, n : Double) -> WidthBound {
  let piece = self.inside.max(self.cycle)
  let slot = (self.q / (n * n) + self.d / n + piece).min(
    self.q + self.d + piece,
  )
  {
    q: 0.0,
    d: n * slot,
    cycle: 0.0,
    from_start: piece,
    to_end: piece,
    inside: 2.0 * piece,
    anywhere: 2.0 * piece,
  }
}

///|
fn WidthBound::at(
  self : WidthBound,
  width : Double,
  from_cycle_start : Bool,
) -> Double {
  let r = if from_cycle_start { self.from_start } else { self.anywhere }
  self.q * width * width + self.d * width + r
}

///|
/// The cost of one query of a lowered node, in its own cycles.
#internal(score_compilation)
pub struct NodeCost {
  priv events : WidthBound
  priv work : WidthBound
  priv depth : Int32
  priv magnitude : Double
  priv has_buses : Bool
}

///|
/// `Pat::silence`: its call, and no event.
#internal(score_compilation)
pub fn NodeCost::silent() -> NodeCost {
  {
    events: WidthBound::constant(0.0),
    work: WidthBound::constant(1.0),
    depth: 1,
    magnitude: 1.0,
    has_buses: false,
  }
}

///|
/// `Pat::pure`: one event per cycle it touches.
#internal(score_compilation)
pub fn NodeCost::pure() -> NodeCost {
  let events = {
    q: 0.0,
    d: 1.0,
    cycle: 0.0,
    from_start: 1.0,
    to_end: 1.0,
    inside: 1.0,
    anywhere: 2.0,
  }
  {
    events,
    work: events.plus(WidthBound::constant(1.0)),
    depth: 1,
    magnitude: 1.0,
    has_buses: false,
  }
}

///|
/// One `Pat::ply(count)` layer: subdivides each returned event into up to
/// `count` equal rational subspans, multiplying events and exact-time
/// denominators by `count`.
#internal(score_compilation)
pub fn NodeCost::plied(self : NodeCost, count : PlyCount) -> NodeCost {
  let n = count.value.to_double()
  let events = self.events.times(n)
  {
    events,
    work: self.work.plus(events).plus(WidthBound::constant(1.0)),
    depth: self.depth + 1,
    magnitude: self.magnitude * n,
    has_buses: self.has_buses,
  }
}

///|
/// `count` more query layers, each returning every event it receives.
#internal(score_compilation)
pub fn NodeCost::layers(self : NodeCost, count : Int32) -> NodeCost {
  let n = count.to_double()
  {
    ..self,
    work: self.work.plus(self.events.times(n)).plus(WidthBound::constant(n)),
    depth: self.depth + count,
  }
}

///|
/// Apply one extra bus-renumbering layer when `shift` holds.
#internal(score_compilation)
pub fn NodeCost::shifted_if(self : NodeCost, shift : Bool) -> NodeCost {
  if shift {
    self.layers(1)
  } else {
    self
  }
}

///|
/// Pointwise upper bound of two alternative branches (e.g. `Every`).
#internal(score_compilation)
pub fn NodeCost::max_of(self : NodeCost, other : NodeCost) -> NodeCost {
  {
    events: self.events.max_of(other.events),
    work: self.work.max_of(other.work),
    depth: self.depth.max(other.depth),
    magnitude: self.magnitude.max(other.magnitude),
    has_buses: self.has_buses || other.has_buses,
  }
}

///|
/// Combine two stacked members queried over the same arc.
pub impl Add for NodeCost with fn add(self, other) {
  {
    events: self.events.plus(other.events),
    work: self.work.plus(other.work),
    depth: self.depth.max(other.depth),
    magnitude: self.magnitude.max(other.magnitude),
    has_buses: self.has_buses || other.has_buses,
  }
}

///|
/// Members queried over the same arc, their events concatenated.
#internal(score_compilation)
pub fn NodeCost::stacked(members : Array[NodeCost]) -> NodeCost {
  for
    part in members
    acc = NodeCost::{
      events: WidthBound::constant(0.0),
      work: WidthBound::constant(0.0),
      depth: 0,
      magnitude: 1.0,
      has_buses: false,
    } {
    continue acc + part
  } nobreak {
    acc
  }
}

///|
/// One layer that queries `provider` over the same arc and folds its events
/// into each of this node's (`merge_control_kernel`).
#internal(score_compilation)
pub fn NodeCost::merged_with(self : NodeCost, provider : NodeCost) -> NodeCost {
  {
    events: self.events,
    work: self.work
    .plus(provider.work)
    .plus(self.events.fold(provider.events))
    .plus(self.events)
    .plus(WidthBound::constant(1.0)),
    depth: self.depth.max(provider.depth) + 1,
    magnitude: self.magnitude.max(provider.magnitude),
    has_buses: self.has_buses || provider.has_buses,
  }
}

///|
/// The cost of evaluating a control-provider document compiled as a `BusSignal`
/// at a single rational point (`BusSignal::eval`).
#internal(score_compilation)
pub struct SignalCost {
  priv work : Double
  priv depth : Int32
  priv magnitude : Double
}

///|
#internal(score_compilation)
pub fn SignalCost::leaf() -> SignalCost {
  { work: 1.0, depth: 1, magnitude: 1.0, }
}

///|
fn SignalCost::mapped(self : SignalCost, map : TimeMap) -> SignalCost {
  {
    work: self.work + 1.0,
    depth: self.depth + 1,
    magnitude: self.magnitude * map.signal_magnitude_growth(),
  }
}

///|
fn SignalCost::slots(children : Array[SignalCost], map : TimeMap) -> SignalCost {
  let mut work = 0.0
  let mut depth = 0
  let mut magnitude = 1.0
  for part in children {
    work = work.max(part.work)
    depth = depth.max(part.depth)
    magnitude = magnitude.max(part.magnitude)
  }
  {
    work: work + 1.0,
    depth: depth + 1,
    magnitude: magnitude * map.signal_magnitude_growth(),
  }
}

///|
/// One layer that binds `provider` as a bus, evaluated at each event's onset
/// (`bind_control_kernel` and `project_controls`). The provider's signal is
/// evaluated at a single point per event, on times `self` computed.
#internal(score_compilation)
pub fn NodeCost::merged_control(
  self : NodeCost,
  provider : SignalCost,
) -> NodeCost {
  let base = self.layers(1)
  let point = provider.work
  {
    events: base.events,
    work: base.work
    .plus(self.events.times(point))
    .plus(WidthBound::constant(point)),
    depth: self.depth.max(provider.depth) + 1,
    magnitude: self.magnitude * provider.magnitude,
    has_buses: true,
  }
}

///|
/// `merged_with`, where each fragment that starts after its onset also
/// queries `provider` from the onset, over at most the query's width
/// (`merge_at_onset_kernel`). Those fragments are the events that hold
/// across the query's start. A requery starts at a time this node computed,
/// which the provider's maps grow again.
#internal(score_compilation)
pub fn NodeCost::merged_at_onset(
  self : NodeCost,
  provider : NodeCost,
) -> NodeCost {
  let merged = self.merged_with(provider)
  let requery = provider.work.plus(provider.events).placed_anywhere()
  {
    ..merged,
    work: merged.work.plus(requery.times(self.events.anywhere)),
    magnitude: self.magnitude * provider.magnitude,
    has_buses: self.has_buses,
  }
}

///|
/// Right-structure control merge (`retrigger_with_controls_kernel`): `structure`
/// drives events, querying `self` at each onset and emitting up to
/// `self.events.anywhere` simultaneous source events per structure event.
#internal(score_compilation)
pub fn NodeCost::retriggered_by(
  self : NodeCost,
  structure : NodeCost,
) -> NodeCost {
  let merged = structure.merged_at_onset(self)
  let events = structure.events.times(self.events.anywhere)
  {
    events,
    work: merged.work.plus(events),
    depth: merged.depth,
    magnitude: merged.magnitude,
    has_buses: self.has_buses,
  }
}

///|
/// The same node in every cycle: `bound` for the pieces, which are cut at
/// cycle boundaries (`every`).
#internal(score_compilation)
pub fn NodeCost::per_cycle(self : NodeCost) -> NodeCost {
  {
    ..self,
    events: WidthBound::pieces(
      [(self.events, 1.0)],
      per_cycle=true,
      mirror=false,
    ),
    work: WidthBound::pieces([(self.work, 1.0)], per_cycle=true, mirror=false),
  }
}

///|
/// What one query `width` cycles wide of this document's lowered pattern may
/// cost; with `from_cycle_start`, a query that begins on a cycle boundary.
pub fn[A] PatternDoc::query_cost(
  self : PatternDoc[A],
  width : Double,
  from_cycle_start~ : Bool = false,
) -> QueryCost {
  // `pat()` projects controls in one more layer.
  let cost = self.root_cost().layers(1)
  {
    events: cost.events.at(width, from_cycle_start),
    work: cost.work.at(width, from_cycle_start),
    depth: cost.depth,
    magnitude: cost.magnitude,
  }
}

///|
/// Which query-cost dimension to attribute to a sub-document.
#derive(Eq, Debug)
pub(all) enum QueryCostMetric {
  Events
  Work
  Depth
  Magnitude
}

///|
/// The dominant contributor to one `QueryCost` dimension of a `PatternDoc`:
/// either a referenced definition (by its reference node ID and optional display
/// `label`) or a 1-based member index within an attributable `Stack`, with that
/// stack as its document names it.
#derive(Eq, Hash, Debug)
pub(all) enum CostCulprit[S] {
  Reference(@identity.PatternNodeId, label~ : String?)
  StackBranch(S, Int32)
}

///|
#internal(score_compilation)
pub fn NodeCost::metric_value(
  self : NodeCost,
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start : Bool,
) -> Double {
  match metric {
    Events => self.events.at(width, from_cycle_start)
    Work => self.work.at(width, from_cycle_start)
    Depth => self.depth.to_double()
    Magnitude => self.magnitude
  }
}

///|
pub impl BitOr for NodeCost with fn lor(self, other) {
  self.max_of(other)
}

///|
#internal(score_compilation)
pub fn NodeCost::has_buses(self : NodeCost) -> Bool {
  self.has_buses
}

///|
#internal(score_compilation)
pub fn NodeCost::continuous() -> NodeCost {
  {
    events: WidthBound::constant(1.0),
    work: WidthBound::constant(2.0),
    depth: 1,
    magnitude: 1.0,
    has_buses: false,
  }.layers(1)
}

///|
#internal(score_compilation)
pub fn NodeCost::scaled(self : NodeCost, scale : TimeScale) -> NodeCost {
  TimeMap::scaled(scale).cost([self]).layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::slowed(self : NodeCost, scale : TimeScale) -> NodeCost {
  TimeMap::scaled(scale.inverse()).cost([self]).layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::mirrored(self : NodeCost) -> NodeCost {
  MirrorCycles.cost([self]).layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::rotated(
  self : NodeCost,
  cycles : @time.CycleCount,
) -> NodeCost {
  match TimeMap::rotate(cycles) {
    Some(map) => map.cost([self]).layers(2)
    None => self
  }
}

///|
#internal(score_compilation)
pub fn NodeCost::shifted(self : NodeCost, delta : @time.Rational) -> NodeCost {
  if delta.is_zero() {
    self
  } else {
    TimeMap::shifted(delta).cost([self]).layers(2)
  }
}

///|
#internal(score_compilation)
pub fn NodeCost::looped(self : NodeCost, span : @time.CycleLoop) -> NodeCost {
  TimeMap::LoopCycles(span).cost([self]).layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::scrambled(self : NodeCost, scramble : Scramble) -> NodeCost {
  TimeMap::ScrambleSlots(scramble).cost([self]).layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::euclid(self : NodeCost, rhythm : @rhythm.Rhythm) -> NodeCost {
  if rhythm.is_silent() {
    NodeCost::silent()
  } else {
    TimeMap::sequence(rhythm.steps())
    .cost(
      Array::makei(rhythm.steps(), i => {
        if rhythm[i] {
          self
        } else {
          NodeCost::silent()
        }
      }),
    )
    .layers(2)
  }
}

///|
#internal(score_compilation)
pub fn NodeCost::sequenced(children : Array[NodeCost]) -> NodeCost {
  TimeMap::sequence(children.length())
  .cost(shift_sibling_costs(children))
  .layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::weighted(
  children : Array[NodeCost],
  weights : Array[Int32],
) -> NodeCost {
  TimeMap::weighted(weights).cost(shift_sibling_costs(children)).layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::slot_of_sequence(
  count : Int32,
  index : Int32,
  child : NodeCost,
) -> NodeCost {
  TimeMap::sequence(count).slot_cost(index, child).layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::slot_of_weighted(
  weights : Array[Int32],
  index : Int32,
  child : NodeCost,
) -> NodeCost {
  TimeMap::weighted(weights).slot_cost(index, child).layers(2)
}

///|
#internal(score_compilation)
pub fn NodeCost::to_query_cost(
  self : NodeCost,
  width : Double,
  from_cycle_start~ : Bool = false,
) -> QueryCost {
  // Match `PatternDoc::query_cost`, which wraps `root_cost()` in `.layers(1)`.
  let cost = self.layers(1)
  {
    events: cost.events.at(width, from_cycle_start),
    work: cost.work.at(width, from_cycle_start),
    depth: cost.depth,
    magnitude: cost.magnitude,
  }
}

///|
#internal(score_compilation)
pub fn SignalCost::scaled(self : SignalCost, scale : TimeScale) -> SignalCost {
  self.mapped(TimeTransform::Fast(scale).time_map())
}

///|
#internal(score_compilation)
pub fn SignalCost::slowed(self : SignalCost, scale : TimeScale) -> SignalCost {
  self.mapped(TimeTransform::Slow(scale).time_map())
}

///|
#internal(score_compilation)
pub fn SignalCost::mirrored(self : SignalCost) -> SignalCost {
  self.mapped(MirrorCycles)
}

///|
#internal(score_compilation)
pub fn SignalCost::rotated(
  self : SignalCost,
  cycles : @time.CycleCount,
) -> SignalCost {
  match TimeMap::rotate(cycles) {
    Some(map) => self.mapped(map)
    None => self
  }
}

///|
#internal(score_compilation)
pub fn SignalCost::shifted(
  self : SignalCost,
  delta : @time.Rational,
) -> SignalCost {
  if delta.is_zero() {
    self
  } else {
    self.mapped(TimeMap::shifted(delta))
  }
}

///|
#internal(score_compilation)
pub fn SignalCost::looped(
  self : SignalCost,
  span : @time.CycleLoop,
) -> SignalCost {
  self.mapped(LoopCycles(span))
}

///|
#internal(score_compilation)
pub fn SignalCost::scrambled(
  self : SignalCost,
  scramble : Scramble,
) -> SignalCost {
  self.mapped(ScrambleSlots(scramble))
}

///|
#internal(score_compilation)
pub fn SignalCost::euclid(
  self : SignalCost,
  rhythm : @rhythm.Rhythm,
) -> SignalCost {
  if rhythm.is_silent() {
    SignalCost::leaf()
  } else {
    self.mapped(TimeMap::sequence(rhythm.steps()))
  }
}

///|
#internal(score_compilation)
pub fn SignalCost::every(self : SignalCost, other : SignalCost) -> SignalCost {
  {
    work: self.work.max(other.work) + 1.0,
    depth: self.depth.max(other.depth) + 1,
    magnitude: self.magnitude.max(other.magnitude),
  }
}

///|
#internal(score_compilation)
pub fn SignalCost::sequenced(children : Array[SignalCost]) -> SignalCost {
  SignalCost::slots(children, TimeMap::sequence(children.length()))
}

///|
#internal(score_compilation)
pub fn SignalCost::weighted(
  children : Array[SignalCost],
  weights : Array[Int32],
) -> SignalCost {
  SignalCost::slots(children, TimeMap::weighted(weights))
}

///|
#internal(score_compilation)
pub fn SignalCost::stacked(children : Array[SignalCost]) -> SignalCost {
  let mut work = 1.0
  let mut depth = 0
  let mut magnitude = 1.0
  for part in children {
    work += part.work
    depth = depth.max(part.depth)
    magnitude = magnitude.max(part.magnitude)
  }
  { work, depth: depth + 1, magnitude, }
}

///|
/// A child after siblings with buses renumbers its bindings in one more layer
/// (`concat_child_buses` / `CompiledPattern::shift_buses`), only when both an
/// earlier sibling and the child itself carry buses.
#internal(score_compilation)
pub fn shift_sibling_costs(costs : Array[NodeCost]) -> Array[NodeCost] {
  let mut earlier_buses = false
  costs.map(cost => {
    let shifted = cost.shifted_if(earlier_buses && cost.has_buses)
    if cost.has_buses {
      earlier_buses = true
    }
    shifted
  })
}

///|
#internal(score_compilation)
pub fn every_branch_costs(
  base : NodeCost,
  raw_changed : NodeCost,
) -> (Bool, NodeCost, NodeCost) {
  let shift_changed = base.has_buses && raw_changed.has_buses
  (
    shift_changed,
    base.layers(1),
    raw_changed.shifted_if(shift_changed).layers(2),
  )
}

///|
#internal(score_compilation)
pub fn jux_branch_costs(
  base : NodeCost,
  raw_changed : NodeCost,
) -> (Bool, NodeCost, NodeCost) {
  let pan = NodeCost::pure()
  let shift_changed = base.has_buses && raw_changed.has_buses
  (
    shift_changed,
    base.merged_with(pan),
    raw_changed.shifted_if(shift_changed).merged_with(pan),
  )
}

///|
#internal(score_compilation)
pub struct CostShares[S] {
  priv entries : ReadOnlyArray[(CostCulprit[S], NodeCost)]
}

///|
#internal(score_compilation)
pub fn[S] CostShares::empty() -> CostShares[S] {
  { entries: [], }
}

///|
#internal(score_compilation)
pub fn[S] CostShares::single(
  culprit : CostCulprit[S],
  cost : NodeCost,
) -> CostShares[S] {
  { entries: [(culprit, cost)], }
}

///|
#internal(score_compilation)
pub fn[S] CostShares::is_empty(self : CostShares[S]) -> Bool {
  self.entries.is_empty()
}

///|
#internal(score_compilation)
pub fn[S] CostShares::entries(
  self : CostShares[S],
) -> ReadOnlyArray[(CostCulprit[S], NodeCost)] {
  self.entries
}

///|
#internal(score_compilation)
pub fn[S] CostShares::map_costs(
  self : CostShares[S],
  f : (NodeCost) -> NodeCost,
) -> CostShares[S] {
  {
    entries: ReadOnlyArray::from_array(
      [
        for (culprit, cost) in self.entries => (culprit, f(cost))
      ],
    ),
  }
}

///|
#internal(score_compilation)
pub fn[S] CostShares::layers(
  self : CostShares[S],
  count : Int32,
) -> CostShares[S] {
  self.map_costs(c => c.layers(count))
}

///|
#internal(score_compilation)
pub fn[S] CostShares::has_named_reference(self : CostShares[S]) -> Bool {
  self.entries.iter().any(item => item.0 is Reference(_, ..))
}

///|
#internal(score_compilation)
pub fn[S : Eq + Hash] CostShares::merge(
  entries : Array[(CostCulprit[S], NodeCost)],
) -> CostShares[S] {
  let merged : Map[CostCulprit[S], NodeCost] = Map([])
  for (culprit, cost) in entries {
    merged.update(culprit, prev => {
      match prev {
        Some(existing) => Some(existing + cost)
        None => Some(cost)
      }
    })
  }
  {
    entries: ReadOnlyArray::from_array(
      [
        for culprit, cost in merged => (culprit, cost)
      ],
    ),
  }
}

///|
#internal(score_compilation)
pub fn[S : Eq + Hash] CostShares::max_of(
  self : CostShares[S],
  other : CostShares[S],
) -> CostShares[S] {
  let merged : Map[CostCulprit[S], NodeCost] = Map([])
  for (culprit, cost) in self.entries {
    merged[culprit] = cost
  }
  for (culprit, cost) in other.entries {
    merged.update(culprit, prev => {
      match prev {
        Some(existing) => Some(existing | cost)
        None => Some(cost)
      }
    })
  }
  {
    entries: ReadOnlyArray::from_array(
      [
        for culprit, cost in merged => (culprit, cost)
      ],
    ),
  }
}

///|
/// Reattribute anonymous `StackBranch` shares to `parent` while preserving
/// named `Reference` shares, so sibling stacks never collide on branch indices.
#internal(score_compilation)
pub fn[S : Eq + Hash] CostShares::reattribute_anonymous(
  self : CostShares[S],
  parent : CostCulprit[S],
) -> CostShares[S] {
  let entries : Array[(CostCulprit[S], NodeCost)] = [
    for (culprit, cost) in self.entries => {
      match culprit {
        Reference(_, ..) => (culprit, cost)
        StackBranch(_, _) => (parent, cost)
      }
    }
  ]
  CostShares::merge(entries)
}

///|
#internal(score_compilation)
pub fn[S] CostShares::evaluate(
  self : CostShares[S],
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start : Bool,
) -> ReadOnlyArray[(CostCulprit[S], Double)] {
  let out : Array[(CostCulprit[S], Double)] = []
  for (culprit, cost) in self.entries {
    // Match `PatternDoc::query_cost`, which wraps `root_cost()` in `.layers(1)`.
    let value = cost.layers(1).metric_value(metric, width, from_cycle_start)
    if value > 0.0 {
      out.push((culprit, value))
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
#internal(score_compilation)
pub fn heaviest_index(len : Int32, score_at : (Int32) -> Double?) -> Int32? {
  for i in 0..<len; best = (None : (Int32, Double)?) {
    guard score_at(i) is Some(score) else { continue best }
    match best {
      Some((_, best_score)) if score <= best_score => continue best
      _ => continue Some((i, score))
    }
  } nobreak {
    best.map(pair => pair.0)
  }
}

///|
#internal(score_compilation)
pub fn SignalCost::layer(self : SignalCost) -> SignalCost {
  { ..self, work: self.work + 1.0, depth: self.depth + 1, }
}
