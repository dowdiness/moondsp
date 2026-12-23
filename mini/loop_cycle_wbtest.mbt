///|
fn wb_is_onset(ev : @pattern.Event[@score.ScoreEvent]) -> Bool {
  match ev.whole {
    Some(w) => w.begin == ev.part.begin
    None => false
  }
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
test "loopCycle(2147483647) either plays cleanly or is refused at compile time" {
  let q = @build.query_buffer()
  let cases = [
    "note(\"C4\").loopCycle(2147483647)", "note(\"C4\").slow(2).loopCycle(2147483647)",
    "note(\"C4\").fast(2).loopCycle(2147483647)", "note(\"C4\").gain(saw).loopCycle(2147483647)",
    "note(\"C4\").fast(1000000).loopCycle(2147483647)",
  ]
  for text in cases {
    let input = PlaybackInput::text(text)
    let compiled = Ok(finish_score(input)) catch { e => Err(e) }
    match compiled {
      Ok(score) =>
        // Must never abort when queried during playback.
        query_window(
          q,
          score,
          0,
          0,
          @time.Rational::from_int(0),
          @time.Rational::from_int(2),
        )
      Err(OverLimit(PlaybackBudget(_))) => ()
      Err(other) => fail("\{text}: unexpected compile error \{other.message()}")
    }
  }
}

///|
test "compiled score and pattern evaluation agree on notes and control signals with loopCycle" {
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
