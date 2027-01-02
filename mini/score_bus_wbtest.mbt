///|
fn query_control_at(
  q : @build.ScoreQuery,
  reader : @build.ControlReader,
  score : CompiledScore,
  key : @control.Control,
  num : Int64,
  den : Int64,
  entry_tick : Int64,
  row_index~ : Int32 = 0,
) -> @control.ControlValue {
  let pos = @build.position(num, den)
  @fixture.find_member_notes(
    q,
    @build.part_content(score.program, 0),
    0,
    pos,
    pos,
    entry_tick,
  )
  test_read_control(q, row_index, reader, key)
}

///|
test "packed control samples agree with the reader across slots, mirrors and signed cycles" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let eps = @time.Rational(1L, 1000000L)
  for
    text in [
      "note(\"60\").gain(\"0.25@2 [~ 1] 0.5(2,5),~ 0.125\").rev().fadeOut(4).fast(3)",
      "note(\"60\").gain(\"[0.1 0.2]/2 0.3*3 [0.4 ~ 0.5]@3\").slow(2).rev()", "note(\"60\").gain(\"1(3,8,2) 0.5(2,4)\").rev().rev()",
      "note(\"60\").gain(\"0.25 0.75,~ [1 ~]*3\").fast(3)", "note(\"60\").gain(saw).gain(\"1 ~\").rev()",
      "note(\"60\").gain(square.slow(2)).rev().fast(3)", "note(\"60\").gain(sine.range(0.25,0.75)).slow(3)",
    ] {
    let score = finish_score(PlaybackInput::text(text))
    let program = PlaybackInput::text(text).reader()
    for i in -240..<=240 {
      let t = @time.Rational(i.to_int64(), 120L)
      let events = program.events(during=@time.Span(t, t + eps))
      let expected = events[0].value.controls.get(Gain)
      let actual = query_control_at(
        q,
        reader,
        score,
        Gain,
        i.to_int64(),
        120L,
        0L,
      )
      assert_true(actual.get() == expected, msg="\{text} at \{t}")
    }
  }
}

///|
test "weighted comparisons retain bits beyond Double and signed cross-products" {
  @qc.quick_check_fn_error(
    fn(input : (UInt64, UInt64, UInt32, UInt32)) raise {
      let den = (input.0 >> 1).reinterpret_as_int64().max(1L)
      let phase = (input.1 >> 1).reinterpret_as_int64() % den
      let total = (input.2 >> 1).to_int64().max(1L)
      let bound = (input.3 >> 1).to_int64() % total
      let expected = Compare::compare(
        @time.Rational(phase, den),
        @time.Rational(bound, total),
      )
      assert_eq(@clock_grid.compare_slot(phase, total, den, bound), expected)
      true
    },
    max_success=500,
  )
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let score = finish_score(PlaybackInput::text("note(\"60\").gain(\"0 1\")"))
  for delta in [-1L, 0L, 1L] {
    let value = query_control_at(
      q,
      reader,
      score,
      Gain,
      (1L << 60) + delta,
      1L << 61,
      score.ticks,
    )
    assert_eq(value.get(), Some(if delta < 0L { 0.0 } else { 1.0 }))
  }
}

///|
test "a large absolute cycle does not round saw up to the next cycle" {
  let q = @build.query_buffer()
  let score = finish_score(PlaybackInput::text("note(\"60\").gain(saw)"))
  let value = query_control_at(
    q,
    @build.control_reader(),
    score,
    Gain,
    100000000L * 720000000L - 1L,
    720000000L,
    score.ticks,
  )
  assert_eq(value.get(), Some(719999999.0 / 720000000.0))
}

///|
test "opaque material cannot hide an over-deep control clock" {
  for depth in [255, 256, 257] {
    // Names of 60 mirrors each, as one call after another can only go so deep.
    let names = (depth - 1) / 60
    let rest = (depth - 1) % 60
    let defs = Array::makei(names, i => {
      "let a\{i+1}=a\{i}\{".rev()".repeat(60)};"
    }).join("")
    let text = "let a0=note(\"60\").gain(saw);\{defs}a\{names}\{".rev()".repeat(rest)}.jux(rev())"
    let result = Ok(rank_score(text)) catch { e => Err(e) }
    if depth > 256 {
      assert_true(result is Err(OverLimit(Song(Nesting(limit=256)))))
    } else {
      assert_true(result is Ok(_))
    }
  }
}

///|
test "a control is read through as many mirrors as a score can have" {
  let q = @build.query_buffer()
  // Names go deeper than one text can nest.
  let mirrored = count => {
    let names = Array::makei(count, i => "let a\{i + 1}=a\{i}.rev();").join("")
    PlaybackInput::text("let a0=note(\"60\").gain(saw);\{names}a\{count}")
  }
  for expected in [(83, 253, 0.75), (84, PLAYBACK_DEPTH_LIMIT, 0.25)] {
    let (count, depth, gain) = expected
    let score = finish_score(mirrored(count))
    assert_eq(score.cost.depth, depth)
    let value = query_control_at(
      q,
      @build.control_reader(),
      score,
      Gain,
      1L,
      4L,
      0L,
    )
    assert_eq(value.get(), Some(gain))
  }
  let deeper = Ok(finish_score(mirrored(85))) catch { error => Err(error) }
  assert_true(deeper is Err(OverLimit(Song(Nesting(limit=256)))))
}

///|
test "the reader and the player agree at late saw and sub-ulp square boundaries" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  for
    (shape, t, expected) in [
      (
        "saw",
        @time.Rational(100000000L * 720000000L - 1L, 720000000L),
        719999999.0 / 720000000.0,
      ),
      ("square", @time.Rational((1L << 60) - 1L, 1L << 61), 0.0),
      ("square", @time.Rational(1L, 2L), 1.0),
      ("square", @time.Rational((1L << 60) + 1L, 1L << 61), 1.0),
    ] {
    let text = "note(\"60\").gain(\{shape})"
    let score = finish_score(PlaybackInput::text(text))
    let actual = query_control_at(
      q,
      reader,
      score,
      Gain,
      t.numerator,
      t.denominator,
      0L,
    )
    assert_eq(actual.get(), Some(expected))
    // The note is read from `t` on, so its control is the one at `t`.
    let read = PlaybackInput::text(text)
      .reader()
      .events(during=@time.Span(t, @time.Rational::from_int64(t.floor() + 1L)))
    assert_eq(read.map(event => event.value.controls.get(Gain)), [
      Some(expected),
    ])
  }
}
