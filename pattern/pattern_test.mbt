///|
fn scale(num : Int64, den : Int64) -> @pattern.TimeScale {
  try! @pattern.TimeScale(@time.Rational(num, den))
}

///|
fn times(count : Int64) -> @pattern.TimeScale {
  scale(count, 1L)
}

///|
fn cycle_count(count : Int32) -> @time.CycleCount {
  try! @time.CycleCount(count)
}

///|
fn rhythm(
  pulses : Int32,
  steps : Int32,
  rotation~ : Int32 = 0,
) -> @rhythm.Rhythm {
  try! @rhythm.Rhythm::euclid(pulses~, steps~, rotation~)
}

///|
fn chance(value : Double) -> @pattern.Probability {
  try! @pattern.Probability(value)
}

///|
fn[A] weighted(slots : Array[(A, Int32)]) -> @pattern.WeightedSlots[A] {
  try! @pattern.WeightedSlots(slots)
}

///|
test "silence produces 0 events" {
  let p : @pattern.Pat[Int32] = @pattern.Pat::silence()
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="0")
}

///|
test "silence over multi-cycle produces 0 events" {
  let p : @pattern.Pat[Int32] = @pattern.Pat::silence()
  let events = p.query(span(0, 1, 4, 1))
  inspect(events.length(), content="0")
}

///|
test "pure produces 1 event per cycle for single cycle query" {
  let p = @pattern.Pat::pure(42)
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="1")
  inspect(events[0].value, content="42")
}

///|
test "pure: event whole spans full cycle [0,1)" {
  let p = @pattern.Pat::pure(42)
  let events = p.query(span(0, 1, 1, 1))
  match events[0].whole {
    Some(whole) =>
      inspect(
        whole,
        content=(
          #|[0, 1)
        ),
      )
    None => abort("expected whole")
  }
}

///|
test "pure: event part equals query arc when arc is within cycle" {
  let p = @pattern.Pat::pure(42)
  let events = p.query(span(0, 1, 1, 1))
  inspect(
    events[0].part,
    content=(
      #|[0, 1)
    ),
  )
}

///|
test "pure multi-cycle [0,3) produces 3 events" {
  let p = @pattern.Pat::pure(42)
  let events = p.query(span(0, 1, 3, 1))
  inspect(events.length(), content="3")
}

///|
test "pure slices part to query arc: query [1/4, 3/4)" {
  let p = @pattern.Pat::pure(42)
  let events = p.query(span(1, 4, 3, 4))
  inspect(events.length(), content="1")
  // part should be clipped to [1/4, 3/4)
  inspect(
    events[0].part,
    content=(
      #|[1/4, 3/4)
    ),
  )
  // whole is still full cycle [0, 1)
  match events[0].whole {
    Some(whole) =>
      inspect(
        whole,
        content=(
          #|[0, 1)
        ),
      )
    None => abort("expected whole")
  }
}

///|
test "pure slices part across cycle boundary: query [3/4, 5/4)" {
  let p = @pattern.Pat::pure(42)
  let events = p.query(span(3, 4, 5, 4))
  inspect(events.length(), content="2")
  // first event: part = [3/4, 1), whole = [0, 1)
  inspect(
    events[0].part,
    content=(
      #|[3/4, 1)
    ),
  )
  // second event: part = [1, 5/4), whole = [1, 2)
  inspect(
    events[1].part,
    content=(
      #|[1, 5/4)
    ),
  )
}

///|
test "fast(2) produces 2 events per cycle with correct part spans" {
  let p = @pattern.Pat::pure(42).fast(scale(2, 1))
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  // first event part: [0, 1/2)
  inspect(
    events[0].part,
    content=(
      #|[0, 1/2)
    ),
  )
  // second event part: [1/2, 1)
  inspect(
    events[1].part,
    content=(
      #|[1/2, 1)
    ),
  )
}

///|
test "fast(2) transforms whole correctly (half-cycle each)" {
  let p = @pattern.Pat::pure(42).fast(scale(2, 1))
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  match events[0].whole {
    Some(w) =>
      inspect(
        w,
        content=(
          #|[0, 1/2)
        ),
      )
    None => abort("expected whole for event 0")
  }
  match events[1].whole {
    Some(w) =>
      inspect(
        w,
        content=(
          #|[1/2, 1)
        ),
      )
    None => abort("expected whole for event 1")
  }
}

///|
test "slow(2) halves events: 1 event per cycle, whole spans 2 cycles" {
  let p = @pattern.Pat::pure(42).slow(scale(2, 1))
  // Query cycle 0: the event's whole should span [0, 2)
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="1")
  match events[0].whole {
    Some(w) =>
      inspect(
        w,
        content=(
          #|[0, 2)
        ),
      )
    None => abort("expected whole")
  }
}

