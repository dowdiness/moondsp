///|
test ".ply(2) matches manual expansion on the verified #605 slice timing fixture" {
  let ply_source =
    #|bpm(112);
    #|s("piano_c4").slice(16, "0 ~ 3 ~ [6 7] ~ 4 11 ~ 9 2 ~ 14 ~ 7 15").ply(2)
  let manual_source =
    #|bpm(112);
    #|s("piano_c4").slice(16, "0*2 ~ 3*2 ~ [6*2 7*2] ~ 4*2 11*2 ~ 9*2 2*2 ~ 14*2 ~ 7*2 15*2")
  let fast_source =
    #|bpm(112);
    #|s("piano_c4").slice(16, "0 ~ 3 ~ [6 7] ~ 4 11 ~ 9 2 ~ 14 ~ 7 15").fast(2)

  let cycle0 = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let ply_events = draft_snapshot(@mini.Draft(ply_source)).query(cycle0)
  let manual_events = draft_snapshot(@mini.Draft(manual_source)).query(cycle0)
  let fast_events = draft_snapshot(@mini.Draft(fast_source)).query(cycle0)

  assert_eq(ply_events.length(), 22)
  assert_eq(manual_events.length(), 22)
  assert_eq(fast_events.length(), 22)

  // Exact onset positions in 1/64-cycle units from Strudel @strudel/web 1.2.5
  let expected_64ths : Array[Int64] = [
    0L, 2L, 8L, 10L, 16L, 17L, 18L, 19L, 24L, 26L, 28L, 30L, 36L, 38L, 40L, 42L,
    48L, 50L, 56L, 58L, 60L, 62L,
  ]
  let sixty_four = @time.Rational::from_int(64)
  for i in 0..<22 {
    let ply_w = ply_events[i].event().whole.unwrap()
    let man_w = manual_events[i].event().whole.unwrap()
    assert_eq(ply_w, man_w)
    assert_eq(ply_w.duration(), man_w.duration())
    let pos_64 = ply_w.begin * sixty_four
    assert_eq(pos_64.den, 1L)
    assert_eq(pos_64.num, expected_64ths[i])
    // Slice bounds repeated without reselecting another index
    assert_eq(
      ply_events[i].controls().value(Begin).get(),
      manual_events[i].controls().value(Begin).get(),
    )
    assert_eq(
      ply_events[i].controls().value(End).get(),
      manual_events[i].controls().value(End).get(),
    )
  }

  // Distinct from fast(2): second onset is at 2/64 (1/32), not 4/64 (1/16)
  assert_eq(ply_events[1].event().whole.unwrap().begin, @time.Rational(1L, 32L))
  assert_eq(
    fast_events[1].event().whole.unwrap().begin,
    @time.Rational(1L, 16L),
  )
}

///|
test ".ply(1) is identity and invalid counts produce useful diagnostics" {
  let base_events = draft_snapshot(@mini.Draft("s(\"bd ~ sd [hh hh]\")")).query(
    draft_arc(),
  )
  let ply1_events = draft_snapshot(@mini.Draft("s(\"bd ~ sd [hh hh]\").ply(1)")).query(
    draft_arc(),
  )
  assert_eq(ply1_events.length(), base_events.length())
  for i in 0..<base_events.length() {
    assert_eq(ply1_events[i].event().whole, base_events[i].event().whole)
    assert_eq(ply1_events[i].event().part, base_events[i].event().part)
    assert_eq(ply1_events[i].event().value, base_events[i].event().value)
  }

  // Zero, negative, fractional, and excessive counts all fail with clear diagnostics
  let invalid_cases : Array[(String, String)] = [
    ("s(\"bd\").ply(0)", "positive integer"),
    ("s(\"bd\").ply(-2)", "positive integer"),
    ("s(\"bd\").ply(1.5)", "integer"),
    ("s(\"bd\").ply(65)", "at most"),
    ("s(\"bd\").ply(1000)", "at most"),
    ("s(\"bd\").every(4, ply(0))", "positive integer"),
    ("s(\"bd\").every(4, ply(2.5))", "integer"),
    ("s(\"bd\").every(4, ply(100))", "at most"),
  ]
  for pair in invalid_cases {
    let (source, expected_substr) = pair
    match compile_text(source) {
      Ok(_) => fail("expected error for \{source}")
      Err(problem) => {
        let msg = problem.to_string()
        assert_true(
          msg.contains(expected_substr),
          msg="expected '\{expected_substr}' in '\{msg}' for \{source}",
        )
      }
    }
  }
}

