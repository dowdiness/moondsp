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
  /// One segment per cycle c, for the child whose turn it is. It counts only the cycles of
  /// its own turns. The bounds are the n + 1 cycles of a lap at which the turns start and end.
  Turns(Array[Int64])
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
  Slots(bounds_of(weights))
}

///|
/// One turn for each part.
fn[A] TimeMap::turns(turns : Turns[A]) -> TimeMap {
  Turns(bounds_of(turns.cycles.iter().map(cycles => cycles.count).collect()))
}

///|
/// How many cycles there are between two bounds.
fn cycles_between(start : Int64, end : Int64) -> @time.CycleCount {
  @time.CycleCount((end - start).to_int()) catch {
    NonPositiveCycleCount => abort("a turn lasts a cycle or more")
  }
}

///|
/// Where each of the `lengths` starts, and where the last one ends.
fn bounds_of(lengths : Array[Int32]) -> Array[Int64] {
  let bounds = [0L]
  for length in lengths {
    bounds.push(bounds[bounds.length() - 1] + length.to_int64())
  }
  bounds
}

///|
fn position(t : @time.Rational) -> @clock_grid.Position {
  let result = @clock_grid.Position()
  result.set_fraction(t.numerator, t.denominator)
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
/// The slot that `num / den` of the whole is in.
fn slot_over(
  bounds : Array[Int64],
  num : Int64,
  den : Int64,
  side : @clock_grid.BoundarySide,
) -> Int32 {
  let total = bounds[bounds.length() - 1]
  let mut lo = 0
  let mut hi = bounds.length() - 2
  while lo < hi {
    let mid = (lo + hi) / 2
    let cmp = @clock_grid.compare_slot(num, total, den, bounds[mid + 1])
    if cmp < 0 || (side is Before && cmp == 0) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
/// A boundary is in the slot that `side` says.
fn TimeMap::slot_at(
  self : TimeMap,
  t : @clock_grid.Position,
  side : @clock_grid.BoundarySide,
) -> Int32 {
  match self {
    Slots(bounds) => slot_over(bounds, t.phase_at(side), t.den, side)
    Turns(bounds) => {
      let lap = bounds[bounds.length() - 1]
      let cycle = @clock_grid.rotation(t.cycle_at(side), lap)
      slot_over(bounds, cycle, lap, After)
    }
    ScrambleSlots(scramble) =>
      @clock_grid.uniform_slot_index(t, scramble.slots, side)
    _ => 0
  }
}

///|
/// Index into `children` for `slot`. `Slots` and `Turns` select `slot`;
/// all single-child maps (including `ScrambleSlots`) select child `0`.
fn TimeMap::child_index(self : TimeMap, slot : Int32) -> Int32 {
  match self {
    Slots(_) | Turns(_) => slot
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
    Turns(bounds) => {
      let own_cycle = @clock_grid.cycle_in_turn(
        anchor,
        start=bounds[slot],
        end=bounds[slot + 1],
        lap=bounds[bounds.length() - 1],
      )
      Scaled(rate_num=1L, rate_den=1L, offset=own_cycle - anchor, anchor~)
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
    Reflected(anchor~) => t.try_mirror(anchor~)
    Scaled(rate_num~, rate_den~, offset~, anchor~) =>
      if to is Parent {
        t.try_change_rate(
          rate_num=rate_den,
          rate_den=rate_num,
          offset=-offset,
          anchor~,
        )
      } else {
        t.try_change_rate(rate_num~, rate_den~, offset~, anchor~)
      }
    Placed(at) => {
      let r = at.rate.factor
      let origin = at.origin
      if to is Parent {
        t.try_change_rate(
          rate_num=r.denominator,
          rate_den=r.numerator,
          offset=0L,
          anchor=0L,
        ) &&
        t.try_shift(origin.numerator, origin.denominator, subtract=false)
      } else {
        t.try_shift(origin.numerator, origin.denominator, subtract=true) &&
        t.try_change_rate(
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
/// Go from the clock of the parent to that of the child in `slot`, which plays at `moment`.
fn TimeMap::enter(
  self : TimeMap,
  moment : @clock_grid.Moment,
  slot : Int32,
) -> Unit raise QueryError {
  let fits = match self {
    Affine({ origin, rate: { factor, }, }) =>
      moment.try_delay(origin.numerator, origin.denominator) &&
      moment.try_change_rate(
        rate_num=factor.numerator,
        rate_den=factor.denominator,
      )
    MirrorCycles => moment.try_mirror()
    Slots(bounds) | Turns(bounds) =>
      moment.try_enter_step(
        start=bounds[slot],
        end=bounds[slot + 1],
        total=bounds[bounds.length() - 1],
        by_cycles=self is Turns(_),
      )
    RotateCycles(_) | LoopCycles(_) | ScrambleSlots(_) => {
      guard self.segment_at(moment.cycle(), slot)
        is Scaled(rate_num=pieces, offset~, ..) else {
        abort("not an order of time")
      }
      moment.try_move(offset, pieces~)
    }
  }
  guard fits else { raise TimeOverflow }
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
    // Each child has its own number of cycles; see `period_of`.
    (Turns(_), children) => children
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
/// `convert` what is known of each child from the cycles of its turn and those of a lap. In
/// all other maps the children share one clock.
fn[T] TimeMap::of_turns(
  self : TimeMap,
  children : Iter[T],
  convert : (T, @time.CycleCount, @time.CycleCount) -> T,
) -> Iter[T] {
  guard self is Turns(bounds) else { return children }
  let lap = cycles_between(0L, bounds[bounds.length() - 1])
  children.mapi((i, child) => {
    convert(child, cycles_between(bounds[i], bounds[i + 1]), lap)
  })
}

///|
/// The length after which the mapped pattern repeats, given the period of each child.
fn TimeMap::period_of(self : TimeMap, children : Iter[Period?]) -> Period? {
  let children = self.of_turns(children, (period, cycles, lap) => {
    period.bind(p => p.in_turn(cycles, lap~))
  })
  self.period(periods_lcm(children))
}

///|
/// How the mapped pattern repeats, given how each child does.
fn TimeMap::repeat_of(self : TimeMap, children : Iter[Repeat]) -> Repeat {
  let children = self.of_turns(children, (repeat, cycles, lap) => {
    repeat.in_turn(cycles, lap~)
  })
  self.repeat(Repeat::all(children))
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
  t.set_cycle(cycle, start / g, total / g)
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
          let first = self.slot_at(position(overlap.start), After)
          let last = self.slot_at(position(overlap.end), Before)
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
          let first = self.slot_at(position(overlap.start), After)
          let last = self.slot_at(position(overlap.end), Before)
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
        _ => {
          let slot = self.slot_at(position(overlap.start), After)
          append_mapped_events(
            result,
            children[self.child_index(slot)],
            overlap,
            self.segment_at(cycle, slot),
          )
        }
      }
    }
    cycle = next
  }
}
