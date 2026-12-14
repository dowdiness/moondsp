///|
test "sequence: empty array produces silence (0 events)" {
  let p : @pattern.Pat[Int32] = @pattern.sequence([])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="0")
}

///|
test "sequence: single pattern produces 1 event compressed to full cycle" {
  let p = @pattern.sequence([@pattern.Pat::pure(99)])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="1")
  inspect(events[0].value, content="99")
  // whole should span [0, 1) — the single slot is the entire cycle
  inspect(
    events[0].part,
    content=(
      #|{ begin: { num: 0, den: 1 }, end_: { num: 1, den: 1 } }
    ),
  )
}

///|
test "sequence: 3 patterns produce 3 events with correct values and thirds" {
  let p = @pattern.sequence([
    @pattern.Pat::pure(10),
    @pattern.Pat::pure(20),
    @pattern.Pat::pure(30),
  ])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="3")
  inspect(events[0].value, content="10")
  inspect(events[1].value, content="20")
  inspect(events[2].value, content="30")
  // part spans: [0, 1/3), [1/3, 2/3), [2/3, 1)
  inspect(
    events[0].part,
    content=(
      #|{ begin: { num: 0, den: 1 }, end_: { num: 1, den: 3 } }
    ),
  )
  inspect(
    events[1].part,
    content=(
      #|{ begin: { num: 1, den: 3 }, end_: { num: 2, den: 3 } }
    ),
  )
  inspect(
    events[2].part,
    content=(
      #|{ begin: { num: 2, den: 3 }, end_: { num: 1, den: 1 } }
    ),
  )
}

///|
test "sequence: multi-cycle query [0, 2) doubles event count" {
  let p = @pattern.sequence([@pattern.Pat::pure(1), @pattern.Pat::pure(2)])
  let events = p.query(span(0, 1, 2, 1))
  // 2 events per cycle * 2 cycles = 4
  inspect(events.length(), content="4")
  // Cycle 0: values 1, 2
  inspect(events[0].value, content="1")
  inspect(events[1].value, content="2")
  // Cycle 1: values 1, 2 again
  inspect(events[2].value, content="1")
  inspect(events[3].value, content="2")
}

///|
test "sequence: nested slots preserve negative fractional clips across queries" {
  let p = @pattern.sequence([
    @pattern.sequence([@pattern.Pat::pure(1), @pattern.Pat::pure(2)]),
    @pattern.Pat::pure(3),
  ])
  assert_eq(
    p
    .query(span(-5, 8, 3, 8))
    .map(event => (event.whole.unwrap(), event.part, event.value)),
    [
      (span(-3, 4, -1, 2), span(-5, 8, -1, 2), 2),
      (span(-1, 2, 0, 1), span(-1, 2, 0, 1), 3),
      (span(0, 1, 1, 4), span(0, 1, 1, 4), 1),
      (span(1, 4, 1, 2), span(1, 4, 3, 8), 2),
    ],
  )
  assert_eq(
    p
    .query(span(-1, 2, 0, 1))
    .map(event => (event.whole.unwrap(), event.part, event.value)),
    [(span(-1, 2, 0, 1), span(-1, 2, 0, 1), 3)],
  )
}

///|
test "stack: empty array produces silence (0 events)" {
  let p : @pattern.Pat[Int32] = @pattern.stack([])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="0")
}

///|
test "stack: 2 patterns produce 2 events per cycle (parallel)" {
  let p = @pattern.stack([@pattern.Pat::pure(1), @pattern.Pat::pure(2)])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="2")
  inspect(events[0].value, content="1")
  inspect(events[1].value, content="2")
}

///|
test "stack: 3 patterns produce 3 events per cycle" {
  let p = @pattern.stack([
    @pattern.Pat::pure(10),
    @pattern.Pat::pure(20),
    @pattern.Pat::pure(30),
  ])
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="3")
  inspect(events[0].value, content="10")
  inspect(events[1].value, content="20")
  inspect(events[2].value, content="30")
}

