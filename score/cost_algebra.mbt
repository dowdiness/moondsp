///|
/// Pure algebraic upper bounds on pattern query cost:
/// - `WidthBound`: quadratic/linear width bound `q·w² + d·w + r` with `+` (sum)
///   and `|` (pointwise max).
/// - `TimeGeom`: time-map geometry transforms shared by `NodeCost` and
///   `SignalCost`, with zero coupling to `@pattern.TimeMap` internals.
/// - `NodeCost` / `SignalCost`: private package-internal algebra.
/// - `QueryCost` / `QueryCostMetric`: `#internal(score_compilation)` outputs
///   consumed by playback admission and onset-budget checks.

///|
/// What one query of a score's pattern may cost: an upper bound on
/// the query calls and returned events it counts, the events it returns, how
/// deep its calls nest, and how large its exact times grow.
#internal(score_compilation)
#derive(Debug)
pub struct QueryCost {
  /// Events one query returns.
  events : Double
  /// Those of them that do not grow with its width.
  fixed_events : Double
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
pub fn QueryCost::metric(self : QueryCost, metric : QueryCostMetric) -> Double {
  match metric {
    Events => self.events
    Work => self.work
    Depth => self.depth.to_double()
    Magnitude => self.magnitude
  }
}

///|
/// Which query-cost dimension to attribute to a sub-document.
#internal(score_compilation)
#derive(Eq, Debug)
pub(all) enum QueryCostMetric {
  Events
  Work
  Depth
  Magnitude
}

///|
/// An upper bound on one query `w` cycles wide, in a pattern's own cycles:
/// `q·w² + d·w + r`, where `r` depends on how the query lies on those
/// cycles. Each case holds for every query of its shape; `anywhere` holds for
/// all of them. Event bounds are linear; only a merge's fold makes work
/// quadratic.
#valtype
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
impl Add for WidthBound with fn add(self, other) {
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
impl BitOr for WidthBound with fn lor(self, other) {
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
/// An `n`-slot scramble queries `n` pieces of width at most `1/n` per cycle.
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
/// Time-map geometry used purely by cost derivation (both `NodeCost` and
/// `SignalCost`), keeping `@pattern.TimeMap` free of cost logic.
priv enum TimeGeom {
  Affine(scale~ : @time.Rational, origin~ : @time.Rational)
  MirrorCycles
  LoopCycles(span~ : @time.CycleLoop)
  RotateCycles(count~ : Int32)
  ScrambleSlots(slots~ : Int32)
  UniformSlots(count~ : Int32)
  WeightedSlots(weights~ : Array[Int32])
  /// Each child plays in some whole cycles of each `lap`.
  WholeTurns(lap~ : @time.CycleCount)
}

///|
fn TimeGeom::for_scale(scale : @pattern.TimeScale) -> TimeGeom {
  TimeGeom::Affine(scale=scale.factor, origin=@time.Rational::zero())
}

///|
/// Map a unary time-transform `PatternStructure` variant to its `TimeGeom`,
/// returning `None` for identity transforms (`Shift(0)`, `Iter(1)`).
fn[A] unary_time_geom(structure : PatternStructure[A]) -> TimeGeom? {
  match structure {
    Reverse(_) => Some(MirrorCycles)
    Fast(_, scale) => Some(TimeGeom::for_scale(scale))
    Slow(_, scale) => Some(TimeGeom::for_scale(scale.inverse()))
    Shift(_, delta) =>
      if delta.is_zero() {
        None
      } else {
        Some(TimeGeom::Affine(scale=@time.Rational::from_int(1), origin=delta))
      }
    Iter(_, cycles) =>
      if cycles.count <= 1 {
        None
      } else {
        Some(RotateCycles(count=cycles.count))
      }
    LoopCycle(_, span) => Some(LoopCycles(span~))
    Scramble(_, scramble) => Some(ScrambleSlots(slots=scramble.slots))
    _ => None
  }
}

///|
/// Upper bound on exact rational time magnitudes produced inside a subtree.
/// For any incoming query time `n / d` (`|n| <= own`, `d <= own`), every
/// internal query `n_k / d_k` satisfies `d_k <= den * d` and
/// `|n_k| <= max(num * |n|, abs * d)`.
/// Separating numerator scaling (`num`), denominator scaling (`den`), and
/// loop-reset absolute ceilings (`abs`) keeps `loopCycle` sound without
/// compounding nested loops or multiplying `slow(k)` denominators into
/// loop endpoints.
///
/// Shifts that follow each other need only a grid on which all of them fit, not one that
/// gets finer with each. All three bounds are for times on a grid of `shifts` more parts:
/// another shift makes them as many times larger as it makes that grid finer.
#valtype
priv struct TimeMagnitude {
  num : Double
  den : Double
  abs : Double
  shifts : Int64
}

///|
fn TimeMagnitude::unit() -> TimeMagnitude {
  { num: 1.0, den: 1.0, abs: 0.0, shifts: 1L, }
}

///|
fn TimeMagnitude::max(
  self : TimeMagnitude,
  other : TimeMagnitude,
) -> TimeMagnitude {
  if self.covers(other) {
    self
  } else if other.covers(self) {
    other
  } else {
    {
      num: self.num.max(other.num),
      den: self.den.max(other.den),
      abs: self.abs.max(other.abs),
      shifts: @clock_grid.gcd(self.shifts, other.shifts),
    }
  }
}

///|
/// Whether its bounds also hold for `other`, whatever shifts are added to both.
fn TimeMagnitude::covers(self : TimeMagnitude, other : TimeMagnitude) -> Bool {
  let finer = self.shifts / other.shifts
  let k = finer.to_double()
  finer * other.shifts == self.shifts &&
  other.num * k <= self.num &&
  other.den * k <= self.den &&
  other.abs * k <= self.abs
}

///|
/// Those of times that are `offset` earlier before the child sees them.
fn TimeMagnitude::shifted(
  self : TimeMagnitude,
  offset : @time.Rational,
) -> TimeMagnitude {
  let finer = offset.denominator /
    @clock_grid.gcd(self.shifts, offset.denominator)
  let k = finer.to_double()
  let num = self.num * k
  let steps = offset.numerator.abs().to_double() /
    offset.denominator.to_double()
  {
    num,
    den: self.den * k,
    abs: self.abs * k + num * steps,
    shifts: if self.shifts <= 0x7fff_ffff_ffff_ffffL / finer {
      self.shifts * finer
    } else {
      // Any divisor is a grid that they fit on.
      offset.denominator
    },
  }
}

///|
fn TimeMagnitude::bound(self : TimeMagnitude) -> Double {
  self.num.max(self.den).max(self.abs)
}

///|
fn TimeMagnitude::scale_uniform(
  self : TimeMagnitude,
  factor : Double,
) -> TimeMagnitude {
  {
    num: self.num * factor,
    den: self.den * factor,
    abs: self.abs * factor,
    shifts: 1L,
  }
}

///|
fn TimeMagnitude::compose(
  self : TimeMagnitude,
  provider : TimeMagnitude,
) -> TimeMagnitude {
  {
    num: self.num * provider.num,
    den: self.den * provider.den,
    abs: (self.abs * provider.num).max(provider.abs * self.den),
    shifts: 1L,
  }
}

///|
fn sum_weights(weights : Array[Int32]) -> Double {
  let mut total = 0.0
  for w in weights {
    total += w.to_double()
  }
  total
}

///|
fn max_weight_of(weights : Array[Int32]) -> Double {
  let mut best = 1.0
  for w in weights {
    best = best.max(w.to_double())
  }
  best
}

///|
/// Transform `child`'s rational time-magnitude bound through `self`.
fn TimeGeom::transform_magnitude(
  self : TimeGeom,
  child : TimeMagnitude,
) -> TimeMagnitude {
  match self {
    Affine(scale~, origin~) if scale == @time.Rational::from_int(1) =>
      child.shifted(origin)
    Affine(scale~, origin~) => {
      let p = scale.numerator.abs().to_double()
      let q = scale.denominator.to_double()
      let r = origin.numerator.abs().to_double()
      let s = origin.denominator.to_double()
      {
        num: child.num * p * s,
        den: child.den * q * s,
        abs: (child.abs * q * s).max(child.num * p * r),
        shifts: 1L,
      }
    }
    MirrorCycles => child
    LoopCycles(span~) => {
      let end = span.end().max(1L).to_double()
      {
        num: 1.0,
        den: child.den,
        abs: child.abs.max(child.num * end),
        shifts: 1L,
      }
    }
    // A child is in no later cycle of its own than the clock outside, and a query is cut at
    // the end of a turn.
    WholeTurns(lap~) =>
      {
        ..child,
        abs: child.abs.max(child.num * lap.count.to_double()),
        shifts: 1L,
      }
    RotateCycles(count~) => child.scale_uniform(count.to_double())
    ScrambleSlots(slots~) => child.scale_uniform(slots.to_double())
    UniformSlots(count~) =>
      { ..child, num: child.num * count.to_double(), shifts: 1L, }
    WeightedSlots(weights~) => {
      let total = sum_weights(weights)
      let max_weight = max_weight_of(weights)
      {
        num: child.num * total,
        den: child.den * max_weight,
        abs: child.abs * max_weight,
        shifts: 1L,
      }
    }
  }
}

///|
/// What a time-mapped query costs, given what one query of each child costs in
/// the child's own cycles.
fn TimeGeom::cost(self : TimeGeom, children : Array[NodeCost]) -> NodeCost {
  let mut depth = 0
  let mut child_magnitude = TimeMagnitude::unit()
  let mut child_notes = TimeMagnitude::unit()
  let mut has_buses = false
  for child in children {
    depth = depth.max(child.depth)
    child_magnitude = child_magnitude.max(child.magnitude)
    child_notes = child_notes.max(child.notes)
    if child.has_buses {
      has_buses = true
    }
  }
  let magnitude = self.transform_magnitude(child_magnitude)
  let notes = self.transform_magnitude(child_notes)
  fn pieces(
    items : Array[(NodeCost, Double)],
    per_cycle : Bool,
    mirror : Bool,
  ) -> NodeCost {
    {
      events: WidthBound::pieces(
        items.map(item => (item.0.events, item.1)),
        per_cycle~,
        mirror~,
      ),
      work: WidthBound::pieces(
        items.map(item => (item.0.work, item.1)),
        per_cycle~,
        mirror~,
      ),
      depth,
      magnitude,
      notes,
      has_buses,
    }
  }
  match self {
    Affine(scale~, origin~) => {
      let child = children[0]
      {
        events: child.events.mapped(scale, origin),
        work: child.work.mapped(scale, origin),
        depth,
        magnitude,
        notes,
        has_buses,
      }
    }
    MirrorCycles => pieces([(children[0], 1.0)], true, true)
    LoopCycles(_) => pieces([(children[0], 1.0)], true, false)
    WholeTurns(_) => pieces(children.map(child => (child, 1.0)), true, false)
    ScrambleSlots(slots~) => {
      let n = slots.to_double()
      let child = children[0]
      {
        events: child.events.scrambled(n),
        work: child.work.scrambled(n),
        depth,
        magnitude,
        notes,
        has_buses,
      }
    }
    RotateCycles(count~) => {
      let unit = @time.Rational::from_int(1)
      let shift = @time.Rational(1L, count.to_int64())
      let child = children[0]
      let shifted : NodeCost = {
        ..child,
        events: child.events.mapped(unit, shift),
        work: child.work.mapped(unit, shift),
      }
      pieces([(shifted, 1.0)], true, false)
    }
    UniformSlots(count~) => {
      let scale = count.to_double()
      pieces(children.map(child => (child, scale)), false, false)
    }
    WeightedSlots(weights~) => {
      let total = sum_weights(weights)
      pieces(
        children.mapi((k, child) => (child, total / weights[k].to_double())),
        false,
        false,
      )
    }
  }
}

///|
/// What a query costs for a single slot of a sequence or weighted pattern,
/// without allocating placeholder `NodeCost::silent()` entries for sibling slots.
fn slot_node_cost(
  num_factor : Double,
  den_factor : Double,
  scale : Double,
  child : NodeCost,
) -> NodeCost {
  let in_slot = (times : TimeMagnitude) => TimeMagnitude::{
    num: times.num * num_factor,
    den: times.den * den_factor,
    abs: times.abs * den_factor,
    shifts: 1L,
  }
  {
    events: WidthBound::pieces(
      [(child.events, scale)],
      per_cycle=false,
      mirror=false,
    ),
    work: WidthBound::pieces(
      [(child.work, scale)],
      per_cycle=false,
      mirror=false,
    ),
    depth: child.depth.max(1),
    magnitude: in_slot(child.magnitude),
    notes: in_slot(child.notes),
    has_buses: child.has_buses,
  }
}

///|
/// The cost of one query of a lowered node, in its own cycles.
#valtype
priv struct NodeCost {
  events : WidthBound
  work : WidthBound
  depth : Int32
  magnitude : TimeMagnitude
  /// That of its events alone. The values of controls are read at the time of an event, and
  /// no time that one of them is calculated at goes into another.
  notes : TimeMagnitude
  has_buses : Bool
}

///|
/// `Pat::silence`: its call, and no event.
fn NodeCost::silent() -> NodeCost {
  {
    events: WidthBound::constant(0.0),
    work: WidthBound::constant(1.0),
    depth: 1,
    magnitude: TimeMagnitude::unit(),
    notes: TimeMagnitude::unit(),
    has_buses: false,
  }
}

///|
/// `Pat::pure`: one event per cycle it touches.
fn NodeCost::pure() -> NodeCost {
  let events = {
    q: 0.0,
    d: 1.0,
    cycle: 0.0,
    from_start: 1.0,
    to_end: 1.0,
    inside: 2.0,
    anywhere: 2.0,
  }
  {
    events,
    work: events + WidthBound::constant(1.0),
    depth: 1,
    magnitude: TimeMagnitude::unit(),
    notes: TimeMagnitude::unit(),
    has_buses: false,
  }
}

///|
/// One `Pat::ply(count)` layer: subdivides each returned event into up to
/// `count` equal rational subspans, multiplying events and exact-time
/// denominators by `count`.
fn NodeCost::plied(self : NodeCost, count : @pattern.PlyCount) -> NodeCost {
  let n = count.value.to_double()
  let events = { ..self.events, d: self.events.d * n, }
  {
    events,
    work: self.work + events + WidthBound::constant(1.0),
    depth: self.depth + 1,
    magnitude: self.magnitude.scale_uniform(n),
    notes: self.notes.scale_uniform(n),
    has_buses: self.has_buses,
  }
}

///|
/// `count` more query layers, each returning every event it receives.
fn NodeCost::layers(self : NodeCost, count : Int32) -> NodeCost {
  let n = count.to_double()
  {
    ..self,
    work: self.work + self.events.times(n) + WidthBound::constant(n),
    depth: self.depth + count,
  }
}

///|
/// Apply one extra bus-renumbering layer when `shift` holds.
fn NodeCost::shifted_if(self : NodeCost, shift : Bool) -> NodeCost {
  if shift {
    self.layers(1)
  } else {
    self
  }
}

///|
/// Combine two stacked members queried over the same arc.
impl Add for NodeCost with fn add(self, other) {
  {
    events: self.events + other.events,
    work: self.work + other.work,
    depth: self.depth.max(other.depth),
    magnitude: self.magnitude.max(other.magnitude),
    notes: self.notes.max(other.notes),
    has_buses: self.has_buses || other.has_buses,
  }
}

///|
/// Pointwise upper bound of two alternative branches (e.g. `Every`).
impl BitOr for NodeCost with fn lor(self, other) {
  {
    events: self.events | other.events,
    work: self.work | other.work,
    depth: self.depth.max(other.depth),
    magnitude: self.magnitude.max(other.magnitude),
    notes: self.notes.max(other.notes),
    has_buses: self.has_buses || other.has_buses,
  }
}

///|
/// Members queried over the same arc, their events concatenated.
fn NodeCost::stacked(members : Array[NodeCost]) -> NodeCost {
  for
    part in members
    acc = NodeCost::{
      events: WidthBound::constant(0.0),
      work: WidthBound::constant(0.0),
      depth: 0,
      magnitude: TimeMagnitude::unit(),
      notes: TimeMagnitude::unit(),
      has_buses: false,
    } {
    continue acc + part
  } nobreak {
    acc
  }
}

///|
/// One layer that queries `provider` over the same arc and folds its events
/// into each of this node's.
fn NodeCost::merged_with(self : NodeCost, provider : NodeCost) -> NodeCost {
  {
    events: self.events,
    work: self.work +
    provider.work +
    self.events.fold(provider.events) +
    self.events +
    WidthBound::constant(1.0),
    depth: self.depth.max(provider.depth) + 1,
    magnitude: self.magnitude.max(provider.magnitude),
    notes: self.notes.max(provider.notes),
    has_buses: self.has_buses || provider.has_buses,
  }
}

///|
/// One layer that binds `provider` as a bus, evaluated at each event's onset
/// (`bind_control_kernel` and `project_controls`). The provider's signal is
/// evaluated at a single point per event, on times `self` computed.
fn NodeCost::merged_control(self : NodeCost, provider : SignalCost) -> NodeCost {
  let base = self.layers(1)
  let point = provider.work
  {
    events: base.events,
    work: base.work + self.events.times(point) + WidthBound::constant(point),
    depth: self.depth.max(provider.depth) + 1,
    magnitude: self.magnitude.max(self.notes.compose(provider.magnitude)),
    notes: self.notes,
    has_buses: true,
  }
}

///|
/// `merged_with`, where each fragment that starts after its onset also
/// queries `provider` from the onset, over at most the query's width
/// (`merge_at_onset_kernel`).
fn NodeCost::merged_at_onset(self : NodeCost, provider : NodeCost) -> NodeCost {
  let merged = self.merged_with(provider)
  let requery = (provider.work + provider.events).placed_anywhere()
  let magnitude = self.magnitude.compose(provider.magnitude)
  {
    ..merged,
    work: merged.work + requery.times(self.events.anywhere),
    magnitude,
    notes: magnitude,
    has_buses: self.has_buses,
  }
}

///|
/// Right-structure control merge (`retrigger_with_controls_kernel`): `structure`
/// drives events, querying `self` at each onset and emitting up to
/// `self.events.anywhere` simultaneous source events per structure event.
fn NodeCost::retriggered_by(self : NodeCost, structure : NodeCost) -> NodeCost {
  let merged = structure.merged_at_onset(self)
  let events = structure.events.times(self.events.anywhere)
  {
    events,
    work: merged.work + events,
    depth: merged.depth,
    magnitude: merged.magnitude,
    notes: merged.notes,
    has_buses: self.has_buses,
  }
}

///|
/// The same node in every cycle: `bound` for the pieces, which are cut at
/// cycle boundaries (`every`).
fn NodeCost::per_cycle(self : NodeCost) -> NodeCost {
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
fn NodeCost::metric_value(
  self : NodeCost,
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start : Bool,
) -> Double {
  match metric {
    Events => self.events.at(width, from_cycle_start)
    Work => self.work.at(width, from_cycle_start)
    Depth => self.depth.to_double()
    Magnitude => self.magnitude.bound()
  }
}

///|
fn NodeCost::map_time(self : NodeCost, geom : TimeGeom) -> NodeCost {
  geom.cost([self]).layers(2)
}

///|
fn NodeCost::map_time_opt(self : NodeCost, geom : TimeGeom?) -> NodeCost {
  match geom {
    Some(g) => self.map_time(g)
    None => self
  }
}

///|
fn NodeCost::euclid(self : NodeCost, rhythm : @rhythm.Rhythm) -> NodeCost {
  if rhythm.is_silent() {
    NodeCost::silent()
  } else {
    let steps = rhythm.steps()
    UniformSlots(count=steps)
    .cost(
      Array::makei(steps, i => if rhythm[i] { self } else { NodeCost::silent() }),
    )
    .layers(2)
  }
}

///|
fn NodeCost::sequenced(children : Array[NodeCost]) -> NodeCost {
  UniformSlots(count=children.length())
  .cost(shift_sibling_costs(children))
  .layers(2)
}

///|
fn NodeCost::weighted(
  children : Array[NodeCost],
  weights : Array[Int32],
) -> NodeCost {
  WeightedSlots(weights~).cost(shift_sibling_costs(children)).layers(2)
}

///|
fn NodeCost::slot(
  total_weight : Double,
  weight : Double,
  child : NodeCost,
) -> NodeCost {
  slot_node_cost(total_weight, weight, total_weight / weight, child).layers(2)
}

///|
/// Parts that play in turn, each in whole cycles of `lap`. One of them alone costs what it
/// does there while the others are silent.
fn NodeCost::in_turn(
  parts : Array[NodeCost],
  lap : @time.CycleCount,
) -> NodeCost {
  WholeTurns(lap~).cost(shift_sibling_costs(parts)).layers(2)
}

///|
fn NodeCost::to_query_cost(
  self : NodeCost,
  width : Double,
  from_cycle_start~ : Bool = false,
) -> QueryCost {
  // Wrap root cost in `.layers(1)` for the top-level query dispatch layer.
  let cost = self.layers(1)
  {
    events: cost.events.at(width, from_cycle_start),
    fixed_events: cost.events.at(0.0, from_cycle_start),
    work: cost.work.at(width, from_cycle_start),
    depth: cost.depth,
    magnitude: cost.magnitude.bound(),
  }
}

///|
/// The cost of evaluating a control-provider document compiled as a `BusSignal`
/// at a single rational point (`BusSignal::eval`).
#valtype
priv struct SignalCost {
  work : Double
  depth : Int32
  magnitude : TimeMagnitude
}

///|
fn SignalCost::leaf() -> SignalCost {
  { work: 1.0, depth: 1, magnitude: TimeMagnitude::unit(), }
}

///|
fn SignalCost::layer(self : SignalCost) -> SignalCost {
  { ..self, work: self.work + 1.0, depth: self.depth + 1, }
}

///|
fn SignalCost::map_time(self : SignalCost, geom : TimeGeom) -> SignalCost {
  {
    work: self.work + 1.0,
    depth: self.depth + 1,
    magnitude: geom.transform_magnitude(self.magnitude),
  }
}

///|
fn SignalCost::map_time_opt(self : SignalCost, geom : TimeGeom?) -> SignalCost {
  match geom {
    Some(g) => self.map_time(g)
    None => self
  }
}

///|
fn SignalCost::slots(
  children : Array[SignalCost],
  geom : TimeGeom,
) -> SignalCost {
  let mut work = 0.0
  let mut depth = 0
  let mut magnitude = TimeMagnitude::unit()
  for part in children {
    work = work.max(part.work)
    depth = depth.max(part.depth)
    magnitude = magnitude.max(part.magnitude)
  }
  {
    work: work + 1.0,
    depth: depth + 1,
    magnitude: geom.transform_magnitude(magnitude),
  }
}

///|
fn SignalCost::euclid(self : SignalCost, rhythm : @rhythm.Rhythm) -> SignalCost {
  if rhythm.is_silent() {
    SignalCost::leaf()
  } else {
    self.map_time(UniformSlots(count=rhythm.steps()))
  }
}

///|
fn SignalCost::every(self : SignalCost, other : SignalCost) -> SignalCost {
  {
    work: self.work.max(other.work) + 1.0,
    depth: self.depth.max(other.depth) + 1,
    magnitude: self.magnitude.max(other.magnitude),
  }
}

///|
fn SignalCost::stacked(children : Array[SignalCost]) -> SignalCost {
  let mut work = 1.0
  let mut depth = 0
  let mut magnitude = TimeMagnitude::unit()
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
fn shift_sibling_costs(costs : Array[NodeCost]) -> Array[NodeCost] {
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
/// Pair of branch costs for `Every` or `Jux`, with whether the `changed`
/// branch requires a bus-renumbering layer.
#valtype
priv struct BranchCosts {
  shift_changed : Bool
  base : NodeCost
  changed : NodeCost
}

///|
fn every_branch_costs(base : NodeCost, raw_changed : NodeCost) -> BranchCosts {
  let shift_changed = base.has_buses && raw_changed.has_buses
  {
    shift_changed,
    base: base.layers(1),
    changed: raw_changed.shifted_if(shift_changed).layers(2),
  }
}

///|
fn jux_branch_costs(base : NodeCost, raw_changed : NodeCost) -> BranchCosts {
  let pan = NodeCost::pure()
  let shift_changed = base.has_buses && raw_changed.has_buses
  {
    shift_changed,
    base: base.merged_with(pan),
    changed: raw_changed.shifted_if(shift_changed).merged_with(pan),
  }
}

///|
fn heaviest_index(len : Int32, score_at : (Int32) -> Double?) -> Int32? {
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
