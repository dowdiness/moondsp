///|
test "a legal transport tick crossing a fast onset survives absolute numerator overflow" {
  let input = PlaybackInput::text("bpm(120.001);note(\"60\").fast(9.999997)")
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.001),
    @meter.SampleRate(48000.0),
  )
  let block = @meter.BlockFrames(128)
  let max_span = clock.grid().block_span(block, @meter.Tempo(1000.0))
  let score = finish_score(
    input,
    window=@pattern.QueryWindow::from_span(max_span).unwrap(),
  )
  let q = @build.query_buffer()
  clock.start()
  assert_true(clock.advance(7686163U * 128U) is Completed)
  let lo = clock.position()
  assert_true(clock.next_block(block) is Some(_))
  let hi = clock.position()
  let onset = @time.Rational(102483000000L, 9999997L)
  assert_true(lo < onset && onset < hi)
  query_window(q, score, 0, 0, lo, hi)
  assert_eq(@build.note_count(q), 2)
  assert_eq(
    @build.onset_numerator(@build.note_starts(@build.note(q, 1))),
    onset.numerator,
  )
  assert_eq(
    @build.components(@build.note_starts(@build.note(q, 1))).2,
    onset.denominator,
  )
  assert_eq(
    clock.sample_at(@meter.reachable(onset).unwrap()) - 7686163L * 128L,
    33L,
  )
}

///|
test "a split at a late onset dispatches it only on the right at all five rates" {
  let input = PlaybackInput::text("note(\"60\").gain(saw).fast(9.999997)")
  let q = @build.query_buffer()
  let reader = @build.control_reader()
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
    assert_eq(@build.note_count(q), 2)
    assert_eq(
      @build.components(@build.note_starts(@build.note(q, 1))).0,
      cut.numerator,
    )
    assert_eq(@build.components(@build.note_starts(@build.note(q, 1))).1, 0L)
    query_window(q, score, 0, 0, lo, cut)
    assert_eq(@build.note_count(q), 1)
    assert_eq(
      @build.components(@build.note_ends(@build.note(q, 0))).0,
      cut.numerator,
    )
    assert_eq(@build.components(@build.note_ends(@build.note(q, 0))).1, 0L)
    let den = grid * 1000000L
    let expected = @time.Rational(den - 9999997L, den)
    assert_eq(
      test_read_control(q, 0, reader, Gain).get(),
      Some(expected.numerator.to_double() / expected.denominator.to_double()),
    )
    query_window(q, score, 0, 0, cut, hi)
    assert_eq(@build.note_count(q), 1)
    assert_eq(
      @build.components(@build.note_starts(@build.note(q, 0))).0,
      cut.numerator,
    )
    assert_eq(@build.components(@build.note_starts(@build.note(q, 0))).1, 0L)
    assert_eq(test_read_control(q, 0, reader, Gain).get(), Some(0.0))
  }
}

