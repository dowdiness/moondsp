///|
/// One mapping for both event intervals and control samples (ADR-0024).
/// A segment is expressed relative to its cycle, so neither reflection nor
/// subdivision needs an absolute offset proportional to the cycle number.
priv enum TimeMap {
  /// Child time = (t − origin) × rate.
  Affine(Placement)
  /// One segment per cycle c: child time = `2c + 1 − t` (`rev`).
  MirrorCycles
  /// One segment per cycle c: child time = `t + (c mod n) / n` (`iter(n)`).
  RotateCycles(@time.CycleCount)
  /// One segment per cycle c: child time = `t - c + start + (c mod cycles)` (`loopCycle`).
  LoopCycles(@time.CycleLoop)
  /// One segment per slot k of each cycle c: child time = `t + (target - k) / n` (`scramble`).
  ScrambleSlots(Scramble)
  /// One segment per slot k of each cycle c, for child k. `bounds` holds the
  /// n + 1 cumulative slot weights; slot k of cycle c shows its child's
  /// cycle c, `[c, c + 1)`.
  Slots(Array[Int64])
}

///|
/// `fast(scale)`.
fn TimeMap::scaled(scale : TimeScale) -> TimeMap {
  Affine(Placement(rate=scale))
}

///|
/// `late(delta)`: events appear `delta` cycles later (`child_t = t - delta`).
fn TimeMap::shifted(delta : @time.Rational) -> TimeMap {
  Affine(Placement(origin=delta, rate=TimeScale::unit()))
}

///|
/// `iter(cycles)`, or `None` when `cycles == 1` (identity).
fn TimeMap::rotate(cycles : @time.CycleCount) -> TimeMap? {
  if cycles.count == 1 {
    None
  } else {
    Some(RotateCycles(cycles))
  }
}

///|
/// `n` equal slots.
fn TimeMap::sequence(n : Int32) -> TimeMap {
  Slots(Array::makei(n + 1, i => i.to_int64()))
}

///|
/// One slot per weight, as wide as its share of the total.
fn TimeMap::weighted(weights : Array[Int32]) -> TimeMap {
  let bounds = [0L]
  for weight in weights {
    bounds.push(bounds[bounds.length() - 1] + weight.to_int64())
  }
  Slots(bounds)
}

///|
/// The map of a known transform.
fn TimeTransform::time_map(self : TimeTransform) -> TimeMap {
  match self {
    Fast(scale) => TimeMap::scaled(scale)
    Slow(scale) => TimeMap::scaled(scale.inverse())
    Reverse => MirrorCycles
  }
}

///|
fn position(t : @time.Rational) -> @clock_grid.Position {
  let result = @clock_grid.Position()
  result.set(t.numerator, t.denominator)
  result
}

///|
fn as_rational(t : @clock_grid.Position) -> @time.Rational raise QueryError {
  guard t.fits_fraction() else { raise TimeOverflow }
  @time.Rational(t.numerator(), t.den)
}

///|
/// The destination of a conversion between a pattern and its parent.
priv enum PatternClock {
  Local
  Parent
}

///|
/// Slot boundaries are right-inclusive only for a limit from below.
fn TimeMap::slot_at(
  self : TimeMap,
  t : @clock_grid.Position,
  before : Bool,
) -> Int32 {
  match self {
    Slots(bounds) => {
      let total = bounds[bounds.length() - 1]
      let phase = t.phase(before)
      let mut lo = 0
      let mut hi = bounds.length() - 2
      while lo < hi {
        let mid = (lo + hi) / 2
        let cmp = @clock_grid.compare_slot(phase, total, t.den, bounds[mid + 1])
        if cmp < 0 || (before && cmp == 0) {
          hi = mid
        } else {
          lo = mid + 1
        }
      }
      lo
    }
    ScrambleSlots(scramble) =>
      @clock_grid.uniform_slot_index(t, scramble.slots, before)
    _ => 0
  }
}

