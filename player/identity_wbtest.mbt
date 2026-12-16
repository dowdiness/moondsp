///|
test "both starts return the original owner, a held cue keeps its authored tempo" {
  let p = test_player(block_size=128)
  let c = tracked(p, "bpm(120);note(\"60\")")
  assert_true(physical_equal(p, c.start()))
  p.set_tempo(@transport.Tempo(237.0))
  let (same, skip) = c.start_skipping_leading_silence(max_skip_frames=1000U)
  assert_true(physical_equal(p, same))
  assert_eq(skip, 0L)
  assert_eq(p.bpm(), 120.0)
  p.set_tempo(@transport.Tempo(194.0))
  assert_true(physical_equal(p, c.start()))
  assert_eq(p.bpm(), 120.0)
}

///|
test "prop: held repeat fits exactly through 351.562 BPM, including ready, paused and ended selections" {
  @qc.quick_check_fn_error(
    fn(seed : Byte) raise {
      let p = test_player(block_size=128)
      let c = tracked(
        p, "bpm(120);song(section(\"a\",1/256,note(\"60\")),part(\"p\",\"a\")).repeat()",
      )
      let mode = seed.to_int() % 4
      if mode == 3 {
        ignore(
          tracked(
            p, "song(bpm(1000),section(\"a\",1/100,note(\"72\")),part(\"p\",\"a\"))",
          ).start(),
        )
        assert_eq(p.process(), None)
        assert_eq(p.state(), Ended)
      }
      c.replace()
      if mode == 1 || mode == 2 {
        p.play()
      }
      if mode == 2 {
        p.pause()
      }
      let before = p.state()
      let milli = 351562 + seed.to_int() / 4 % 9 - 4
      let t = @transport.Tempo(milli.to_double() / 1000.0)
      let refused = try {
        p.set_tempo(t)
        false
      } catch {
        @scheduler.FitError::RepeatShorterThanBlock => true
        e => raise e
      }
      assert_eq(refused, milli > 351562)
      assert_eq(p.state(), before)
      let expected = if refused { 120.0 } else { t.bpm() }
      assert_eq(p.bpm(), expected)
      p.play()
      assert_eq(p.scheduler.bpm(), expected)
      assert_true(physical_equal(c.start(), p))
      p.bpm() == 120.0
    },
    max_success=120,
  )
}
