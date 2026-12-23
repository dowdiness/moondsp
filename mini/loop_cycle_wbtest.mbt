///|
fn wb_is_onset(ev : @pattern.Event[@score.ScoreEvent]) -> Bool {
  ev.whole is Some(w) && w.begin == ev.part.begin
}

///|
fn rational_of_pos(pos : @clock_grid.Position) -> @time.Rational {
  @time.Rational(pos.numerator(), pos.den)
}

///|
test "outside a song, loopCycle(0, 1024) is accepted and loopCycle(0, 1025) is refused with EntryPeriod" {
  let ok_input = PlaybackInput::text("s(\"bd sd\").loopCycle(0, 1024)")
  let ok_score = finish_score(ok_input)
  let q = @build.query_buffer()
  query_window(
    q,
    ok_score,
    0,
    0,
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  assert_eq(@build.row_count(q), 2)

  let bad_input = PlaybackInput::text("s(\"bd sd\").loopCycle(0, 1025)")
  let bad_result = Ok(finish_score(bad_input)) catch { e => Err(e) }
  assert_true(bad_result is Err(OverLimit(EntryPeriod)))
}

///|
test "loopCycle(2147483647) is refused at compile time while large safe starts play cleanly" {
  let q = @build.query_buffer()
  let safe_cases = [
    "note(\"C4\").loopCycle(1000000)", "note(\"C4\").slow(2).loopCycle(1000000)",
    "note(\"C4\").gain(saw).loopCycle(1000000)",
  ]
  for text in safe_cases {
    let score = finish_score(PlaybackInput::text(text))
    query_window(
      q,
      score,
      0,
      0,
      @time.Rational::from_int(0),
      @time.Rational::from_int(2),
    )
    assert_eq(@build.row_count(q), 2, msg=text)
  }

  let rejected_cases = [
    "note(\"C4\").loopCycle(2147483647)", "note(\"C4\").slow(2).loopCycle(2147483647)",
    "note(\"C4\").fast(2).loopCycle(2147483647)", "note(\"C4\").gain(saw).loopCycle(2147483647)",
    "note(\"C4\").fast(1000000).loopCycle(2147483647)",
  ]
  for text in rejected_cases {
    let compiled = Ok(finish_score(PlaybackInput::text(text))) catch {
      e => Err(e)
    }
    assert_true(compiled is Err(OverLimit(PlaybackBudget(_))), msg=text)
  }
}

///|
test "compiled score and pattern evaluation agree on timing, onsets, and control signals with loopCycle" {
  let q = @build.query_buffer()
  let bus = @build.bus_reader()
  let cases = [
    "note(\"C4 D4 E4 F4\").slow(4).gain(saw.slow(4)).loopCycle(1, 2)", "note(\"C4 D4 E4 F4\").slow(4).loopCycle(1, 2).gain(saw.slow(4))",
    "note(\"C4\").slow(2).loopCycle(0)", "note(\"C4\").slow(2).loopCycle(1)",
  ]
  for text in cases {
    let input = PlaybackInput::text(text)
    let score = finish_score(input)
    let pat = parse(text).snapshot().pat()
    for c in 0..<4 {
      let lo = @time.Rational::from_int(c)
      let hi = @time.Rational::from_int(c + 1)
      let expected = pat.query(@pattern.TimeSpan(lo, hi))
      query_window(q, score, 0, 0, lo, hi)
      assert_eq(@build.row_count(q), expected.length(), msg="\{text} @ \{c}")
      for i in 0..<expected.length() {
        let row = @build.row(q, i)
        let row_is_onset = @build.components(@build.row_start(row)) ==
          @build.components(@build.row_lo(row))
        assert_eq(
          row_is_onset,
          wb_is_onset(expected[i]),
          msg="\{text} @ \{c} onset",
        )
        assert_eq(
          rational_of_pos(@build.row_lo(row)),
          expected[i].part.begin,
          msg="\{text} @ \{c} part.begin",
        )
        assert_eq(
          rational_of_pos(@build.row_hi(row)),
          expected[i].part.end_,
          msg="\{text} @ \{c} part.end_",
        )
        if expected[i].whole is Some(w) {
          assert_eq(
            rational_of_pos(@build.row_start(row)),
            w.begin,
            msg="\{text} @ \{c} whole.begin",
          )
          assert_eq(
            rational_of_pos(@build.row_finish(row)),
            w.end_,
            msg="\{text} @ \{c} whole.end_",
          )
        }
        assert_eq(
          row_sound(row, score.words),
          expected[i].value.sound,
          msg="\{text} @ \{c} sound",
        )
        let exp_gain = expected[i].value.controls.get(Gain)
        let act_gain = @build.control(q, i, bus, Gain).get()
        match (exp_gain, act_gain) {
          (Some(e), Some(a)) =>
            assert_true((e - a).abs() < 1.0e-9, msg="\{text} @ \{c} gain")
          (None, None) => ()
          _ => fail("\{text} @ \{c}: gain presence mismatch")
        }
      }
    }
  }
}

///|
test "compiled song counts loopCycle from section start rather than song cycle 0" {
  let song_src =
    #|song(
    #|  section("a", 3, note("C4 D4 E4").slow(3)),
    #|  section("b", 3, note("G4 A4 B4 C5").slow(4).loopCycle(1, 2)),
    #|  part("p1", "a"),
    #|  part("p2", "b")
    #|)
  let score = finish_score(PlaybackInput::text(song_src))
  let q = @build.query_buffer()
  // Verify compiled score's song placement for part 1 (section b starts at song cycle 3).
  // Querying section b's local cycles 0..3 yields A4 (69), B4 (71), A4 (69).
  query_window(
    q,
    score,
    1,
    0,
    @time.Rational::from_int(0),
    @time.Rational::from_int(3),
  )
  assert_eq(@build.row_count(q), 3)
  let sounds = [
    for i in 0..<@build.row_count(q) => row_sound(@build.row(q, i), score.words)
  ]
  let pitches = [ for s in sounds if s is Note(_, pitch~) => pitch ]
  assert_eq(pitches, [69.0, 71.0, 69.0])
}