///|
test ".every(4, ply(2)) transforms only every 4th cycle and preserves untransformed cycles" {
  let snap = draft_snapshot(@mini.Draft("s(\"bd ~ sd hh\").every(4, ply(2))"))
  let c0 = snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  let c1 = snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(1), @time.Rational::from_int(2)),
  )
  let c2 = snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(2), @time.Rational::from_int(3)),
  )
  let c3 = snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(3), @time.Rational::from_int(4)),
  )
  let c4 = snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(4), @time.Rational::from_int(5)),
  )

  // Cycles 0 and 4 are plied (3 sounding steps * 2 = 6 events)
  assert_eq(c0.length(), 6)
  assert_eq(c4.length(), 6)
  // Cycles 1, 2, 3 are untransformed (3 sounding steps)
  assert_eq(c1.length(), 3)
  assert_eq(c2.length(), 3)
  assert_eq(c3.length(), 3)
  // Rest at [1/4, 1/2) is preserved in cycle 0
  assert_eq(
    c0[0].event().whole.unwrap(),
    @pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 8L)),
  )
  assert_eq(
    c0[1].event().whole.unwrap(),
    @pattern.TimeSpan(@time.Rational(1L, 8L), @time.Rational(1L, 4L)),
  )
  assert_eq(
    c0[2].event().whole.unwrap(),
    @pattern.TimeSpan(@time.Rational(1L, 2L), @time.Rational(5L, 8L)),
  )
}

///|
test ".ply(n) handles nested weighted groups, chord voices, envelope seconds, and LFO buses" {
  // Nested weighted group: C4 (weight 1/4) + [D4@2 E4]@3 (weight 3/4 -> D4 is 1/2, E4 is 1/4)
  let weighted = draft_snapshot(@mini.Draft("note(\"C4 [D4@2 E4]@3\").ply(2)")).query(
    draft_arc(),
  )
  assert_eq(weighted.length(), 6)
  let expected_spans : Array[(@time.Rational, @time.Rational)] = [
    (@time.Rational(0L, 1L), @time.Rational(1L, 8L)),
    (@time.Rational(1L, 8L), @time.Rational(1L, 4L)),
    (@time.Rational(1L, 4L), @time.Rational(1L, 2L)),
    (@time.Rational(1L, 2L), @time.Rational(3L, 4L)),
    (@time.Rational(3L, 4L), @time.Rational(7L, 8L)),
    (@time.Rational(7L, 8L), @time.Rational(1L, 1L)),
  ]
  for i, span in expected_spans {
    assert_eq(
      weighted[i].event().whole.unwrap(),
      @pattern.TimeSpan(span.0, span.1),
    )
  }

  // Simultaneous chord voices preserved on every repeat
  let chord_events = draft_snapshot(@mini.Draft("chord(\"Cm9\").ply(2)")).query(
    draft_arc(),
  )
  // Cm9 has 5 voices; ply(2) emits 10 events (5 at t=0, 5 at t=1/2)
  assert_eq(chord_events.length(), 10)
  let at_zero = chord_events.filter(ev => {
    ev.event().whole.unwrap().begin == @time.Rational(0L, 1L)
  })
  let at_half = chord_events.filter(ev => {
    ev.event().whole.unwrap().begin == @time.Rational(1L, 2L)
  })
  assert_eq(at_zero.length(), 5)
  assert_eq(at_half.length(), 5)

  // Explicit envelope seconds stay distinct from structural duration
  let env_events = draft_snapshot(
    @mini.Draft("note(\"C4\").attack(0.02).hold(0.05).release(0.1).ply(3)"),
  ).query(draft_arc())
  assert_eq(env_events.length(), 3)
  for ev in env_events {
    assert_eq(ev.event().whole.unwrap().duration(), @time.Rational(1L, 3L))
    assert_true(
      (ev.controls().value(Attack).get().unwrap() - 0.02).abs() < 1.0e-12,
    )
    assert_true(
      (ev.controls().value(Hold).get().unwrap() - 0.05).abs() < 1.0e-12,
    )
    assert_true(
      (ev.controls().value(Release).get().unwrap() - 0.1).abs() < 1.0e-12,
    )
  }

  // Continuous LFO control bus survives ply(2)
  let lfo_events = draft_snapshot(
    @mini.Draft("s(\"bd ~ sd ~\").lpf(sine.range(400, 1600)).ply(2)"),
  ).query(draft_arc())
  assert_eq(lfo_events.length(), 4)
  assert_true(lfo_events[0].controls().value(LowpassCutoff).get() is Some(_))
}

