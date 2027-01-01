///|
/// One mapping for both event intervals and control samples.
/// A segment is expressed relative to its cycle, so neither reflection nor
/// subdivision needs an absolute offset proportional to the cycle number.
#internal(score_compilation)
enum TimeMap {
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
  /// Two children that play the same cycles of one clock: the second in the cycles c with
  /// `c mod n = 0`, the first in the others (`every`).
  Every(@time.CycleCount)
  /// One segment per step that sounds, each like a slot of `Slots`, all for one child.
  Euclid(@rhythm.Rhythm)
  /// One segment per slot k of each cycle c, for child k. `bounds` holds the
  /// n + 1 cumulative slot weights; slot k of cycle c shows its child's
  /// cycle c, `[c, c + 1)`.
  Slots(Array[Int64])
  /// One segment per cycle c, for the child whose turn it is. It counts only the cycles of
  /// its own turns. The bounds are the n + 1 cycles of a lap at which the turns start and end.
  Turns(Array[Int64])
}

///|
/// Changes nothing.
let same_time : TimeMap = Affine(Placement())

///|
/// `fast(scale)`.
#internal(score_compilation)
pub fn TimeMap::scaled(scale : TimeScale) -> TimeMap {
  Affine(Placement(rate=scale))
}

///|
/// `late(delta)`: events appear `delta` cycles later (`child_t = t - delta`).
#internal(score_compilation)
pub fn TimeMap::shifted(delta : @time.Rational) -> TimeMap {
  Affine(Placement(origin=delta, rate=TimeScale::unit()))
}

///|
/// `rev`.
#internal(score_compilation)
pub fn TimeMap::mirrored() -> TimeMap {
  MirrorCycles
}

///|
/// `iter(cycles)`.
#internal(score_compilation)
pub fn TimeMap::rotated(cycles : @time.CycleCount) -> TimeMap {
  if cycles.count == 1 {
    same_time
  } else {
    RotateCycles(cycles)
  }
}

///|
/// `loop_cycle(span)`.
#internal(score_compilation)
pub fn TimeMap::looped(span : @time.CycleLoop) -> TimeMap {
  LoopCycles(span)
}

///|
/// `scramble(scramble)`.
#internal(score_compilation)
pub fn TimeMap::scrambled(scramble : Scramble) -> TimeMap {
  if scramble.is_identity() {
    same_time
  } else {
    ScrambleSlots(scramble)
  }
}

///|
/// `every(cycles, ...)`.
#internal(score_compilation)
pub fn TimeMap::every(cycles : @time.CycleCount) -> TimeMap {
  Every(cycles)
}

///|
/// `euclid(rhythm)`.
#internal(score_compilation)
pub fn TimeMap::euclid(rhythm : @rhythm.Rhythm) -> TimeMap {
  Euclid(rhythm)
}

///|
/// `n` equal slots.
#internal(score_compilation)
pub fn TimeMap::sequence(n : Int32) -> TimeMap {
  Slots(Array::makei(n + 1, i => i.to_int64()))
}

///|
/// One slot per weight, as wide as its share of the total.
#internal(score_compilation)
pub fn TimeMap::weighted(weights : Array[Int32]) -> TimeMap {
  Slots(bounds_of(weights))
}

///|
/// One turn for each part.
#internal(score_compilation)
pub fn[A] TimeMap::turns(turns : Turns[A]) -> TimeMap {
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
    Euclid(rhythm) => @clock_grid.uniform_slot_index(t, rhythm.steps(), side)
    Every(cycles) => {
      let n = cycles.count.to_int64()
      if @clock_grid.rotation(t.cycle_at(side), n) == 0L {
        1
      } else {
        0
      }
    }
    Affine(_) | MirrorCycles | RotateCycles(_) | LoopCycles(_) => 0
  }
}

///|
/// The index of the child that plays in `slot`, if one does.
fn TimeMap::child_index(self : TimeMap, slot : Int32) -> Int32? {
  match self {
    Slots(_) | Turns(_) | Every(_) => Some(slot)
    Euclid(rhythm) => if rhythm[slot] { Some(0) } else { None }
    Affine(_)
    | MirrorCycles
    | RotateCycles(_)
    | LoopCycles(_)
    | ScrambleSlots(_) => Some(0)
  }
}

///|
fn TimeMap::child_count(self : TimeMap) -> Int32 {
  match self {
    Slots(bounds) | Turns(bounds) => bounds.length() - 1
    Every(_) => 2
    _ => 1
  }
}

///|
fn TimeMap::is_identity(self : TimeMap) -> Bool {
  self is Affine(at) && at.is_identity()
}

///|
/// Whether no child ever plays.
fn TimeMap::is_silent(self : TimeMap) -> Bool {
  self is Euclid(rhythm) && rhythm.is_silent()
}