///|
test "every: n=1 always applies f (doubles events every cycle)" {
  let pat = @pattern.Pat::pure(42)
  let p = @pattern.every(cycle_count(1), fn(x) { x.fast(scale(2, 1)) }, pat)
  // Cycle 0: f applied → 2 events
  let events0 = p.query(span(0, 1, 1, 1))
  inspect(events0.length(), content="2")
  // Cycle 1: f applied → 2 events
  let events1 = p.query(span(1, 1, 2, 1))
  inspect(events1.length(), content="2")
}

///|
test "every: n=3 applies f on cycle 0 but not on cycles 1 and 2" {
  let pat = @pattern.Pat::pure(42)
  let p = @pattern.every(cycle_count(3), fn(x) { x.fast(scale(2, 1)) }, pat)
  // Cycle 0: f applied → 2 events
  let events0 = p.query(span(0, 1, 1, 1))
  inspect(events0.length(), content="2")
  // Cycle 1: no f → 1 event
  let events1 = p.query(span(1, 1, 2, 1))
  inspect(events1.length(), content="1")
  // Cycle 2: no f → 1 event
  let events2 = p.query(span(2, 1, 3, 1))
  inspect(events2.length(), content="1")
}

///|
test "filter_map: keeps matching events with transformed value" {
  // sequence of 3 values, filter_map keeps only even numbers doubled
  let p = @pattern.sequence([
    @pattern.Pat::pure(2),
    @pattern.Pat::pure(3),
    @pattern.Pat::pure(4),
  ])
  let filtered = p.filter_map(fn(x) {
    if x % 2 == 0 {
      Some(x * 2)
    } else {
      None
    }
  })
  let events = filtered.query(span(0, 1, 1, 1))
  // Only 2 and 4 pass the filter → 2 events
  inspect(events.length(), content="2")
  inspect(events[0].value, content="4")
  inspect(events[1].value, content="8")
}

///|
test "filter_map: removes all non-matching events" {
  let p = @pattern.Pat::pure(1)
  let filtered = p.filter_map(fn(_x) { None })
  let events = filtered.query(span(0, 1, 1, 1))
  inspect(events.length(), content="0")
}

///|
test "filter_map: on silence returns empty" {
  let p : @pattern.Pat[Int32] = @pattern.Pat::silence()
  let filtered = p.filter_map(fn(x) { Some(x + 1) })
  let events = filtered.query(span(0, 1, 1, 1))
  inspect(events.length(), content="0")
}

///|
test "euclid: (3,8) tresillo — 3 pulses at steps 0, 3, 6" {
  let pat = @pattern.Pat::pure(1)
  let p = pat.euclid(rhythm(3, 8))
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="3")
  // Hits at slots 0, 3, 6 of 8 → parts [0,1/8), [3/8,1/2), [3/4,7/8)
  inspect(
    events[0].part,
    content=(
      #|{ begin: { num: 0, den: 1 }, end_: { num: 1, den: 8 } }
    ),
  )
  inspect(
    events[1].part,
    content=(
      #|{ begin: { num: 3, den: 8 }, end_: { num: 1, den: 2 } }
    ),
  )
  inspect(
    events[2].part,
    content=(
      #|{ begin: { num: 3, den: 4 }, end_: { num: 7, den: 8 } }
    ),
  )
}

///|
test "euclid: (5,8) cinquillo — 5 pulses at steps 0, 2, 3, 5, 6" {
  let p = @pattern.Pat::pure(1).euclid(rhythm(5, 8))
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="5")
  // Verify slot positions: 0, 2, 3, 5, 6 (each slot is 1/8)
  inspect(
    events[0].part,
    content=(
      #|{ begin: { num: 0, den: 1 }, end_: { num: 1, den: 8 } }
    ),
  )
  inspect(
    events[1].part,
    content=(
      #|{ begin: { num: 1, den: 4 }, end_: { num: 3, den: 8 } }
    ),
  )
  inspect(
    events[2].part,
    content=(
      #|{ begin: { num: 3, den: 8 }, end_: { num: 1, den: 2 } }
    ),
  )
  inspect(
    events[3].part,
    content=(
      #|{ begin: { num: 5, den: 8 }, end_: { num: 3, den: 4 } }
    ),
  )
  inspect(
    events[4].part,
    content=(
      #|{ begin: { num: 3, den: 4 }, end_: { num: 7, den: 8 } }
    ),
  )
}

