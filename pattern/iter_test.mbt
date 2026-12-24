///|
fn[A] event_has_onset(ev : @pattern.Event[A]) -> Bool {
  ev.whole is Some(whole) && whole.begin == ev.part.begin
}

///|
test "Pat::iter(1) is identity and preserves period" {
  let base = @pattern.sequence([
    @pattern.Pat::pure("bd"),
    @pattern.Pat::pure("sd"),
    @pattern.Pat::pure("cp"),
    @pattern.Pat::pure("hh"),
  ])
  let rotated = base.iter(@time.CycleCount(1))
  let span = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(3),
  )
  assert_eq(
    rotated.query(span).map(ev => (ev.whole, ev.part, ev.value)),
    base.query(span).map(ev => (ev.whole, ev.part, ev.value)),
  )
  assert_eq(
    rotated.entry_period().map(p => p.cycles()),
    base.entry_period().map(p => p.cycles()),
  )
}

///|
test "Pat::iter rotates left by (k mod n)/n on cycle k, including negative cycles and odd divisors" {
  let pat = @pattern.sequence([
    @pattern.Pat::pure("a"),
    @pattern.Pat::pure("b"),
    @pattern.Pat::pure("c"),
  ]).iter(@time.CycleCount(3))
  assert_eq(
    pat.entry_period().map(p => p.cycles()),
    Some(@time.Rational::from_int(3)),
  )

  let values_at = cycle => {
    let span = @pattern.TimeSpan(
      @time.Rational::from_int(cycle),
      @time.Rational::from_int(cycle + 1),
    )
    pat.query(span).map(ev => ev.value)
  }
  assert_eq(values_at(0), ["a", "b", "c"])
  assert_eq(values_at(1), ["b", "c", "a"])
  assert_eq(values_at(2), ["c", "a", "b"])
  assert_eq(values_at(3), ["a", "b", "c"])
  // Negative cycles use Euclidean remainder ((c % n) + n) % n:
  // -1 mod 3 == 2, -2 mod 3 == 1, -3 mod 3 == 0.
  assert_eq(values_at(-1), ["c", "a", "b"])
  assert_eq(values_at(-2), ["b", "c", "a"])
  assert_eq(values_at(-3), ["a", "b", "c"])
}

///|
test "Pat::iter period is lcm(child_period, n)" {
  let slow2 = @pattern.sequence([
    @pattern.Pat::pure("a"),
    @pattern.Pat::pure("b"),
  ]).slow(@pattern.TimeScale(@time.Rational::from_int(2)))
  assert_eq(
    slow2.iter(@time.CycleCount(3)).entry_period().map(p => p.cycles()),
    Some(@time.Rational::from_int(6)),
  )
  assert_eq(
    slow2.iter(@time.CycleCount(4)).entry_period().map(p => p.cycles()),
    Some(@time.Rational::from_int(4)),
  )
}

///|
test "Pat::iter boundary: notes spanning wrap point, long events, and varying cycles" {
  // 1. Note spanning the wrap point: bd occupies [0, 3/4), sd occupies [3/4, 1).
  let weighted = @pattern.sequence_weighted(
    @pattern.WeightedSlots([
      (@pattern.Pat::pure("bd"), 3),
      (@pattern.Pat::pure("sd"), 1),
    ]),
  ).iter(@time.CycleCount(4))
  let c1 = weighted.query(
    @pattern.TimeSpan(@time.Rational::from_int(1), @time.Rational::from_int(2)),
  )
  // Cycle 1 shifts left by 1/4:
  // - tail of cycle-1 bd: whole [3/4, 3/2), part [1, 3/2), onset = false
  // - sd: whole [3/2, 7/4), part [3/2, 7/4), onset = true
  // - head of cycle-2 bd: whole [7/4, 5/2), part [7/4, 2), onset = true
  assert_eq(c1.length(), 3)
  assert_eq(c1[0].value, "bd")
  assert_eq(
    c1[0].whole,
    Some(@pattern.TimeSpan(@time.Rational(3L, 4L), @time.Rational(3L, 2L))),
  )
  assert_eq(
    c1[0].part,
    @pattern.TimeSpan(@time.Rational::from_int(1), @time.Rational(3L, 2L)),
  )
  assert_false(event_has_onset(c1[0]))

  assert_eq(c1[1].value, "sd")
  assert_eq(
    c1[1].whole,
    Some(@pattern.TimeSpan(@time.Rational(3L, 2L), @time.Rational(7L, 4L))),
  )
  assert_true(event_has_onset(c1[1]))

  assert_eq(c1[2].value, "bd")
  assert_eq(
    c1[2].whole,
    Some(@pattern.TimeSpan(@time.Rational(7L, 4L), @time.Rational(5L, 2L))),
  )
  assert_eq(
    c1[2].part,
    @pattern.TimeSpan(@time.Rational(7L, 4L), @time.Rational::from_int(2)),
  )
  assert_true(event_has_onset(c1[2]))

  // 2. Long event spanning 2 cycles (slow(2)) with iter(4):
  let long_pat = @pattern.Pat::pure("pad")
    .slow(@pattern.TimeScale(@time.Rational::from_int(2)))
    .iter(@time.CycleCount(4))
  let long_c1 = long_pat.query(
    @pattern.TimeSpan(@time.Rational::from_int(1), @time.Rational::from_int(2)),
  )
  // Child queried over [5/4, 9/4):
  // - [5/4, 2) from whole [0, 2) -> mapped whole [-1/4, 7/4), part [1, 7/4), no onset
  // - [2, 9/4) from whole [2, 4) -> mapped whole [7/4, 15/4), part [7/4, 2), onset at 7/4
  assert_eq(long_c1.length(), 2)
  assert_false(event_has_onset(long_c1[0]))
  assert_true(event_has_onset(long_c1[1]))
  assert_eq(
    long_c1[1].whole,
    Some(@pattern.TimeSpan(@time.Rational(7L, 4L), @time.Rational(15L, 4L))),
  )

  // 3. Pattern with different successive cycles (every(2, rev)):
  let varying = @pattern.every(
    @time.CycleCount(2),
    p => p.rev(),
    @pattern.sequence([
      @pattern.Pat::pure("a"),
      @pattern.Pat::pure("b"),
      @pattern.Pat::pure("c"),
      @pattern.Pat::pure("d"),
    ]),
  ).iter(@time.CycleCount(4))
  let sorted_values = cycle => {
    let evs = varying.query(
      @pattern.TimeSpan(
        @time.Rational::from_int(cycle),
        @time.Rational::from_int(cycle + 1),
      ),
    )
    evs.sort_by((a, b) => Compare::compare(a.part.begin, b.part.begin))
    evs.map(ev => ev.value)
  }
  // every(2, rev) applies on even cycles (0, 2, 4...) and leaves odd cycles normal.
  // Cycle 0 (shift 0): child [0, 1) is reversed -> d, c, b, a in time order.
  assert_eq(sorted_values(0), ["d", "c", "b", "a"])
  // Cycle 1 (shift 1/4): child [5/4, 9/4) takes [5/4, 2) of normal cycle 1 (b, c, d)
  // followed by [2, 9/4) of reversed cycle 2 (d).
  assert_eq(sorted_values(1), ["b", "c", "d", "d"])
}

