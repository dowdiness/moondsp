///|
test "live entry shifts ramps only; shared aliases preserve their own clocks" {
  let text = "let a=note(\"60\").fadeOut(4).pan(saw.slow(3));stack(a.fast(2),a.rev(),a.slow(2)).gain(0.5)"
  let score = finish_score(PlaybackInput::text(text))
  let program = PlaybackInput::text(text).compile_program()
  let vm = @score.ScoreVM()
  let eps = @time.Rational(1L, 1000000L)
  let w = score.words
  let routes = @build.ScoreTables(w).part(0).route
  assert_true(routes > 0)
  for i in 0..<3 {
    let inner = -w[routes + i]
    assert_eq(w[inner + 1], w[-w[routes] + 1])
    assert_eq(w[w[inner]], w[w[-w[routes]]])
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
test "every gates its own branch on rhythm time and jux clears inner pan only" {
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
  let jux = finish_score(
    PlaybackInput::text("note(\"60\").pan(saw).gain(saw).jux(rev()).pan(0.25)"),
  )
  let jux_words = jux.words
  let table = @build.ScoreTables(jux_words).part(0).route
  let zero_pos = @build.position(0L, 1L)
  @fixture.find_member_notes(
    q,
    @build.part_content(jux.program, 0),
    0,
    zero_pos,
    zero_pos,
    0L,
  )
  assert_eq(@build.note_count(q), 2)
  for i in 0..<2 {
    let route = jux_words[table + i]
    assert_eq(test_read_control(q, i, b, Pan).get(), Some(0.25))
    assert_eq(test_read_control(q, i, b, Gain).get(), Some(i.to_double()))
    assert_eq(jux_words[jux_words[-route]], 0)
  }
}

///|
test "a shared route costs one table per fork, not one binding per leaf" {
  let defs = Array::makei(7, i => "let a\{i+1}=stack(a\{i},a\{i});").join("")
  let input = PlaybackInput::text("let a0=note(\"60\").gain(saw);\{defs}a7")
  let tracked = input.resolve()
  guard tracked.score.body is Pattern(id) else { fail("expected loop") }
  let expr : ScoreWriter = { words: FixedArray::make(1024, 0), used: 16, }
  let root = expr.write_expressions(tracked)[id.0]
  // Root pointer, seven pairs of sibling routes, one provider record.
  for capacity in [17, 18, 19] {
    let writer : ScoreWriter = {
      words: FixedArray::make(capacity, -1),
      used: 1,
    }
    let result = Ok(
      writer.write_routes(root, 0, 42, effects=EffectTable(), section=0),
    ) catch {
      e => Err(e)
    }
    if capacity < 18 {
      assert_eq(result, Err(OverLimit(Exhausted(CompiledSize, 42))))
      continue
    }
    assert_eq(result, Ok(()))
    assert_eq(writer.used, 18)
    let mut route = writer.words[0]
    for _ in 0..<7 {
      assert_eq(writer.words[route], writer.words[route + 1])
      route = writer.words[route]
    }
    assert_eq(route, -15)
  }
}

///|
test "song occurrences reuse the route but each fade starts in its own section" {
  let score = finish_score(
    PlaybackInput::text(
      "song(section(\"v\",4,note(\"60\").fadeIn(2)),part(\"a\",\"v\"),part(\"b\",\"v\"))",
    ),
  )
  let w = score.words
  let first = w[15] + 7
  assert_eq(w[first + 1], w[first + 11])
  let q = @build.query_buffer()
  let b = @build.control_reader()
  for part in [0, 1] {
    let row = first + part * 10
    let section = w[row + 1]
    let start = packed_time(w, row + 2)
    let now = if part == 0 { one_cycle } else { @time.Rational(5L, 1L) }
    let section_time = (now - start) * packed_time(w, section + 1)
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
  let w = rank_score("s(\"bd\").fast(3).gain(\"0.25@2 ~ 1\").slow(2)").words
  let binding = -@build.ScoreTables(w).part(0).route
  let merge = w[binding + 1]
  let path = w[binding + 2]
  assert_eq(w[w[path + 1]], 16)
  assert_eq(w[path], 0)
  assert_eq(w[w[merge + 4]], 15)
  let provider = w[merge + 5]
  assert_eq(w[provider], 14)
  assert_eq(w[w[provider + 5]], 0)
  assert_eq([w[provider + 7], w[provider + 8], w[provider + 9]], [2, 3, 4])
}
