///|
test "Euclid onsets rotate in step order without sharing mutable results" {
  let rhythm = @pattern.EuclidRhythm(pulses=2, steps=5, rotation=-1)
  let steps = rhythm.onsets()
  assert_eq(steps, [false, true, false, true, false])
  steps[1] = false
  assert_true(rhythm.onsets()[1])
}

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
test "EuclidRhythm rejects rhythms without pulses or steps" {
  assert_true(
    (Ok(@pattern.EuclidRhythm(pulses=0, steps=8)) catch { e => Err(e) })
    is Err(NonPositivePulses(0)),
  )
  assert_true(
    (Ok(@pattern.EuclidRhythm(pulses=-3, steps=8)) catch { e => Err(e) })
    is Err(NonPositivePulses(-3)),
  )
  assert_true(
    (Ok(@pattern.EuclidRhythm(pulses=3, steps=0)) catch { e => Err(e) })
    is Err(NonPositiveSteps(0)),
  )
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
test "degrade_by keeps the exact draw and drops at the next Double" {
  let arc = span(1, 1, 2, 1)
  let note = @pattern.Pat::pure(1)
  // For seed 42 at 1/1 the draw is 3059944605848126 / 2^53.
  let draw = 0.3397220955490139
  assert_eq(note.degrade_by(chance(draw)).query(arc).length(), 1)
  let higher = (draw.reinterpret_as_uint64() + 1UL).reinterpret_as_double()
  assert_eq(note.degrade_by(chance(higher)).query(arc).length(), 0)
}

///|
test "degrade_by is monotone and keeps the whole onset across a split" {
  @qc.quick_check_fn_error(
    fn(input : (Int32, Int32, Byte, Byte)) raise {
      let (seed, cycle, a, b) = input
      let start = cycle % 10000
      let end = start + 1
      let cut = 3 * start + 1
      let note = @pattern.Pat::pure(1)
      let lo = chance(a.to_int().min(b.to_int()).to_double() / 255.0)
      let hi = chance(a.to_int().max(b.to_int()).to_double() / 255.0)
      let pattern = note.degrade_by(lo, seed~)
      let full = span(start, 1, end, 1)
      let kept = pattern.query(full).length()
      kept >= note.degrade_by(hi, seed~).query(full).length() &&
      kept == pattern.query(span(start, 1, cut, 3)).length() &&
      kept == pattern.query(span(cut, 3, end, 1)).length()
    },
    max_success=500,
  )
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
test "Probability rejects values outside [0,1]" {
  assert_true(
    (Ok(@pattern.Probability(-0.5)) catch { e => Err(e) })
    is Err(InvalidProbability(_)),
  )
  assert_true(
    (Ok(@pattern.Probability(2.0)) catch { e => Err(e) })
    is Err(InvalidProbability(_)),
  )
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
test "EuclidRhythm normalizes rotation without Int32 overflow" {
  let max_steps = 128
  let min_rot = -2147483648
  let r1 = @pattern.EuclidRhythm(pulses=1, steps=max_steps, rotation=1)
  assert_eq(r1.pulses(), 1)
  assert_eq(r1.steps(), max_steps)
  assert_eq(r1.rotation(), 1)
  let r2 = @pattern.EuclidRhythm(pulses=1, steps=max_steps, rotation=-1)
  assert_eq(r2.rotation(), max_steps - 1)
  let r3 = @pattern.EuclidRhythm(pulses=1, steps=127, rotation=min_rot)
  assert_eq(r3.rotation(), 119)
  let r4 = @pattern.EuclidRhythm(pulses=1, steps=1, rotation=min_rot)
  assert_eq(r4.rotation(), 0)
  assert_true(
    (Ok(@pattern.EuclidRhythm(pulses=1, steps=129)) catch { e => Err(e) })
    is Err(StepsExceedLimit(129)),
  )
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
test "Pat::ply validates PlyCount, preserves rests and continuous events" {
  fn ply_err(n : Int32) -> @pattern.PlyCountError? {
    try {
      let _ = @pattern.PlyCount(n)
      None
    } catch {
      err => Some(err)
    }
  }
  assert_eq(ply_err(0), Some(@pattern.NonPositive(0)))
  assert_eq(
    ply_err(@pattern.PLY_COUNT_LIMIT + 1),
    Some(@pattern.ExceedsLimit(@pattern.PLY_COUNT_LIMIT + 1)),
  )

  let arc = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let seq = @pattern.sequence([
    @pattern.Pat::pure("a"),
    @pattern.Pat::silence(),
    @pattern.Pat::pure("b"),
  ])
  assert_eq(
    seq
    .ply(@pattern.PlyCount(1))
    .query(arc)
    .map(ev => (ev.whole, ev.part, ev.value)),
    seq.query(arc).map(ev => (ev.whole, ev.part, ev.value)),
  )

  let three = @pattern.PlyCount(3)
  assert_eq(seq.ply(three).query(arc).map(ev => ev.whole.unwrap()), [
    @pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 9L)),
    @pattern.TimeSpan(@time.Rational(1L, 9L), @time.Rational(2L, 9L)),
    @pattern.TimeSpan(@time.Rational(2L, 9L), @time.Rational(1L, 3L)),
    @pattern.TimeSpan(@time.Rational(2L, 3L), @time.Rational(7L, 9L)),
    @pattern.TimeSpan(@time.Rational(7L, 9L), @time.Rational(8L, 9L)),
    @pattern.TimeSpan(@time.Rational(8L, 9L), @time.Rational(1L, 1L)),
  ])

  // Continuous event (whole == None) passes through unchanged
  let cont_doc = @pattern.PatternDoc::continuous(
    id=@identity.PatternNodeId::from_string("cont"),
    key=Gain,
    f=_ => 0.5,
    signature="const05",
  ).ply(id=@identity.PatternNodeId::from_string("cont_ply"), count=three)
  let cont_plied = cont_doc.lower().pat().query(arc)
  assert_eq(cont_plied.length(), 1)
  assert_eq(cont_plied[0].whole, None)
}