///|
test "euclid: rotation=1 shifts (3,8) pulses left by one slot" {
  let p = @pattern.Pat::pure(1).euclid(rhythm(3, 8, rotation=1))
  let events = p.query(span(0, 1, 1, 1))
  inspect(events.length(), content="3")
  // Original tresillo: hits at 0,3,6
  // Left-rotate by 1 → hits at -1,2,5 → wrapped: 7,2,5 → sorted by time: 2,5,7
  inspect(
    events[0].part,
    content=(
      #|{ begin: { num: 1, den: 4 }, end_: { num: 3, den: 8 } }
    ),
  )
  inspect(
    events[1].part,
    content=(
      #|{ begin: { num: 5, den: 8 }, end_: { num: 3, den: 4 } }
    ),
  )
  inspect(
    events[2].part,
    content=(
      #|{ begin: { num: 7, den: 8 }, end_: { num: 1, den: 1 } }
    ),
  )
}

///|
test "euclid: k>=n produces n pulses (every slot)" {
  let p = @pattern.Pat::pure(1).euclid(rhythm(8, 8))
  inspect(p.query(span(0, 1, 1, 1)).length(), content="8")
  let p2 = @pattern.Pat::pure(1).euclid(rhythm(10, 8))
  inspect(p2.query(span(0, 1, 1, 1)).length(), content="8")
}

///|
test "EuclidRhythm::new rejects rhythms without pulses or steps" {
  assert_eq(@pattern.EuclidRhythm::new(pulses=0, steps=8), None)
  assert_eq(@pattern.EuclidRhythm::new(pulses=-3, steps=8), None)
  assert_eq(@pattern.EuclidRhythm::new(pulses=3, steps=0), None)
}

///|
test "euclid: rotation wraps modulo n (rotation=8 same as 0)" {
  let pa = @pattern.Pat::pure(1).euclid(rhythm(3, 8))
  let pb = @pattern.Pat::pure(1).euclid(rhythm(3, 8, rotation=8))
  let ea = pa.query(span(0, 1, 1, 1))
  let eb = pb.query(span(0, 1, 1, 1))
  inspect(ea.length() == eb.length(), content="true")
  for i in 0..<ea.length() {
    inspect(ea[i].part == eb[i].part, content="true")
  }
}

///|
test "degrade_by(0.0) keeps every event" {
  let p = @pattern.sequence([
    @pattern.Pat::pure(1),
    @pattern.Pat::pure(2),
    @pattern.Pat::pure(3),
    @pattern.Pat::pure(4),
  ])
  let d = p.degrade_by(chance(0.0))
  inspect(d.query(span(0, 1, 1, 1)).length(), content="4")
}

///|
test "degrade_by(1.0) drops every event (silence)" {
  let p = @pattern.sequence([
    @pattern.Pat::pure(1),
    @pattern.Pat::pure(2),
    @pattern.Pat::pure(3),
    @pattern.Pat::pure(4),
  ])
  let d = p.degrade_by(chance(1.0))
  inspect(d.query(span(0, 1, 1, 1)).length(), content="0")
}

///|
test "degrade_by is deterministic — same query yields same result" {
  let p = @pattern.sequence([
    @pattern.Pat::pure(1),
    @pattern.Pat::pure(2),
    @pattern.Pat::pure(3),
    @pattern.Pat::pure(4),
    @pattern.Pat::pure(5),
    @pattern.Pat::pure(6),
    @pattern.Pat::pure(7),
    @pattern.Pat::pure(8),
  ])
  let d = p.degrade_by(chance(0.5))
  let a = d.query(span(0, 1, 1, 1))
  let b = d.query(span(0, 1, 1, 1))
  inspect(a.length() == b.length(), content="true")
  for i in 0..<a.length() {
    inspect(a[i].value == b[i].value, content="true")
  }
}

///|
test "degrade_by(0.5) drops some but not all events from 32-event pattern" {
  let pats : Array[@pattern.Pat[Int32]] = []
  for i in 0..<32 {
    pats.push(@pattern.Pat::pure(i))
  }
  let p = @pattern.sequence(pats)
  let d = p.degrade_by(chance(0.5))
  let kept = d.query(span(0, 1, 1, 1)).length()
  inspect(kept > 0 && kept < 32, content="true")
}