///|
/// Index into `children` for `slot`. Multi-child `Slots` maps select `slot`;
/// all single-child maps (including `ScrambleSlots`) select child `0`.
fn TimeMap::child_index(self : TimeMap, slot : Int32) -> Int32 {
  match self {
    Slots(_) => slot
    _ => 0
  }
}

///|
/// Only a placement translates by an origin. Only a reflection swaps ends.
#valtype
priv enum TimeSegment {
  Placed(Placement)
  Scaled(rate_num~ : Int64, rate_den~ : Int64, offset~ : Int64, anchor~ : Int64)
  Reflected(anchor~ : Int64)
}

///|
fn Placement::segment(self : Placement) -> TimeSegment {
  Placed(self)
}

///|
fn scramble_slot_offset(
  cycle~ : Int64,
  slot~ : Int64,
  slots~ : Int64,
  threshold~ : UInt64,
  seed~ : Int32,
) -> Int64 {
  let base = slot * 2L
  @clock_grid.scramble_offset(
    slot~,
    slots~,
    threshold~,
    jump_draw=@random.draw_pair_u53(seed~, first=cycle, second=base),
    target_draw=@random.draw_pair_u53(seed~, first=cycle, second=base + 1L),
  )
}

///|
fn TimeMap::segment_at(
  self : TimeMap,
  anchor : Int64,
  slot : Int32,
) -> TimeSegment {
  match self {
    Affine(at) => Placed(at)
    MirrorCycles => Reflected(anchor~)
    RotateCycles(cycles) => {
      let n = cycles.count.to_int64()
      Scaled(
        rate_num=n,
        rate_den=n,
        offset=@clock_grid.rotation(anchor, n),
        anchor~,
      )
    }
    LoopCycles(span) =>
      Scaled(
        rate_num=1L,
        rate_den=1L,
        offset=@clock_grid.loop_offset(
          anchor,
          span.start.to_int64(),
          span.cycles.count.to_int64(),
        ),
        anchor~,
      )
    ScrambleSlots(scramble) => {
      let slots = scramble.slots.to_int64()
      let offset = scramble_slot_offset(
        cycle=anchor,
        slot=slot.to_int64(),
        slots~,
        threshold=scramble.probability.u53_threshold(),
        seed=scramble.seed,
      )
      Scaled(rate_num=slots, rate_den=slots, offset~, anchor~)
    }
    Slots(bounds) =>
      Scaled(
        rate_num=bounds[bounds.length() - 1],
        rate_den=bounds[slot + 1] - bounds[slot],
        offset=-bounds[slot],
        anchor~,
      )
  }
}

///|
fn TimeSegment::convert_position(
  self : TimeSegment,
  t : @clock_grid.Position,
  to~ : PatternClock,
) -> Unit raise QueryError {
  let ok = match self {
    Reflected(anchor~) => t.try_reflect(anchor~)
    Scaled(rate_num~, rate_den~, offset~, anchor~) =>
      if to is Parent {
        t.try_retime(
          rate_num=rate_den,
          rate_den=rate_num,
          offset=-offset,
          anchor~,
        )
      } else {
        t.try_retime(rate_num~, rate_den~, offset~, anchor~)
      }
    Placed(at) => {
      let r = at.rate.factor
      let origin = at.origin
      if to is Parent {
        t.try_retime(
          rate_num=r.denominator,
          rate_den=r.numerator,
          offset=0L,
          anchor=0L,
        ) &&
        t.try_shift(origin.numerator, origin.denominator, subtract=false)
      } else {
        t.try_shift(origin.numerator, origin.denominator, subtract=true) &&
        t.try_retime(
          rate_num=r.numerator,
          rate_den=r.denominator,
          offset=0L,
          anchor=0L,
        )
      }
    }
  }
  guard ok else { raise TimeOverflow }
}

