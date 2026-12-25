///|
fn assert_events_eq(
  actual : Array[@pattern.Event[@pattern.ControlMap]],
  expected : Array[@pattern.Event[@pattern.ControlMap]],
) -> Unit raise {
  assert_eq(actual.length(), expected.length())
  for i in 0..<actual.length() {
    assert_eq(actual[i].whole, expected[i].whole)
    assert_eq(actual[i].part, expected[i].part)
    assert_eq(actual[i].value.entries(), expected[i].value.entries())
  }
}

///|
test "Pat::query_into matches Pat::query across complex nested combinators and buffer reuse" {
  let fast2 = @pattern.TimeScale(@time.Rational(2L, 1L))
  let slow3 = @pattern.TimeScale(@time.Rational(3L, 1L))
  let euclid38 = @rhythm.Rhythm::euclid(pulses=3, steps=8, rotation=1)
  let deg35 = @pattern.Probability(0.35)
  let every2 = @time.CycleCount(2)
  let weighted_slots = @pattern.WeightedSlots([
    (@pattern.control(@control.Control::Note, 60.0), 1),
    (@pattern.control(@control.Control::Note, 64.0), 2),
    (@pattern.control(@control.Control::Note, 67.0), 1),
  ])

  let melody = @pattern.sequence_weighted(weighted_slots).jux(p => p.rev())
  let pulse = @pattern.control(@control.Control::Note, 36.0)
    .euclid(euclid38)
    .degrade_by(deg35, seed=7)
    .fast(fast2)
  let modulated = @pattern.every(
    every2,
    p => p.fast(fast2),
    @pattern.sequence([
      @pattern.control(@control.Control::Note, 72.0),
      @pattern.control(@control.Control::Note, 76.0),
    ]),
  ).slow(slow3)
  let filtered = @pattern.sequence([
    @pattern.control(@control.Control::Gain, 0.2),
    @pattern.control(@control.Control::Gain, 0.8),
  ]).filter_map(cm => {
    match cm.get(@control.Control::Gain) {
      Some(g) if g >= 0.5 => Some(cm.set(@control.Control::Pan, 0.25))
      _ => None
    }
  })
  let selected = @pattern.stack([
    @pattern.control(@control.Control::Note, 48.0),
    @pattern.control(@control.Control::Gain, 0.9),
  ]).select_control(@control.Control::Note, value=48.0)
  let cont = @pattern.continuous(@control.Control::LowpassCutoff, t => {
    200.0 + t.to_double() * 100.0
  })

  let complex = @pattern.stack([
    melody, pulse, modulated, filtered, selected, cont,
  ])

  let arcs : Array[@time.Span] = [
    @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 1L)),
    @time.Span(@time.Rational(1L, 8L), @time.Rational(3L, 8L)),
    @time.Span(@time.Rational(5L, 6L), @time.Rational(7L, 3L)),
    @time.Span(@time.Rational(-3L, 2L), @time.Rational(1L, 2L)),
    @time.Span(@time.Rational(2L, 1L), @time.Rational(2L, 1L)),
  ]

  // 1. Reuse a single cleared output buffer across all arcs.
  let reused : Array[@pattern.Event[@pattern.ControlMap]] = []
  for arc in arcs {
    reused.clear()
    complex.query_into(arc, reused)
    let expected = complex.query(arc)
    assert_events_eq(reused, expected)
  }

  // 2. Append onto a non-empty buffer to verify in-place compaction preserves prefix.
  let sentinel = @pattern.control(@control.Control::Gain, 0.123).query(
      @time.Span(@time.Rational(-99L, 1L), @time.Rational(-98L, 1L)),
    )[0]
  for arc in arcs {
    reused.clear()
    reused.push(sentinel)
    complex.query_into(arc, reused)
    let expected = complex.query(arc)
    assert_eq(reused.length(), expected.length() + 1)
    assert_eq(reused[0].whole, sentinel.whole)
    assert_eq(reused[0].part, sentinel.part)
    assert_eq(reused[0].value, sentinel.value)
    for i in 0..<expected.length() {
      assert_eq(reused[i + 1].whole, expected[i].whole)
      assert_eq(reused[i + 1].part, expected[i].part)
      assert_eq(reused[i + 1].value, expected[i].value)
    }
  }
}

///|
test "Shared DAG nodes and re-entrant queries preserve per-node scratch frames" {
  // 1. Shared DAG reuse across stack, fast, every, and jux (merge_control_kernel).
  let fast2 = @pattern.TimeScale(@time.Rational(2L, 1L))
  let every2 = @time.CycleCount(2)
  let shared = @pattern.sequence([
    @pattern.control(@control.Control::Note, 60.0),
    @pattern.control(@control.Control::Note, 64.0),
  ]).jux(q => q.rev())
  let dag = @pattern.stack([
    shared,
    shared,
    shared.fast(fast2),
    @pattern.every(every2, q => q.rev(), shared),
  ])
  let arcs : Array[@time.Span] = [
    @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 1L)),
    @time.Span(@time.Rational(1L, 4L), @time.Rational(5L, 4L)),
    @time.Span(@time.Rational(1L, 1L), @time.Rational(3L, 1L)),
  ]
  let buf : Array[@pattern.Event[@pattern.ControlMap]] = []
  for arc in arcs {
    buf.clear()
    dag.query_into(arc, buf)
    assert_events_eq(buf, dag.query(arc))
  }

  // 2. True re-entrancy into merge_control_kernel (via Pat::from_query).
  let outer_ref : Ref[@pattern.Pat[@pattern.ControlMap]?] = { val: None, }
  let half = @time.Rational(1L, 2L)
  let base_note = @pattern.control(@control.Control::Note, 60.0)
  let recursive_leaf = @pattern.Pat::from_query(arc => {
    let evs = base_note.query(arc)
    // Re-enter the enclosing `jux` pattern once when querying the full cycle.
    if arc.start == @time.Rational(0L, 1L) && arc.end == @time.Rational(1L, 1L) {
      if outer_ref.val is Some(outer_pat) {
        let nested = outer_pat.query(@time.Span(@time.Rational(0L, 1L), half))
        for nev in nested {
          evs.push(nev)
        }
      }
    }
    evs
  })
  let wrapped = recursive_leaf.jux(q => q)
  outer_ref.val = Some(wrapped)
  let out : Array[@pattern.Event[@pattern.ControlMap]] = []
  wrapped.query_into(
    @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 1L)),
    out,
  )
  // Left + right each emit 1 own event + 2 nested events from the re-entrant query.
  assert_eq(out.length(), 6)
  // Both left (pan -1.0) and right (pan 1.0) outer events must preserve their pan values.
  let mut saw_left = false
  let mut saw_right = false
  for ev in out {
    if ev.part == @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 1L)) {
      if ev.value.get(@control.Control::Pan) == Some(-1.0) {
        saw_left = true
      }
      if ev.value.get(@control.Control::Pan) == Some(1.0) {
        saw_right = true
      }
    }
  }
  assert_true(saw_left)
  assert_true(saw_right)
}
