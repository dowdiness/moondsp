///|
test "compiled score and pattern evaluation agree on timing, onsets, sounds, and gain buses with scramble" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let cases = [
    "note(\"C4 E4 G4 A4\").scramble(4)", "note(\"C4 E4 G4 A4\").scramble(4, 0.5)",
    "note(\"C4 E4 G4 A4\").scramble(4, 0.5, 2)", "note(\"C4 E4 G4 A4\").scramble(4).loopCycle(4)",
    "note(\"C4 E4 G4 A4\").gain(saw).scramble(4, 0.5)", "note(\"C4 E4 G4 A4\").scramble(4, 0.5).gain(saw)",
    "note(\"C4 E4 G4 A4\").scramble(3, 0.75, 1).rev()", "note(\"C4 E4 G4 A4\").slow(2).scramble(4, 0.5).fast(2)",
    "note(\"C4 E4 G4 A4\").scramble(4, 0.5).ply(2)", "note(\"C4 E4 G4 A4\").scramble(4, 0.5).scramble(2, 0.5, 3)",
  ]
  for text in cases {
    let score = finish_score(PlaybackInput::text(text))
    let prog = parse(text).compile()
    let vm = @score.ScoreVM()
    for c in 0..<8 {
      let lo = @time.Rational::from_int(c)
      let hi = @time.Rational::from_int(c + 1)
      let expected = vm.events(prog, during=@time.Span(lo, hi))
      query_window(q, score, 0, 0, lo, hi)
      assert_eq(@build.note_count(q), expected.length(), msg="\{text} @ c=\{c}")
      for i in 0..<expected.length() {
        let row = @build.note(q, i)
        let ev = expected[i]
        let row_is_onset = @build.components(@build.note_starts(row)) ==
          @build.components(@build.note_seen_from(row))
        assert_eq(row_is_onset, wb_is_onset(ev), msg="onset \{text} @ c=\{c}")
        assert_eq(
          rational_of_pos(@build.note_seen_from(row)),
          ev.part.start,
          msg="part.start \{text} @ c=\{c}",
        )
        assert_eq(
          rational_of_pos(@build.note_seen_until(row)),
          ev.part.end,
          msg="part.end \{text} @ c=\{c}",
        )
        assert_eq(
          rational_of_pos(@build.note_starts(row)),
          ev.whole.start,
          msg="whole.start \{text} @ c=\{c}",
        )
        assert_eq(
          rational_of_pos(@build.note_ends(row)),
          ev.whole.end,
          msg="whole.end \{text} @ c=\{c}",
        )
        assert_eq(
          row_note(row, score.words),
          ev.value.note,
          msg="sound \{text} @ c=\{c}",
        )
        let exp_gain = ev.value.controls.get(Gain)
        let act_gain = test_read_control(q, i, reader, Gain).get()
        match (exp_gain, act_gain) {
          (Some(e), Some(a)) =>
            assert_true((e - a).abs() < 1.0e-9, msg="gain \{text} @ c=\{c}")
          (None, None) => ()
          _ => fail("\{text} @ c=\{c}: gain presence mismatch")
        }
      }
    }
  }
}

///|
test "song section with scramble uses section local time in both pattern and compiled score" {
  let source =
    #|song(
    #|  section("a", 3, note("C4")),
    #|  section("b", 3, note("C4 E4 G4 A4").scramble(4)),
    #|  part("p1", "a"),
    #|  part("p2", "b")
    #|)
  let score = finish_score(PlaybackInput::text(source))
  let section_b = parse("note(\"C4 E4 G4 A4\").scramble(4)").compile()
  let q = @build.query_buffer()
  // Section b starts at song cycle 3, using local cycles 0..3 for its scramble RNG.
  let expected = @score.ScoreVM().events(
    section_b,
    during=@time.Span(@time.Rational::from_int(0), @time.Rational::from_int(3)),
  )
  query_window(
    q,
    score,
    1,
    0,
    @time.Rational::from_int(0),
    @time.Rational::from_int(3),
  )
  assert_eq(@build.note_count(q), expected.length())
  for i in 0..<expected.length() {
    let row = @build.note(q, i)
    assert_eq(row_note(row, score.words), expected[i].value.note)
    assert_eq(
      rational_of_pos(@build.note_seen_from(row)),
      expected[i].part.start,
    )
  }
}

///|
#derive(Debug, Shrink)
priv struct ScrambleCase {
  slots : Int32
  p_step : Int32
  seed : Int32
  cycle : Int32
}

///|
impl @cqc.Arbitrary for ScrambleCase with fn arbitrary(size, rs) {
  let slots = @cqc.int_range(1, 6, inclusive=true).run(size, rs)
  let p_step = @cqc.int_range(0, 4, inclusive=true).run(size, rs)
  let seed = @cqc.int_range(0, 4, inclusive=true).run(size, rs)
  let cycle = @cqc.int_range(0, 7, inclusive=true).run(size, rs)
  { slots, p_step, seed, cycle, }
}

///|
test "property: compiled score matches pattern evaluation across random scramble parameters" {
  let q = @build.query_buffer()
  @qc.quick_check_fn(
    fn(tc : ScrambleCase) {
      let p = tc.p_step.to_double() * 0.25
      let text = "note(\"C4 E4 G4 A4\").scramble(\{tc.slots}, \{p}, \{tc.seed})"
      let ok = try {
        let score = finish_score(PlaybackInput::text(text))
        let prog = parse(text).compile()
        let vm = @score.ScoreVM()
        let lo = @time.Rational::from_int(tc.cycle)
        let hi = @time.Rational::from_int(tc.cycle + 1)
        let expected = vm.events(prog, during=@time.Span(lo, hi))
        query_window(q, score, 0, 0, lo, hi)
        if @build.note_count(q) != expected.length() {
          false
        } else {
          let mut same = true
          for i in 0..<expected.length() {
            let row = @build.note(q, i)
            let ev = expected[i]
            if rational_of_pos(@build.note_seen_from(row)) != ev.part.start ||
              rational_of_pos(@build.note_seen_until(row)) != ev.part.end ||
              row_note(row, score.words) != ev.value.note {
              same = false
              break
            }
          }
          same
        }
      } catch {
        _ => false
      }
      ok
      |> @qc.classify(tc.p_step == 0 || tc.slots == 1, "identity")
      |> @qc.classify(tc.p_step == 4 && tc.slots > 1, "full-scramble")
    },
    max_success=60,
  )
}