///|
fn TimeSegment::convert_span(
  self : TimeSegment,
  span : @time.Span,
  to~ : PatternClock,
) -> @time.Span raise QueryError {
  let a = position(span.start)
  let b = position(span.end)
  self.convert_position(a, to~)
  self.convert_position(b, to~)
  if self is Reflected(..) {
    @time.Span(as_rational(b), as_rational(a))
  } else {
    @time.Span(as_rational(a), as_rational(b))
  }
}

///|
/// The length after which the mapped pattern repeats, given the common
/// period of its children (`Rational::lcm`). Cycle maps repeat every cycle, so
/// they also need a whole number of cycles.
fn TimeMap::period(self : TimeMap, children : Period?) -> Period? {
  match (self, children) {
    (LoopCycles(span), _) => Some(Period::whole(span.cycles))
    (ScrambleSlots(scramble), Some(children)) =>
      if scramble.is_identity() {
        Some(children)
      } else {
        children.lcm(Period::one())
      }
    (_, None) => None
    (Affine(at), Some(children)) =>
      Some(Period::{ cycles: children.cycles.div_checked(at.rate.factor), }) catch {
        _ => None
      }
    (MirrorCycles | Slots(_), Some(children)) => children.lcm(Period::one())
    (RotateCycles(cycles), Some(children)) =>
      children.lcm(Period::whole(cycles))
  }
}

///|
fn[A] append_mapped_events(
  result : Array[Event[A]],
  child : Pat[A],
  span : @time.Span,
  segment : TimeSegment,
) -> Unit raise QueryError {
  let base = result.length()
  child.query_into(segment.convert_span(span, to=Local), result)
  for i in base..<result.length() {
    let ev = result[i]
    let part = segment.convert_span(ev.part, to=Parent)
    let whole = match ev.whole {
      Some(whole) => Some(segment.convert_span(whole, to=Parent))
      None => None
    }
    result[i] = { whole, part, value: ev.value, }
  }
}

///|
fn slot_boundary(
  cycle : Int64,
  start : Int64,
  total : Int64,
) -> @time.Rational raise QueryError {
  let t = @clock_grid.Position()
  let g = @clock_grid.gcd(start, total)
  t.mixed(cycle, start / g, total / g)
  as_rational(t)
}

///|
/// Query only touching slots. Map both the clipped part and the original
/// whole back through the same segment, even if the whole crosses a cut.
fn[A] TimeMap::query_into(
  self : TimeMap,
  children : Array[Pat[A]],
  arc : @time.Span,
  result : Array[Event[A]],
) -> Unit raise QueryError {
  if self is Affine(at) {
    return append_mapped_events(result, children[0], arc, at.segment())
  }
  let mut cycle = arc.start.floor()
  while arc.end > @time.Rational::from_int64(cycle) {
    let next = cycle + 1L
    let span = @time.Span(@time.Rational(cycle, 1L), @time.Rational(next, 1L))
    if span.overlap(arc) is Some(overlap) {
      match self {
        Slots(bounds) => {
          let total = bounds[bounds.length() - 1]
          let first = self.slot_at(position(overlap.start), false)
          let last = self.slot_at(position(overlap.end), true)
          let mut lo = overlap.start
          for slot in first..<=last {
            let hi = if slot == last {
              overlap.end
            } else {
              slot_boundary(cycle, bounds[slot + 1], total)
            }
            append_mapped_events(
              result,
              children[slot],
              @time.Span(lo, hi),
              self.segment_at(cycle, slot),
            )
            lo = hi
          }
        }
        ScrambleSlots(scramble) => {
          let total = scramble.slots.to_int64()
          let first = self.slot_at(position(overlap.start), false)
          let last = self.slot_at(position(overlap.end), true)
          let mut lo = overlap.start
          for slot in first..<=last {
            let hi = if slot == last {
              overlap.end
            } else {
              slot_boundary(cycle, (slot + 1).to_int64(), total)
            }
            append_mapped_events(
              result,
              children[0],
              @time.Span(lo, hi),
              self.segment_at(cycle, slot),
            )
            lo = hi
          }
        }
        _ =>
          append_mapped_events(
            result,
            children[0],
            overlap,
            self.segment_at(cycle, 0),
          )
      }
    }
    cycle = next
  }
}

