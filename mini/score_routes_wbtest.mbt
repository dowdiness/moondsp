///|
test "live entry shifts ramps only; shared aliases preserve their own clocks" {
  let text = "let a=note(\"60\").fadeOut(4).pan(saw.slow(3));stack(a.fast(2),a.rev(),a.slow(2)).gain(0.5)"
  let score = finish_score(PlaybackInput::text(text))
  let program = PlaybackInput::text(text).compile_program()
  let vm = @score.ScoreVM()
  let eps = @time.Rational(1L, 1000000L)
  let image = @layout.ScoreImage(score.words)
  let routes = @build.ScoreTables(image).part(0).route
  let first = routes.branch(image, 0).innermost()
  assert_true(first.exists())
  for i in 1..<3 {
    // The branches share the controls, each with its own clock, and then the outer steps.
    let step = routes.branch(image, i).innermost()
    assert_true(step != first)
    assert_true(step.control(image) == first.control(image))
    assert_true(
      step.outward(image).outward(image) == first.outward(image).outward(image),
    )
  }
  let q = @build.query_buffer()
  let b = @build.control_reader()
  let mat = @build.part_content(score.program, 0)
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let delay_cycles = 2L * (pair.0.to_int64() % 12L)
      let delay = @time.Rational(delay_cycles, 1L)
      let delay_ticks = delay_cycles * score.ticks
      let dt = @time.Rational(pair.1.to_int64() % 49L, 8L)
      let t = delay + dt
      let pos_t = @build.position(t.numerator, t.denominator)
      let pos_dt = @build.position(dt.numerator, dt.denominator)
      let vm_events = vm.events(program, during=@time.Span(dt, dt + eps))
      guard vm_events.length() == 3 else { return false }
      for i in 0..<3 {
        // Gain includes fadeOut(4): live entry at `delay` shifts the ramp by `delay`.
        @fixture.find_member_notes(q, mat, i, pos_t, pos_t, delay_ticks)
        let gain_at_t = test_read_control(q, 0, b, Gain).get()
        let pan_delayed = test_read_control(q, 0, b, Pan).get()
        @fixture.find_member_notes(q, mat, i, pos_t, pos_t, 0L)
        let pan_unshifted = test_read_control(q, 0, b, Pan).get()
        @fixture.find_member_notes(q, mat, i, pos_dt, pos_dt, 0L)
        let gain_at_dt = test_read_control(q, 0, b, Gain).get()
        let pan_at_dt = test_read_control(q, 0, b, Pan).get()
        guard gain_at_t == gain_at_dt else { return false }
        guard gain_at_dt == vm_events[i].value.controls.get(Gain) else {
          return false
        }
        // Pan is periodic `saw.slow(3)`: live entry does NOT shift it.
        guard pan_delayed == pan_unshifted else { return false }
        guard pan_at_dt == vm_events[i].value.controls.get(Pan) else {
          return false
        }
      }
      true
    },
    max_success=60,
  )
}

///|
test "every gates its own branch on rhythm time" {
  let q = @build.query_buffer()
  let b = @build.control_reader()
  let score = finish_score(
    PlaybackInput::text("note(\"60\").gain(saw).every(3,rev()).gain(0.5)"),
  )
  let mat = @build.part_content(score.program, 0)
  for cycle in -3..<5 {
    let t = @time.Rational::from_int(cycle) + @time.Rational(1L, 4L)
    let pos = @build.position(t.numerator, t.denominator)
    @fixture.find_member_notes(q, mat, 0, pos, pos, score.ticks)
    assert_eq(@build.note_count(q), 1)
    let expected = if cycle % 3 == 0 { 0.375 } else { 0.125 }
    assert_eq(test_read_control(q, 0, b, Gain).get(), Some(expected))
  }
}

///|
test "the outermost pan is heard, and a side of a jux is one" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let start = @build.position(0L, 1L)
  let pans = text => {
    let score = finish_score(PlaybackInput::text(text))
    let part = @build.part_content(score.program, 0)
    @fixture.find_member_notes(q, part, 0, start, start, 0L)
    Array::makei(@build.note_count(q), i => {
      test_read_control(q, i, reader, Pan).get()
    })
  }
  let sides = "note(\"60\").pan(saw).gain(saw).jux(rev())"
  assert_eq(pans(sides), [Some(-1.0), Some(1.0)])
  assert_eq(pans("\{sides}.pan(0.25)"), [Some(0.25), Some(0.25)])
  assert_eq(pans("\{sides}.pan(\"~\")"), [Some(-1.0), Some(1.0)])
  assert_eq(pans("\{sides}.jux(rev())"), [
    Some(-1.0),
    Some(-1.0),
    Some(1.0),
    Some(1.0),
  ])
}