///|
test ".ply(n) partial windows match whole-cycle onsets and preserve source atoms" {
  let draft = @mini.Draft("s(\"bd ~ sd [hh cp]\").ply(2)")
  let snap = draft_snapshot(draft)
  let pb = snap.playback()
  let placement = @pattern.Placement()
  let full_arc = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let full_onsets : Array[(@time.Rational, @mini.OriginLocation)] = []
  for entry_i in 0..<pb.entries().length() {
    pb.query_tracked_for_entry_into(
      entry_i,
      full_arc,
      at=placement,
      onsets_only=true,
      (ev, _, _, tracked) => {
        (ev.whole.unwrap().begin, draft.locate_origin(tracked.origin()))
      },
      full_onsets,
    )
  }
  assert_eq(full_onsets.length(), 8)
  // Every repeat carries a non-None SourceAtomId, and pairs from the same step share it
  for i in 0..<4 {
    let a = full_onsets[i * 2].1
    let b = full_onsets[i * 2 + 1].1
    assert_true(a is Located(_, _))
    assert_eq(a, b)
  }

  // Split into adjacent partial windows including boundaries strictly inside repeats:
  // e.g. 1/16 splits [0, 1/8) in half; 11/32 splits inside [1/4, 1/2); 13/16 splits [3/4, 7/8)
  let cuts : Array[@time.Rational] = [
    @time.Rational(0L, 1L),
    @time.Rational(1L, 16L),
    @time.Rational(3L, 16L),
    @time.Rational(11L, 32L),
    @time.Rational(9L, 16L),
    @time.Rational(13L, 16L),
    @time.Rational(29L, 32L),
    @time.Rational(1L, 1L),
  ]
  let partial_onsets : Array[(@time.Rational, @mini.OriginLocation)] = []
  for w in 0..<(cuts.length() - 1) {
    let arc = @pattern.TimeSpan(cuts[w], cuts[w + 1])
    for entry_i in 0..<pb.entries().length() {
      pb.query_tracked_for_entry_into(
        entry_i,
        arc,
        at=placement,
        onsets_only=true,
        (ev, _, _, tracked) => {
          (ev.whole.unwrap().begin, draft.locate_origin(tracked.origin()))
        },
        partial_onsets,
      )
    }
  }
  assert_eq(partial_onsets, full_onsets)
}

///|
test ".ply(n) multiplicative expansion is accounted for before playback" {
  let one_cycle = @pattern.QueryWindow::for_cycles(@time.CycleCount(1))

  // Single ply(4) on 4 steps = 16 events/cycle -> admitted
  let ok_draft = @mini.Draft("s(\"bd sd cp hh\").ply(4)")
  assert_true(ok_draft.check_playback_within(one_cycle) is Ok(_))

  // Nested ply(16).ply(16) multiplies events/work past playback limits -> rejected before playback
  let too_dense = @mini.Draft("s(\"bd sd cp hh\").ply(16).ply(16)")
  assert_true(too_dense.check_playback_within(one_cycle) is Err(_))
  assert_true(too_dense.prepare_playback() is Err(_))

  // Nested fast + ply also multiplies and is rejected before playback
  let fast_ply = @mini.Draft("s(\"bd sd cp hh\").fast(8).ply(16).ply(4)")
  assert_true(fast_ply.check_playback_within(one_cycle) is Err(_))
  assert_true(fast_ply.prepare_playback() is Err(_))
}