///|
/// What `query` costs, given what one query of each child costs in the
/// child's own cycles (ADR-0039). Its exact times grow by the map's
/// coefficients.
fn TimeMap::cost(self : TimeMap, children : Array[NodeCost]) -> NodeCost {
  let mut depth = 0
  let mut magnitude = 1.0
  let mut has_buses = false
  for child in children {
    depth = depth.max(child.depth)
    magnitude = magnitude.max(child.magnitude)
    if child.has_buses {
      has_buses = true
    }
  }
  fn pieces(
    items : Array[(NodeCost, Double)],
    per_cycle : Bool,
    mirror : Bool,
    growth : Double,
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
      magnitude: magnitude * growth,
      has_buses,
    }
  }
  match self {
    Affine(at) => {
      let scale = at.rate.factor
      let child = children[0]
      let growth = scale.numerator
        .max(scale.denominator)
        .max(at.origin.denominator)
        .to_double()
      NodeCost::{
        events: child.events.mapped(scale, at.origin),
        work: child.work.mapped(scale, at.origin),
        depth,
        magnitude: magnitude * growth,
        has_buses,
      }
    }
    MirrorCycles => pieces([(children[0], 1.0)], true, true, 1.0)
    LoopCycles(_) => pieces([(children[0], 1.0)], true, false, 1.0)
    ScrambleSlots(scramble) => {
      let n = scramble.slots.to_double()
      let child = children[0]
      {
        events: child.events.scrambled(n),
        work: child.work.scrambled(n),
        depth,
        magnitude: magnitude * n,
        has_buses,
      }
    }
    RotateCycles(cycles) => {
      let n = cycles.count
      let unit = @time.Rational::from_int(1)
      let shift = @time.Rational(1L, n.to_int64())
      let child = children[0]
      let shifted : NodeCost = {
        ..child,
        events: child.events.mapped(unit, shift),
        work: child.work.mapped(unit, shift),
      }
      pieces([(shifted, 1.0)], true, false, n.to_double())
    }
    Slots(bounds) => {
      let total = bounds[bounds.length() - 1].to_double()
      pieces(
        children.mapi((k, child) => {
          (child, total / (bounds[k + 1] - bounds[k]).to_double())
        }),
        false,
        false,
        total,
      )
    }
  }
}

///|
/// What `query` costs for a single slot `index` of a `Slots` map, without
/// allocating placeholder `NodeCost::silent()` entries for sibling slots.
fn TimeMap::slot_cost(
  self : TimeMap,
  index : Int32,
  child : NodeCost,
) -> NodeCost {
  match self {
    Slots(bounds) => {
      let total = bounds[bounds.length() - 1].to_double()
      let scale = total / (bounds[index + 1] - bounds[index]).to_double()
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
        magnitude: child.magnitude.max(1.0) * total,
        has_buses: child.has_buses,
      }
    }
    _ => self.cost([child])
  }
}

///|
/// How much one evaluation of `self` on a point time may grow its rational
/// numerator or denominator.
fn TimeMap::signal_magnitude_growth(self : TimeMap) -> Double {
  match self {
    Affine(at) =>
      at.rate.factor.numerator
      .max(at.rate.factor.denominator)
      .max(at.origin.denominator)
      .to_double()
    MirrorCycles | LoopCycles(_) => 1.0
    RotateCycles(cycles) => cycles.count.to_double()
    ScrambleSlots(scramble) => scramble.slots.to_double()
    Slots(bounds) => bounds[bounds.length() - 1].to_double()
  }
}