///|
test "rev of fast(2) mirrors the two events" {
  let p = @pattern.Pat::pure(42).fast(scale(2, 1)).rev()
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  // After rev, the first event should be [1/2, 1) and second [0, 1/2)
  inspect(
    events[0].part,
    content=(
      #|[1/2, 1)
    ),
  )
  inspect(
    events[1].part,
    content=(
      #|[0, 1/2)
    ),
  )
}

///|
#derive(Debug)
priv struct RevCycles(Int32)

///|
impl @cqc.Arbitrary for RevCycles with fn arbitrary(size, rs) {
  @cqc.int_range(2, 5, inclusive=true).map(n => RevCycles(n)).run(size, rs)
}

///|
impl @cqc.Shrink for RevCycles with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 2).map(d => RevCycles(2 + d))
}

///|
#derive(Debug)
priv struct RevPerCycle(Int32)

///|
impl @cqc.Arbitrary for RevPerCycle with fn arbitrary(size, rs) {
  @cqc.int_range(2, 4, inclusive=true).map(n => RevPerCycle(n)).run(size, rs)
}

///|
impl @cqc.Shrink for RevPerCycle with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 2).map(d => RevPerCycle(2 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct MultiCycleRevCase {
  cycles : RevCycles
  per_cycle : RevPerCycle
}

///|
#derive(Debug)
priv struct SmallScale {
  num : Int32
  den : Int32
}

///|
impl @feat.Enumerable for SmallScale with fn enumerate() {
  let items : Array[SmallScale] = []
  for num in 1..<=7 {
    for den in 1..<=5 {
      items.push(SmallScale::{ num, den, })
    }
  }
  @feat.finite(@list.List(items))
}

///|
test "rev of a pattern longer than one cycle reverses each of its cycles" {
  @cqc.check(
    (c : MultiCycleRevCase) => {
      let cycles = c.cycles.0
      let per_cycle = c.per_cycle.0
      let total = cycles * per_cycle
      let pats = Array::makei(total, i => @pattern.Pat::pure(i + 1))
      let base = @pattern.sequence(pats).slow(scale(cycles.to_int64(), 1L))
      let rev_events = base.rev().query(span(0, 1, cycles, 1))
      rev_events.sort_by((a, b) => Compare::compare(a.part.start, b.part.start))
      let expected : Array[Int32] = []
      for cyc in 0..<cycles {
        for j in 0..<per_cycle {
          expected.push(cyc * per_cycle + (per_cycle - j))
        }
      }
      @debug.assert_eq(rev_events.map(e => e.value), expected)
      let roundtrip = base.rev().rev().query(span(0, 1, cycles, 1))
      roundtrip.sort_by((a, b) => Compare::compare(a.part.start, b.part.start))
      @debug.assert_eq(
        roundtrip.map(e => e.value),
        Array::makei(total, i => i + 1),
      )
      true
    },
    observe=c => [@cqc.classify(c.cycles.0 >= 4, "4+ cycles")],
    count=40,
  )
}

///|
test "rev and sequences repeat after a whole number of cycles" {
  @feat.small_check_error(
    (sc : SmallScale) => {
      let p = @pattern.Pat::pure(1).slow(
        scale(sc.num.to_int64(), sc.den.to_int64()),
      )
      let period = r(sc.num, sc.den)
      // rev and sequence lift fractional periods to whole cycles (lcm(period, 1)).
      let expected_whole = Some(period.lcm(r(1, 1))) catch { _ => None }
      @debug.assert_eq(p.rev().period().map(x => x.cycles()), expected_whole)
      @debug.assert_eq(
        @pattern.sequence([p, @pattern.Pat::pure(2)])
        .period()
        .map(x => x.cycles()),
        expected_whole,
      )
      @debug.assert_eq(
        @pattern.sequence_weighted(weighted([(p, 2)]))
        .period()
        .map(x => x.cycles()),
        expected_whole,
      )
      // Stack repeats with lcm of its members without forcing whole cycles.
      let half_p = @pattern.Pat::pure(2).slow(
        scale(sc.num.to_int64(), (sc.den * 2).to_int64()),
      )
      @debug.assert_eq(
        @pattern.stack([p, half_p]).period().map(x => x.cycles()),
        Some(period),
      )
    },
    max_size=35,
  )
}

///|
test "TimeScale rejects zero and negative factors" {
  assert_true(
    (Ok(@pattern.TimeScale(r(0, 1))) catch { e => Err(e) })
    is Err(InvalidTimeScale(_)),
  )
  assert_true(
    (Ok(@pattern.TimeScale(r(-2, 1))) catch { e => Err(e) })
    is Err(InvalidTimeScale(_)),
  )
}

///|
test "sequence([pure(1), pure(2), pure(3)]) produces 3 events at thirds" {
  let p = @pattern.sequence([
    @pattern.Pat::pure(1),
    @pattern.Pat::pure(2),
    @pattern.Pat::pure(3),
  ])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="3")
  // Event 0: value=1, part=[0, 1/3)
  inspect(events[0].value, content="1")
  inspect(
    events[0].part,
    content=(
      #|[0, 1/3)
    ),
  )
  // Event 1: value=2, part=[1/3, 2/3)
  inspect(events[1].value, content="2")
  inspect(
    events[1].part,
    content=(
      #|[1/3, 2/3)
    ),
  )
  // Event 2: value=3, part=[2/3, 1)
  inspect(events[2].value, content="3")
  inspect(
    events[2].part,
    content=(
      #|[2/3, 1)
    ),
  )
}

///|
test "sequence with silence creates rest (2 events from 3 slots)" {
  let p = @pattern.sequence([
    @pattern.Pat::pure(1),
    @pattern.Pat::silence(),
    @pattern.Pat::pure(3),
  ])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  inspect(events[0].value, content="1")
  inspect(events[1].value, content="3")
}

///|
test "stack merges events from all patterns" {
  let p = @pattern.stack([@pattern.Pat::pure(1), @pattern.Pat::pure(2)])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="2")
}

