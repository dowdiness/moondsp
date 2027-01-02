///|
test ".ply(2) matches manual expansion on the verified #605 slice timing fixture" {
  let cycle0 = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let ply_events = draft_events(
    @mini.Draft(
      "bpm(112);\ns(\"piano_c4\").slice(16, \"0 ~ 3 ~ [6 7] ~ 4 11 ~ 9 2 ~ 14 ~ 7 15\").ply(2)",
    ),
    span=cycle0,
  )
  let manual_events = draft_events(
    @mini.Draft(
      "bpm(112);\ns(\"piano_c4\").slice(16, \"0*2 ~ 3*2 ~ [6*2 7*2] ~ 4*2 11*2 ~ 9*2 2*2 ~ 14*2 ~ 7*2 15*2\")",
    ),
    span=cycle0,
  )
  let fast_events = draft_events(
    @mini.Draft(
      "bpm(112);\ns(\"piano_c4\").slice(16, \"0 ~ 3 ~ [6 7] ~ 4 11 ~ 9 2 ~ 14 ~ 7 15\").fast(2)",
    ),
    span=cycle0,
  )

  let expected_64ths : Array[Int64] = [
    0L, 2L, 8L, 10L, 16L, 17L, 18L, 19L, 24L, 26L, 28L, 30L, 36L, 38L, 40L, 42L,
    48L, 50L, 56L, 58L, 60L, 62L,
  ]
  assert_eq(ply_events.length(), 22)
  assert_eq(manual_events.length(), 22)
  let sixty_four = @time.Rational::from_int(64)
  for i in 0..<22 {
    let w = ply_events[i].whole
    assert_eq(w, manual_events[i].whole)
    assert_eq(
      w.start * sixty_four,
      @time.Rational::from_int(expected_64ths[i].to_int()),
    )
    assert_eq(
      ply_events[i].value.controls.get(Begin),
      manual_events[i].value.controls.get(Begin),
    )
    assert_eq(
      ply_events[i].value.controls.get(End),
      manual_events[i].value.controls.get(End),
    )
  }
  // Distinct from fast(2): second onset is at 1/32, not 1/16
  assert_eq(ply_events[1].whole.start, @time.Rational(1L, 32L))
  assert_eq(fast_events[1].whole.start, @time.Rational(1L, 16L))
}

///|
test ".ply(1) is identity and invalid counts produce diagnostics" {
  let base = query_program(
    draft_program(@mini.Draft("s(\"bd ~ sd [hh hh]\")")),
    draft_arc(),
  )
  let ply1 = query_program(
    draft_program(@mini.Draft("s(\"bd ~ sd [hh hh]\").ply(1)")),
    draft_arc(),
  )
  assert_eq(
    ply1.map(ev => (ev.whole, ev.value)),
    base.map(ev => (ev.whole, ev.value)),
  )

  for
    pair in [
      ("s(\"bd\").ply(0)", "positive integer"),
      ("s(\"bd\").ply(-2)", "positive integer"),
      ("s(\"bd\").ply(1.5)", "integer"),
      ("s(\"bd\").ply(4097)", "at most"),
      ("s(\"bd\").every(4, ply(0))", "positive integer"),
    ] {
    match compile_text(pair.0) {
      Ok(_) => fail("expected error for \{pair.0}")
      Err(err) => assert_true(err.to_string().contains(pair.1), msg=pair.0)
    }
  }
}

///|
test ".every(4, ply(2)) transforms every 4th cycle and preserves others" {
  let snap = draft_program(@mini.Draft("s(\"bd ~ sd hh\").every(4, ply(2))"))
  let query_cycle = c => {
    query_program(
      snap,
      @time.Span(@time.Rational::from_int(c), @time.Rational::from_int(c + 1)),
    )
  }
  let c0 = query_cycle(0)
  assert_eq(c0.length(), 6)
  assert_eq(query_cycle(1).length(), 3)
  assert_eq(query_cycle(4).length(), 6)
  // Rest at [1/4, 1/2) is preserved
  assert_eq(
    c0[2].whole,
    @time.Span(@time.Rational(1L, 2L), @time.Rational(5L, 8L)),
  )
}