///|
test "degrade_by: split-arc query equivalent to single full-arc query" {
  // Worklet shape: the audio thread queries half-cycles, not full cycles.
  // Drop decisions must be identical whether we query [0,1) once or
  // [0,1/2) + [1/2,1). A different keying scheme (e.g. arc-begin based)
  // would diverge here.
  let pats : Array[@pattern.Pat[Int32]] = []
  for i in 0..<8 {
    pats.push(@pattern.Pat::pure(i))
  }
  let p = @pattern.sequence(pats).degrade_by(chance(0.5))
  let full = p.query(span(0, 1, 1, 1))
  let first_half = p.query(span(0, 1, 1, 2))
  let second_half = p.query(span(1, 2, 1, 1))
  inspect(
    first_half.length() + second_half.length() == full.length(),
    content="true",
  )
  // Values that survived in the full query must also survive in the
  // corresponding half — pin the union to the full set.
  let mut idx = 0
  for ev in first_half {
    inspect(ev.value == full[idx].value, content="true")
    idx += 1
  }
  for ev in second_half {
    inspect(ev.value == full[idx].value, content="true")
    idx += 1
  }
}

///|
test "every(2, rev) on sequence — cycle 0 timing reversed, cycle 1 not" {
  // Pat::rev mirrors event *timing*, not array order. So we check the
  // part.begin of the first array element: under rev cycle 0, the first
  // element's slot moves from [0, 1/3) to [2/3, 1).
  let p = @pattern.sequence([
    @pattern.Pat::pure(36),
    @pattern.Pat::pure(38),
    @pattern.Pat::pure(42),
  ])
  let p2 = @pattern.every(cycle_count(2), fn(x) { x.rev() }, p)
  let cyc0 = p2.query(span(0, 1, 1, 1))
  inspect(cyc0.length(), content="3")
  inspect(
    cyc0[0].part,
    content=(
      #|{ begin: { num: 2, den: 3 }, end_: { num: 1, den: 1 } }
    ),
  )
  // Cycle 1: every does not fire — value 36 returns to slot [1, 4/3).
  let cyc1 = p2.query(span(1, 1, 2, 1))
  inspect(
    cyc1[0].part,
    content=(
      #|{ begin: { num: 1, den: 1 }, end_: { num: 4, den: 3 } }
    ),
  )
}

///|
test "Probability::new rejects values outside [0,1]" {
  assert_eq(@pattern.Probability::new(-0.5), None)
  assert_eq(@pattern.Probability::new(2.0), None)
}

///|
test "filter_map: preserves event timing (whole and part spans unchanged)" {
  let p = @pattern.Pat::pure(42)
  let filtered = p.filter_map(fn(x) { Some(x + 1) })
  let events = filtered.query(span(0, 1, 1, 1))
  inspect(events.length(), content="1")
  inspect(events[0].value, content="43")
  // whole should be [0, 1)
  debug_inspect(
    events[0].whole,
    content=(
      #|Some({ begin: { num: 0, den: 1 }, end_: { num: 1, den: 1 } })
    ),
  )
  // part should be [0, 1)
  inspect(
    events[0].part,
    content=(
      #|{ begin: { num: 0, den: 1 }, end_: { num: 1, den: 1 } }
    ),
  )
}