///|
test "every(2, fast(2), pat): cycle 0 gets 2 events, cycle 1 gets 1" {
  let pat = @pattern.Pat::pure(42)
  let p = @pattern.every(cycle_count(2), fn(x) { x.fast(scale(2, 1)) }, pat)
  // Cycle 0: every fires, so fast(2) applied → 2 events
  let events0 = p.query(span(0, 1, 1, 1))
  inspect(events0.length(), content="2")
  // Cycle 1: every does not fire, so plain pat → 1 event
  let events1 = p.query(span(1, 1, 2, 1))
  inspect(events1.length(), content="1")
}

///|
test "empty sequence produces 0 events" {
  let p : @pattern.Pat[Int32] = @pattern.sequence([])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="0")
}

///|
test "WeightedSlots rejects empty, out-of-range, and oversized weights" {
  let p = @pattern.Pat::pure(1)
  assert_true(
    (Ok(@pattern.WeightedSlots(([] : Array[(@pattern.Pat[Int32], Int32)]))) catch {
      e => Err(e)
    })
    is Err(EmptySlots),
  )
  assert_true(
    (Ok(@pattern.WeightedSlots([(p, 0)])) catch { e => Err(e) })
    is Err(InvalidWeight(InvalidSlotWeight(0))),
  )
  assert_true(
    (Ok(@pattern.WeightedSlots([(p, 17)])) catch { e => Err(e) })
    is Err(InvalidWeight(InvalidSlotWeight(17))),
  )
  assert_true(
    (Ok(@pattern.WeightedSlots(Array::make(17, (p, 16)))) catch { e => Err(e) })
    is Err(TotalWeightExceeded(_)),
  )
  assert_true(
    (Ok(@pattern.WeightedSlots(Array::make(16, (p, 16)))) catch { e => Err(e) })
    is Ok(_),
  )
}

///|
test "Pat::from_query and Pat::continuous propagate optional period" {
  let one = @pattern.Period::one()
  let two = @pattern.Period::whole(@time.CycleCount(2))
  let base = @pattern.Pat::pure(1)

  let fq_unbounded = @pattern.Pat::from_query(arc => base.query(arc))
  assert_false(fq_unbounded.repeats_every_cycle())
  assert_eq(fq_unbounded.period(), Some(one))

  let fq_one = @pattern.Pat::from_query(arc => base.query(arc), period=one)
  assert_true(fq_one.repeats_every_cycle())
  assert_eq(fq_one.period(), Some(one))

  let fq_two = @pattern.Pat::from_query(arc => base.query(arc), period=two)
  assert_false(fq_two.repeats_every_cycle())
  assert_eq(fq_two.period(), Some(two))

  let cont_unbounded = @pattern.Pat::continuous(t => t.to_double())
  assert_false(cont_unbounded.repeats_every_cycle())
  assert_eq(cont_unbounded.period(), Some(one))

  let cont_one = @pattern.Pat::continuous(t => t.phase.to_double(), period=one)
  assert_true(cont_one.repeats_every_cycle())
  assert_eq(cont_one.period(), Some(one))

  let cont_two = @pattern.Pat::continuous(t => t.phase.to_double(), period=two)
  assert_false(cont_two.repeats_every_cycle())
  assert_eq(cont_two.period(), Some(two))
}