///|
test ".ply(n) preserves weighted groups, chord voices, envelope seconds, and LFO buses" {
  let weighted = draft_events(@mini.Draft("note(\"C4 [D4@2 E4]@3\").ply(2)"))
  assert_eq(weighted.map(ev => ev.whole), [
    @time.Span(@time.Rational(0L, 1L), @time.Rational(1L, 8L)),
    @time.Span(@time.Rational(1L, 8L), @time.Rational(1L, 4L)),
    @time.Span(@time.Rational(1L, 4L), @time.Rational(1L, 2L)),
    @time.Span(@time.Rational(1L, 2L), @time.Rational(3L, 4L)),
    @time.Span(@time.Rational(3L, 4L), @time.Rational(7L, 8L)),
    @time.Span(@time.Rational(7L, 8L), @time.Rational(1L, 1L)),
  ])

  let chord_events = query_program(
    draft_program(@mini.Draft("chord(\"Cm9\").ply(2)")),
    draft_arc(),
  )
  assert_eq(chord_events.length(), 10)
  assert_eq(
    chord_events.filter(ev => ev.whole.start == @time.Rational(1L, 2L)).length(),
    5,
  )

  let env_events = draft_events(
    @mini.Draft("note(\"C4\").attack(0.02).release(0.1).ply(3)"),
  )
  assert_eq(env_events.length(), 3)
  assert_eq(env_events[0].whole.length(), @time.Rational(1L, 3L))
  assert_true(
    (env_events[0].value.controls.get(Attack).unwrap() - 0.02).abs() < 1.0e-12,
  )
  assert_true(
    (env_events[0].value.controls.get(Release).unwrap() - 0.1).abs() < 1.0e-12,
  )

  let lfo_events = draft_events(
    @mini.Draft("s(\"bd ~ sd ~\").lpf(sine.range(400, 1600)).ply(2)"),
  )
  assert_eq(lfo_events.length(), 4)
  assert_true(lfo_events[0].value.controls.get(LowpassCutoff) is Some(_))
}

///|
test ".ply(n) partial windows match whole-cycle onsets and preserve source atoms" {
  let draft = @mini.Draft("s(\"bd ~ sd [hh cp]\").ply(2)")
  let pb = draft_program(draft)
  let collect = arc => {
    let out : Array[(@time.Rational, @mini.OriginLocation)] = []
    for ev in query_program(pb, arc) {
      if ev.whole.start == ev.part.start {
        out.push((ev.whole.start, locate_event(draft, ev)))
      }
    }
    out
  }
  let full = collect(
    @time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  assert_eq(full.length(), 8)
  for i in 0..<4 {
    assert_true(full[i * 2].1 is Located(_, _))
    assert_eq(full[i * 2].1, full[i * 2 + 1].1)
  }

  // Cuts include boundaries strictly inside repeats (e.g. 1/16 inside [0, 1/8))
  let cuts : Array[@time.Rational] = [
    @time.Rational(0L, 1L),
    @time.Rational(1L, 16L),
    @time.Rational(11L, 32L),
    @time.Rational(13L, 16L),
    @time.Rational(1L, 1L),
  ]
  let partial : Array[(@time.Rational, @mini.OriginLocation)] = []
  for w in 0..<(cuts.length() - 1) {
    partial.append(collect(@time.Span(cuts[w], cuts[w + 1])))
  }
  assert_eq(partial, full)
}

///|
test ".ply(n) multiplicative expansion is accounted for before playback" {
  let one_cycle = @pattern.QueryWindow::for_cycles(@time.CycleCount(1))
  assert_true(
    @mini.Draft("s(\"bd sd cp hh\").ply(4)").check_playback_within(one_cycle)
    is Ok(_),
  )
  assert_true(
    @mini.Draft("s(\"bd sd cp hh\").ply(16).ply(128)").check_playback_within(
      one_cycle,
    )
    is Err(_),
  )
  assert_true(
    @mini.Draft("s(\"bd sd cp hh\").fast(8).ply(16).ply(32)").check_playback_within(
      one_cycle,
    )
    is Err(_),
  )
}