///|
test "EuclidRhythm::new normalizes rotation without Int32 overflow" {
  let max_steps = 2147483647
  let min_rot = -2147483648
  match @pattern.EuclidRhythm::new(pulses=1, steps=max_steps, rotation=1) {
    Some(r) => {
      assert_eq(r.pulses(), 1)
      assert_eq(r.steps(), max_steps)
      assert_eq(r.rotation(), 1)
    }
    None => fail("expected Some for max_steps with rotation=1")
  }
  match @pattern.EuclidRhythm::new(pulses=1, steps=max_steps, rotation=-1) {
    Some(r) => assert_eq(r.rotation(), max_steps - 1)
    None => fail("expected Some for max_steps with rotation=-1")
  }
  match
    @pattern.EuclidRhythm::new(pulses=1, steps=max_steps, rotation=min_rot) {
    Some(r) => assert_eq(r.rotation(), max_steps - 1)
    None => fail("expected Some for max_steps with rotation=Int32::min_value")
  }
  match @pattern.EuclidRhythm::new(pulses=1, steps=1, rotation=min_rot) {
    Some(r) => assert_eq(r.rotation(), 0)
    None => fail("expected Some for steps=1 with rotation=Int32::min_value")
  }
  // Negative rotation wraps identically to positive equivalent in onsets()
  let pa = @pattern.Pat::pure(1).euclid(rhythm(3, 8, rotation=-1))
  let pb = @pattern.Pat::pure(1).euclid(rhythm(3, 8, rotation=7))
  let ea = pa.query(span(0, 1, 1, 1))
  let eb = pb.query(span(0, 1, 1, 1))
  assert_eq(ea.length(), eb.length())
  for i in 0..<ea.length() {
    assert_eq(ea[i].part, eb[i].part)
  }
}

///|
test "Pat::ply subdivides whole spans, preserves continuous events, and validates PlyCount" {
  let zero_err = try {
    let _ = @pattern.PlyCount(0)
    None
  } catch {
    err => Some(err)
  }
  assert_eq(zero_err, Some(@pattern.NonPositive(0)))
  let neg_err = try {
    let _ = @pattern.PlyCount(-3)
    None
  } catch {
    err => Some(err)
  }
  assert_eq(neg_err, Some(@pattern.NonPositive(-3)))
  let over_err = try {
    let _ = @pattern.PlyCount(@pattern.PLY_COUNT_LIMIT + 1)
    None
  } catch {
    err => Some(err)
  }
  assert_eq(over_err, Some(@pattern.ExceedsLimit(@pattern.PLY_COUNT_LIMIT + 1)))
  let one = @pattern.PlyCount(1)
  let three = @pattern.PlyCount(3)
  assert_eq(one.value(), 1)
  assert_eq(three.value(), 3)

  // Discrete sequence with rest
  let seq = @pattern.sequence([
    @pattern.Pat::pure("a"),
    @pattern.Pat::silence(),
    @pattern.Pat::pure("b"),
  ])
  let arc = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  assert_eq(
    seq.ply(one).query(arc).map(ev => (ev.whole, ev.part, ev.value)),
    seq.query(arc).map(ev => (ev.whole, ev.part, ev.value)),
  )

  let plied = seq.ply(three).query(arc)
  assert_eq(plied.length(), 6)
  // First step [0, 1/3) divided into [0, 1/9), [1/9, 2/9), [2/9, 1/3)
  assert_eq(
    plied[0].whole,
    Some(@pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 9L))),
  )
  assert_eq(
    plied[1].whole,
    Some(@pattern.TimeSpan(@time.Rational(1L, 9L), @time.Rational(2L, 9L))),
  )
  assert_eq(
    plied[2].whole,
    Some(@pattern.TimeSpan(@time.Rational(2L, 9L), @time.Rational(1L, 3L))),
  )
  // Third step [2/3, 1) divided into [2/3, 7/9), [7/9, 8/9), [8/9, 1)
  assert_eq(
    plied[3].whole,
    Some(@pattern.TimeSpan(@time.Rational(2L, 3L), @time.Rational(7L, 9L))),
  )
  assert_eq(
    plied[5].whole,
    Some(@pattern.TimeSpan(@time.Rational(8L, 9L), @time.Rational(1L, 1L))),
  )

  // Continuous event (whole == None) passes through unchanged
  let cont_id = @identity.PatternNodeId::from_string("cont")
  let ply_id = @identity.PatternNodeId::from_string("cont_ply")
  let cont_doc = @pattern.PatternDoc::continuous(
    id=cont_id,
    key=Gain,
    f=(_, _) => 0.5,
    signature="const05",
  ).ply(id=ply_id, count=three)
  let cont_plied = cont_doc.lower().query(arc)
  assert_eq(cont_plied.length(), 1)
  assert_eq(cont_plied[0].whole, None)
  assert_eq(cont_plied[0].part, arc)
}