///|
test "subdivision closes at the growth limit on the final tick of a distant cycle" {
  let q = @build.query_buffer()
  for hz in [44100, 48000, 96000, 192000, 384000] {
    let grid = hz.to_int64() * 240000L
    let window = @pattern.QueryWindow::from_span(@time.Rational(1L, grid)).unwrap()
    let c = 100000000L
    let lo = @build.position_in_cycle(c - 1L, grid - 1L, grid)
    let hi = @build.position_in_cycle(c, 0L, 1L)
    for
      text in [
        "note(\"60\").fast(156250).ply(64)", "note(\"60\").iter(997).ply(7)",
      ] {
      let s = finish_score(PlaybackInput::text(text), hz~, window~)
      @fixture.find_member_notes(
        q,
        @build.part_content(s.program, 0),
        0,
        lo,
        hi,
        0L,
      )
      assert_eq(@build.note_count(q), 1)
      let row = @build.note(q, 0)
      assert_eq(
        @build.components(@build.note_seen_from(row)),
        @build.components(lo),
      )
      assert_eq(
        @build.components(@build.note_seen_until(row)),
        @build.components(hi),
      )
    }
    let input = PlaybackInput::text("note(\"60\").fast(156251).ply(64)")
    let result = Ok(finish_score(input, hz~, window~)) catch { e => Err(e) }
    assert_true(
      result is Err(OverLimit(Song(Budget({ budget: TimePrecision, .. })))),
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
      result is Err(OverLimit(Song(Budget({ budget: TimePrecision, .. })))),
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
  let lo = @build.position_in_cycle(100000000L, grid - 1L, grid)
  let hi = @build.position_in_cycle(100000001L, 0L, 1L)
  @fixture.find_member_notes(
    q,
    @build.part_content(score.program, 0),
    0,
    lo,
    hi,
    grid,
  )
  assert_eq(@build.note_count(q), 1)
  let row = @build.note(q, 0)
  assert_eq(
    @build.components(@build.note_seen_from(row)),
    @build.components(lo),
  )
  assert_eq(
    test_read_control(q, 0, @build.control_reader(), Gain).get(),
    Some(1.0 / 30720000000.0),
  )
}

///|
test "grid proof uses cancellation and rejects the first unsafe phase sum" {
  for delta in [-1L, 0L, 1L] {
    let path = @build.TimeBounds(@clock_grid.MAX_TIME / 3L + delta)
    let result = Ok(path.scaled(num=1L, den=2L)) catch { e => Err(e) }
    assert_eq(result is Ok(_), delta <= 0L)
  }
  let path = @build.TimeBounds(@clock_grid.MAX_TIME / 5L * 4L)
  assert_eq(path.scaled(num=4L, den=1L).grid, path.grid / 4L)
}

///|
test "a short chain can exceed row work without exceeding calls or live storage" {
  let text = "note(\"60\").fast(44800)"
  for n in [11, 12, 13, 30] {
    let input = PlaybackInput::text(text + Array::make(n, ".fast(1)").join(""))
    let result = Ok(finish_score(input)) catch { e => Err(e) }
    if n <= 12 {
      let score = result.unwrap()
      assert_eq(score.cost.note_visits, 1993 * (n + 2))
      let q = @build.query_buffer()
      query_window(q, score, 0, 0, @time.Rational(0L, 1L), score.window.span)
      assert_eq(@build.note_visits(q), 1992 * (n + 2))
    } else {
      assert_true(
        result is Err(OverLimit(Song(Budget({ budget: QueryPasses, .. })))),
      )
    }
  }
}

///|
/// #569. At block 7,686,082 an endpoint scaled as one absolute numerator
/// first overflows. Check continuous windows on both sides, including the
/// first lost onset (10249) and ten more, through the scheduler's cursor.
test "a fractional tempo and maximal denominator preserve late onsets" {
  let input = PlaybackInput::text("bpm(120.001); note(\"0\").fast(0.9999997)")
  let frames = @meter.BlockFrames(128)
  let base_clock = @transport.Clock::at_start(
    @meter.Tempo(120.001),
    @meter.SampleRate(48000.0),
  )
  let width = base_clock.grid().block_span(frames, @meter.Tempo(1000.0))
  let score = finish_score(
    input,
    window=@pattern.QueryWindow::from_span(width).unwrap(),
  )
  fn onset_tick(k : Int64) -> Int64 {
    let n = 10000000L * 48000L * 240000L
    let d = 9999997L
    k * (n / d) + (k * (n % d) + d - 1L) / d
  }
  // Deterministic continuous regression check for #569 across onsets 10248..=10259.
  let reg_clock = @transport.Clock::at_start(
    @meter.Tempo(120.001),
    @meter.SampleRate(48000.0),
  )
  let reg_run = @fixture.performance(reg_clock.grid(), frames)
  @fixture.restart(reg_run, score.program)
  let reg_q = @read.notes(reg_run)
  let reg_span = @read.span()
  reg_clock.start()
  assert_true(reg_clock.advance(7685900U * 128U) is Completed)
  assert_eq((onset_tick(10249L) + 120000L) / 120001L, 983896097L)
  let mut next = 10248L
  while reg_clock.tick() <= onset_tick(10259L) {
    assert_true(
      @read.begin_block(reg_run, reg_clock.tick(), reg_clock.tempo())
      is Completed,
    )
    while @read.next_member(reg_run) {
      for i in 0..<@read.note_count(reg_q) {
        if @read.is_onset(reg_q, i) {
          assert_true(@read.project_span(reg_q, i, reg_span) is Completed)
          let tick = @read.start_tick(reg_span)
          assert_true(
            tick >= reg_clock.tick() &&
            tick < reg_clock.tick() + reg_clock.block_ticks(frames),
          )
          assert_eq(tick, onset_tick(next))
          assert_eq(@read.finish_tick(reg_span), onset_tick(next + 1L))
          next += 1L
        }
      }
    }
    assert_true(reg_clock.advance(128U) is Completed)
  }
  assert_eq(next, 10260L)

  // Property check across later onset indices for exact projection, block membership, and no duplicates.
  @cqc.check(
    (onset : LateOnsetIndex) => {
      let target_k = onset.0
      let clock = @transport.Clock::at_start(
        @meter.Tempo(120.001),
        @meter.SampleRate(48000.0),
      )
      let run = @fixture.performance(clock.grid(), frames)
      @fixture.restart(run, score.program)
      let q = @read.notes(run)
      let span = @read.span()
      clock.start()
      // Jump to just before onset `target_k`.
      let target_sample = (onset_tick(target_k) + 120000L) / 120001L
      let start_block = (target_sample / 128L - 2L).to_uint()
      assert_true(clock.advance(start_block * 128U) is Completed)
      let mut matches = 0
      for _ in 0..<8 {
        assert_true(
          @read.begin_block(run, clock.tick(), clock.tempo()) is Completed,
        )
        while @read.next_member(run) {
          for i in 0..<@read.note_count(q) {
            if @read.is_onset(q, i) {
              assert_true(@read.project_span(q, i, span) is Completed)
              let tick = @read.start_tick(span)
              assert_true(
                tick >= clock.tick() &&
                tick < clock.tick() + clock.block_ticks(frames),
              )
              if tick == onset_tick(target_k) {
                assert_eq(@read.finish_tick(span), onset_tick(target_k + 1L))
                matches += 1
              }
            }
          }
        }
        assert_true(clock.advance(128U) is Completed)
      }
      assert_eq(matches, 1)
      true
    },
    count=25,
  )
}

///|
/// The outer cycle 100000000 is not a multiple of seven. The scaled cycle
/// 99999970 is, so folding away either integer part changes the selection.
test "every inside a fractional rate uses the exact child cycle at a late cut" {
  let input = PlaybackInput::text(
    "note(\"0\").gain(1).every(7, gain(0.25)).fast(0.9999997)",
  )
  let score = finish_score(input)
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let grid = score.ticks
  @feat.small_check_error(
    (mult : LateCycleMultiple) => {
      // Multiples of 10^7 map exact outer cycles 10^7 * m to child cycles 9999997 * m.
      let m = mult.0
      let outer_cycle = m * 10000000L
      let child_cycle = m * 9999997L
      let expected_right = if child_cycle % 7L == 0L { 0.25 } else { 1.0 }
      let expected_left = if (child_cycle - 1L) % 7L == 0L { 0.25 } else { 1.0 }
      let tick = outer_cycle * grid
      let lo = @time.Rational(tick - 1L, grid)
      let cut = @time.Rational(outer_cycle, 1L)
      let hi = @time.Rational(tick + 1L, grid)
      query_window(q, score, 0, 0, lo, hi)
      assert_eq(@read.note_count(q), 2)
      assert_eq(
        test_read_control(q, 0, reader, Gain).get(),
        Some(expected_left),
      )
      assert_eq(
        test_read_control(q, 1, reader, Gain).get(),
        Some(expected_right),
      )
      query_window(q, score, 0, 0, lo, cut)
      assert_eq(@read.note_count(q), 1)
      assert_false(@read.is_onset(q, 0))
      query_window(q, score, 0, 0, cut, hi)
      assert_eq(@read.note_count(q), 1)
      assert_true(@read.is_onset(q, 0))
      assert_eq(
        test_read_control(q, 0, reader, Gain).get(),
        Some(expected_right),
      )
    },
    max_size=10,
  )
}

///|
/// A rate outside degradeBy changes window coordinates, never the seed or
/// the whole child onset used by the draw. Compare one tick either side
/// of exact cycle boundaries against the same source on its own clock.
test "late rate changes preserve deterministic drops across split windows" {
  let body = "note(\"0\").degradeBy(0.5)"
  let plain = finish_score(PlaybackInput::text(body))
  let scaled = finish_score(PlaybackInput::text(body + ".fast(0.9999997)"))
  let q = @build.query_buffer()
  let grid = scaled.ticks
  fn count(score : CompiledScore, lo : Int64, hi : Int64) -> Int32 {
    query_window(
      q,
      score,
      0,
      0,
      @time.Rational(lo, grid),
      @time.Rational(hi, grid),
    )
    @read.note_count(q)
  }
  let kept = Ref(0)
  @feat.small_check_error(
    (mult : LateCycleMultiple) => {
      let i = mult.0
      let outer = i * 10000000L * grid
      let inner = i * 9999997L * grid
      let left = count(plain, inner - 1L, inner)
      let right = count(plain, inner, inner + 1L)
      assert_eq(count(scaled, outer - 1L, outer), left)
      assert_eq(count(scaled, outer, outer + 1L), right)
      assert_eq(count(scaled, outer - 1L, outer + 1L), left + right)
      kept.val += left + right
    },
    max_size=10,
  )
  assert_true(kept.val > 0 && kept.val < 20)
}

///|
#derive(Debug)
priv struct LateOnsetIndex(Int64)

///|
impl @cqc.Arbitrary for LateOnsetIndex with fn arbitrary(size, rs) {
  @cqc.int_range(0, 49, inclusive=true)
  .map(k => LateOnsetIndex(10249L + k.to_int64()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for LateOnsetIndex with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 10249L).map(d => LateOnsetIndex(10249L + d))
}

///|
#derive(Debug)
priv struct LateCycleMultiple(Int64)

///|
impl @feat.Enumerable for LateCycleMultiple with fn enumerate() {
  @feat.finite(
    @list.List([ for i in 1..<=10 => LateCycleMultiple(i.to_int64()) ]),
  )
}

///|
test "growth overflow reports Overflow instead of the limit value" {
  let input = PlaybackInput::text("note(\"60\").fast(156251).ply(64)")
  let result = Ok(finish_score(input)) catch { e => Err(e) }
  match result {
    Err(OverLimit(Song(Budget(use_)))) => {
      assert_eq(use_.budget, TimePrecision)
      assert_eq(use_.usage, Overflow)
    }
    _ => fail("expected TimePrecision Overflow")
  }
}

///|
test "small shifts share a grid, and the signals of a phrase have nothing to do with each other" {
  let shifts = "note(\"60 62\").early(0.001).early(0.003).early(0.007)"
  let score = finish_score(PlaybackInput::text(shifts))
  let q = @build.query_buffer()
  query_window(q, score, 0, 0, @time.Rational(1L, 4L), @time.Rational(1L, 1L))
  let starts = [
    for i in 0..<@build.note_count(q) => {
      @build.components(@build.note_starts(@build.note(q, i)))
    }
  ]
  // 0.489 and 0.989. The one of -0.011 is before the window.
  assert_eq(starts[starts.length() - 2:].to_owned(), [
    (0L, 489L, 1000L),
    (0L, 989L, 1000L),
  ])
  // Cycles whose product is 215,656,441.
  let signals = "note(\"60 62\").gain(sine.slow(7)).pan(saw.slow(11)).lpf(sine.range(100, 900).slow(13)).room(sine.slow(17)).delay(sine.slow(19)).hpf(sine.range(20, 90).slow(23)).attack(sine.range(0.01, 0.1).slow(29))"
  for text in [shifts, signals] {
    ignore(finish_score(PlaybackInput::text(text)))
    assert_true(Draft(text).check_playback_within(calibrated_window()) is Ok(_))
  }
}