///|
test "Pat::iter whole vs partitioned queries match onset order without duplicates" {
  let pat = @pattern.sequence_weighted(
    @pattern.WeightedSlots([
      (@pattern.Pat::pure("bd"), 3),
      (@pattern.Pat::pure("cp"), 1),
      (@pattern.Pat::pure("hh"), 2),
    ]),
  ).iter(@time.CycleCount(4))

  let full_onsets = pat
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(4),
      ),
    )
    .filter(ev => event_has_onset(ev))
    .map(ev => (ev.whole.unwrap(), ev.value))

  // Partition across cycle boundaries, wrap points, and odd fractions (1/7).
  let step = @time.Rational(1L, 7L)
  let mut cursor = @time.Rational::from_int(0)
  let end_ = @time.Rational::from_int(4)
  let part_onsets : Array[(@pattern.TimeSpan, String)] = []
  while cursor < end_ {
    let next = if cursor + step < end_ { cursor + step } else { end_ }
    for ev in pat.query(@pattern.TimeSpan(cursor, next)) {
      if event_has_onset(ev) {
        part_onsets.push((ev.whole.unwrap(), ev.value))
      }
    }
    cursor = next
  }
  assert_eq(part_onsets, full_onsets)
}

///|
test "PatternDoc::iter shifts continuous control buses consistently with events" {
  let id = s => @identity.PatternNodeId::from_string(s)
  let step = (n : Int32) => {
    @pattern.PatternDoc::pure(
      id=id("note_\{n}"),
      value=@pattern.ControlMap::single(Note, n.to_double()),
    )
  }
  let base = @pattern.PatternDoc::sequence(id=id("seq"), docs=[
    step(0),
    step(1),
    step(2),
    step(3),
  ])
  // Ramp signal: value(t) = frac(t) in [0, 1).
  let ramp = @pattern.PatternDoc::continuous(
    id=id("ramp"),
    key=Gain,
    f=t => t.phase.to_double(),
    signature="ramp",
  )
  let merged = @pattern.PatternDoc::merge_control(
    id=id("merge"),
    left=base,
    right=ramp,
  )
  let rotated = merged.iter(id=id("iter"), cycles=@time.CycleCount(4))
  let snap = rotated.lower()
  // On cycle c, the first onset at t = c maps to child time c + (c mod 4)/4,
  // so the continuous ramp bus shifts in lockstep with the rotated events.
  for (cycle, expected) in [(0, 0.0), (1, 0.25), (2, 0.5), (3, 0.75), (4, 0.0)] {
    let evs = snap
      .pat()
      .query(
        @pattern.TimeSpan(
          @time.Rational::from_int(cycle),
          @time.Rational::from_int(cycle + 1),
        ),
      )
    assert_eq(evs.length(), 4)
    let gain = evs[0].value.get(Gain).unwrap()
    assert_true((gain - expected).abs() < 1.0e-12)
  }
}