///|
test "each side of a jux reads what is set in it on its own time" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let start = @build.position(0L, 1L)
  let score = finish_score(
    PlaybackInput::text("note(\"60\").gain(saw).jux(rev())"),
  )
  let part = @build.part_content(score.program, 0)
  @fixture.find_member_notes(q, part, 0, start, start, 0L)
  assert_eq(
    Array::makei(@build.note_count(q), i => {
      test_read_control(q, i, reader, Gain).get()
    }),
    [Some(0.0), Some(1.0)],
  )
}

///|
test "a held note goes back to its side of a jux in the gaps of an outer pan" {
  // In a gap nothing is said outside, so that the side is heard, as with any two pans.
  let score = finish_score(
    PlaybackInput::text(
      "note(\"60\").slow(4).pan(sine).jux(rev()).pan(\"~ 0.3\")",
    ),
  )
  let q = @build.query_buffer()
  let start = @build.position(0L, 1L)
  let part = @build.part_content(score.program, 0)
  @fixture.find_member_notes(q, part, 0, start, start, score.ticks)
  assert_eq(@build.note_count(q), 2)
  let reader = @build.control_reader()
  let controls = @read.Controls()
  for i, side in [-1.0, 1.0] {
    let follower = @read.follower()
    @read.follow_note(follower, q, i, [Pan])
    let heard = Array::makei(4, half => {
      // A quarter of a cycle into each half.
      let tick = score.ticks * (2 * half + 1).to_int64() / 4L
      assert_true(controls.read_follow(follower, reader, tick))
      controls[Pan].get()
    })
    assert_eq(heard, [Some(side), Some(0.3), Some(side), Some(0.3)])
  }
}

///|
test "song occurrences reuse the route but each fade starts in its own section" {
  let score = finish_score(
    PlaybackInput::text(
      "song(section(\"v\",4,note(\"60\").fadeIn(2)),part(\"a\",\"v\"),part(\"b\",\"v\"))",
    ),
  )
  let image = @layout.ScoreImage(score.words)
  let section = image.part(0).section(image)
  assert_eq(section.0, image.part(1).section(image).0)
  let rate = @time.Rational(section.rate_num(image), section.rate_den(image))
  let q = @build.query_buffer()
  let b = @build.control_reader()
  for part in [0, 1] {
    let row = image.part(part)
    let start = @time.Rational(row.start_num(image), row.start_den(image))
    let now = if part == 0 { one_cycle } else { @time.Rational(5L, 1L) }
    let section_time = (now - start) * rate
    let pos = @build.position(section_time.numerator, section_time.denominator)
    @fixture.find_member_notes(
      q,
      @build.part_content(score.program, part),
      0,
      pos,
      pos,
      0L,
    )
    assert_eq(@build.note_count(q), 1)
    assert_eq(test_read_control(q, 0, b, Gain).get(), Some(0.5))
  }
}

///|
test "a step provider keeps its own weighted slots outside the event clock" {
  let score = rank_score("s(\"bd\").fast(3).gain(\"0.25@2 ~ 1\").slow(2)")
  let image = score.image
  let step = @build.ScoreTables(image).part(0).route.innermost()
  // Only `.slow(2)` stands outside of the control.
  let clock = step.clock(image)
  assert_eq(clock.node(image).rate_num(image), 1L)
  assert_eq(clock.node(image).rate_den(image), 2L)
  assert_false(clock.outward(image).exists())
  let control = step.control(image)
  assert_eq(control.child(image, 0).rate_num(image), 3L)
  let steps = control.provider(image)
  assert_eq(steps.step_count(image), 3)
  assert_true(
    steps.child_at_step(image, 1).unwrap().operation(image) is Silence,
  )
  let ends = steps.step_ends(image)
  assert_eq(Array::makei(3, i => ends.end(image, i)), [2, 3, 4])
}
