///|
test "a legal transport tick crossing a fast onset survives absolute numerator overflow" {
  let input = PlaybackInput::text("bpm(120.001);note(\"60\").fast(9.999997)")
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.001),
    @transport.SampleRate(48000.0),
  )
  let block = @transport.BlockFrames(128)
  let max_span = clock.block_span(block, tempo=@transport.Tempo(1000.0))
  let score = finish_score(
    input,
    window=@pattern.QueryWindow::from_span(max_span).unwrap(),
  )
  let q = @build.query_buffer()
  clock.start()
  assert_true(clock.advance(7686163U * 128U) is Completed)
  let lo = clock.position()
  assert_true(clock.begin_block(block) is Completed)
  let hi = clock.position()
  let onset = @time.Rational(102483000000L, 9999997L)
  assert_true(lo < onset && onset < hi)
  query_window(q, score, 0, 0, lo, hi)
  assert_eq(@build.row_count(q), 2)
  assert_eq(
    @build.onset_numerator(@build.row_start(@build.row(q, 1))),
    onset.num,
  )
  assert_eq(@build.components(@build.row_start(@build.row(q, 1))).2, onset.den)
  assert_eq(
    clock.sample_at(@transport.reachable(onset).unwrap()) - 7686163L * 128L,
    33L,
  )
}

///|
test "a split at a late onset dispatches it only on the right at all five rates" {
  let input = PlaybackInput::text("note(\"60\").gain(saw).fast(9.999997)")
  let q = @build.query_buffer()
  let bus = @build.bus_reader()
  for hz in [44100, 48000, 96000, 192000, 384000] {
    let grid = 240000L * hz.to_int64()
    let window = @pattern.QueryWindow::from_span(
      @time.Rational(128000000L, grid),
    ).unwrap()
    let score = finish_score(input, window~, hz~)
    // 100 million cycles map to exactly 999,999,700 child cycles.
    let tick = 100000000L * grid
    let lo = @time.Rational(tick - 1L, grid)
    let cut = @time.Rational(100000000L, 1L)
    let hi = @time.Rational(tick + 1L, grid)
    query_window(q, score, 0, 0, lo, hi)
    assert_eq(@build.row_count(q), 2)
    assert_eq(@build.components(@build.row_start(@build.row(q, 1))).0, cut.num)
    assert_eq(@build.components(@build.row_start(@build.row(q, 1))).1, 0L)
    query_window(q, score, 0, 0, lo, cut)
    assert_eq(@build.row_count(q), 1)
    assert_eq(@build.components(@build.row_finish(@build.row(q, 0))).0, cut.num)
    assert_eq(@build.components(@build.row_finish(@build.row(q, 0))).1, 0L)
    let den = grid * 1000000L
    let expected = @time.Rational(den - 9999997L, den)
    assert_eq(
      @build.control(q, 0, bus, Gain).get(),
      Some(expected.num.to_double() / expected.den.to_double()),
    )
    query_window(q, score, 0, 0, cut, hi)
    assert_eq(@build.row_count(q), 1)
    assert_eq(@build.components(@build.row_start(@build.row(q, 0))).0, cut.num)
    assert_eq(@build.components(@build.row_start(@build.row(q, 0))).1, 0L)
    assert_eq(@build.control(q, 0, bus, Gain).get(), Some(0.0))
  }
}

///|
test "subdivision closes at the growth limit on the final tick of a distant cycle" {
  let q = @build.query_buffer()
  for hz in [44100, 48000, 96000, 192000, 384000] {
    let grid = hz.to_int64() * 240000L
    let window = @pattern.QueryWindow::from_span(@time.Rational(1L, grid)).unwrap()
    let c = 100000000L
    let lo = @build.mixed(c - 1L, grid - 1L, grid)
    let hi = @build.mixed(c, 0L, 1L)
    for
      text in [
        "note(\"60\").fast(156250).ply(64)", "note(\"60\").iter(997).ply(7)",
      ] {
      let s = finish_score(PlaybackInput::text(text), hz~, window~)
      @fixture.query_entry(q, @build.material(s.program, 0), 0, lo, hi, 0L)
      assert_eq(@build.row_count(q), 1)
      let row = @build.row(q, 0)
      assert_eq(@build.components(@build.row_lo(row)), @build.components(lo))
      assert_eq(@build.components(@build.row_hi(row)), @build.components(hi))
    }
    let input = PlaybackInput::text("note(\"60\").fast(156251).ply(64)")
    let result = Ok(finish_score(input, hz~, window~)) catch { e => Err(e) }
    assert_true(
      result is Err(OverLimit(PatternExpansion({ metric: Magnitude, .. }))),
    )
  }
}

///|
test "reject unsafe placement and provider grids during admission" {
  for
    body in [
      "note(\"60\").fast(9.999997)", "note(\"60\").gain(saw.fast(9.999997))",
    ] {
    let text = "song(section(\"a\",1,\{body}),part(\"p\",\"a\",1/999983))"
    let result = Ok(finish_score(PlaybackInput::text(text))) catch {
      e => Err(e)
    }
    assert_true(
      result is Err(OverLimit(ArrangementExpansion({ metric: Magnitude, .. }))),
    )
    ignore(finish_score(PlaybackInput::text(body), hz=384000))
  }
}

///|
test "mixed endpoints survive a mirror, a rate and a continuous read without flattening" {
  let input = PlaybackInput::text("note(\"60\").gain(saw).fast(3).rev()")
  let score = finish_score(input, hz=384000)
  let q = @build.query_buffer()
  let grid = 92160000000L
  let lo = @build.mixed(100000000L, grid - 1L, grid)
  let hi = @build.mixed(100000001L, 0L, 1L)
  @fixture.query_entry(q, @build.material(score.program, 0), 0, lo, hi, grid)
  assert_eq(@build.row_count(q), 1)
  let row = @build.row(q, 0)
  assert_eq(@build.components(@build.row_lo(row)), @build.components(lo))
  assert_eq(
    @build.control(q, 0, @build.bus_reader(), Gain).get(),
    Some(1.0 / 30720000000.0),
  )
}

///|
test "grid proof uses cancellation and rejects the first unsafe phase sum" {
  for delta in [-1L, 0L, 1L] {
    let path : ClockPath = { grid: @build.BUS_MAX / 3L + delta, growth: 1L, }
    let result = Ok(path.scaled(1L, 2L)) catch { e => Err(e) }
    assert_eq(result is Ok(_), delta <= 0L)
  }
  let path : ClockPath = { grid: @build.BUS_MAX / 5L * 4L, growth: 1L, }
  assert_eq(path.scaled(4L, 1L).grid, path.grid / 4L)
}

///|
test "a short chain can exceed row work without exceeding calls or live storage" {
  let text = "note(\"60\").fast(5600)"
  for n in [11, 12, 13, 30] {
    let input = PlaybackInput::text(text + Array::make(n, ".fast(1)").join(""))
    let result = Ok(finish_score(input)) catch { e => Err(e) }
    if n <= 12 {
      let score = result.unwrap()
      assert_eq(score.cost.passes, 250 * (n + 2))
      let q = @build.query_buffer()
      query_window(q, score, 0, 0, @time.Rational(0L, 1L), score.window.span())
      assert_eq(@build.passes(q), 249 * (n + 2))
    } else {
      assert_true(
        result is Err(OverLimit(PatternExpansion({ metric: Work, .. }))),
      )
    }
  }
}