///|
/// Which step of a cycle `slot` is, if the map has steps: it takes the pieces `start..end` of
/// `total` equal ones.
fn TimeMap::step(self : TimeMap, slot : Int32) -> (Int64, Int64, Int64)? {
  let equal = (count : Int32) => {
    let start = slot.to_int64()
    Some((start, start + 1L, count.to_int64()))
  }
  match self {
    Slots(bounds) =>
      Some((bounds[slot], bounds[slot + 1], bounds[bounds.length() - 1]))
    Euclid(rhythm) => equal(rhythm.steps())
    ScrambleSlots(scramble) => equal(scramble.slots)
    _ => None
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
    Slots(_) | Euclid(_) => {
      guard self.step(slot) is Some((start, end, total)) else {
        abort("a map of steps")
      }
      Scaled(rate_num=total, rate_den=end - start, offset=-start, anchor~)
    }
    Every(_) => Placed(Placement())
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
    Slots(_) | Euclid(_) => {
      guard self.step(slot) is Some((start, end, total)) else {
        abort("a map of steps")
      }
      moment.try_enter_step(start~, end~, total~, by_cycles=false)
    }
    Turns(bounds) =>
      moment.try_enter_step(
        start=bounds[slot],
        end=bounds[slot + 1],
        total=bounds[bounds.length() - 1],
        by_cycles=true,
      )
    Every(_) => true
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
    (_, None) => None
    // Each child has its own number of cycles; see `period_of`.
    (Turns(_) | Every(_), children) => children
    (Affine(at), Some(children)) =>
      Some(Period::{ cycles: children.cycles.div_checked(at.rate.factor), }) catch {
        _ => None
      }
    (MirrorCycles | Slots(_) | Euclid(_) | ScrambleSlots(_), Some(children)) =>
      children.lcm(Period::one())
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
  // `every` counts its own cycles beside the pattern that it changes.
  let children = if self is Every(_) { children.take(1) } else { children }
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
  if self is Every(cycles) {
    // With one cycle only the second child plays.
    let played = if cycles.count == 1 { children.drop(1) } else { children }
    return Repeat::every(Period::whole(cycles)) & Repeat::all(played)
  }
  self.repeat(Repeat::all(children))
}

///|
/// How the clock of a child is reached from that of its parent.
#internal(score_compilation)
struct Way {
  map : TimeMap
  slot : Int32
}

///|
/// Whether the child plays backwards.
#internal(score_compilation)
pub fn Way::is_mirrored(self : Way) -> Bool {
  self.map is MirrorCycles
}

///|
/// Take `moment` to the clock of the child. What sounds on after its step goes on as if the
/// step played alone. False if it is in a cycle of an `every` that another child plays.
#internal(score_compilation)
pub fn Way::enter(
  self : Way,
  moment : @clock_grid.Moment,
) -> Bool raise QueryError {
  let { map, slot, } = self
  match map {
    Every(_) => map.slot_in(moment) == slot
    ScrambleSlots(_) => {
      map.enter(moment, map.slot_in(moment))
      true
    }
    _ => {
      map.enter(moment, slot)
      true
    }
  }
}

///|
/// Nothing comes before it, so it has no cycle on that side.
let first_position : @clock_grid.Position = position(
  @time.Rational::from_int64(-9223372036854775808L),
)

///|
/// The slot that plays at `moment`.
fn TimeMap::slot_in(
  self : TimeMap,
  moment : @clock_grid.Moment,
) -> Int32 raise QueryError {
  let { time, side, .. } = moment
  guard !(side is Before && time.is_at(first_position)) else {
    raise TimeOverflow
  }
  self.slot_at(time, side)
}

///|
/// The boundary `start / total` of the cycle.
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
/// `entered` tells each value the way to the clock of its child.
fn[A] TimeMap::query_into(
  self : TimeMap,
  children : Array[Pat[A]],
  arc : @time.Span,
  result : Array[Event[A]],
  entered : (A, Way) -> A,
) -> Unit raise QueryError {
  // `slot` from `lo` to `hi`, in the segment of `cycle`.
  fn append(
    cycle : Int64,
    slot : Int32,
    lo : @time.Rational,
    hi : @time.Rational,
  ) -> Unit raise QueryError {
    guard self.child_index(slot) is Some(index) else { return }
    let segment = self.segment_at(cycle, slot)
    let way = { map: self, slot, }
    let base = result.length()
    children[index].query_into(
      segment.convert_span(@time.Span(lo, hi), to=Local),
      result,
    )
    for i in base..<result.length() {
      let { whole, part, value, } = result[i]
      result[i] = {
        whole: match whole {
          Some(whole) => Some(segment.convert_span(whole, to=Parent))
          None => None
        },
        part: segment.convert_span(part, to=Parent),
        value: entered(value, way),
      }
    }
  }

  if self is Affine(_) {
    append(0L, 0, arc.start, arc.end)
    return
  }
  let mut lo = arc.start
  while lo < arc.end {
    let at = position(lo)
    let cycle = at.cycle
    let slot = self.slot_at(at, After)
    let end = match self {
      Turns(bounds) => {
        let in_lap = @clock_grid.rotation(cycle, bounds[bounds.length() - 1])
        @time.Rational::from_int64(cycle + bounds[slot + 1] - in_lap)
      }
      _ =>
        match self.step(slot) {
          Some((_, end, total)) if end < total =>
            slot_boundary(cycle, end, total)
          _ => @time.Rational::from_int64(cycle + 1L)
        }
    }
    guard end > lo else { raise TimeOverflow }
    let hi = if end < arc.end { end } else { arc.end }
    append(cycle, slot, lo, hi)
    lo = hi
  }
}
