///|
test "a Loop entry uses the session grid, never a period or onset denominator" {
  let s = finish_score(
    PlaybackInput::text("note(\"60\").fast(9.999997).gain(ramp)"),
  )
  assert_eq(s.ticks, 11520000000L)
  let q = @build.query_buffer()
  @fixture.query_entry(
    q,
    @build.material(s.program, 0),
    0,
    @build.mixed(1L, 1L, s.ticks),
    @build.mixed(1L, 2L, s.ticks),
    0L,
  )
  assert_eq(@build.row_count(q), 1)
  assert_true(11520000000L % 9999991L != 0L)
}

///|
test "iter rotates periodic signals but ply retriggers without resetting fade age" {
  let s = finish_score(
    PlaybackInput::text("note(\"60\").fadeIn(4).pan(saw).iter(4).ply(4)"),
  )
  let q = @build.query_buffer()
  let b = @build.bus_reader()
  for i in 0..<16 {
    let t = @time.Rational(i.to_int64(), 4L)
    query_window(q, s, 0, 0, t, t + @time.Rational(1L, 10000L))
    assert_eq(
      test_read_control(q, 0, b, Gain).get(),
      Some(i.to_double() / 16.0),
    )
    assert_eq(
      test_read_control(q, 0, b, Pan).get(),
      Some(((i + i / 4) % 4).to_double() / 4.0),
    )
  }
}

///|
test "song: section age remains local even when read through a reversed route" {
  let s = finish_score(
    PlaybackInput::text(
      "song(section(\"a\",3,note(\"60 62\").fadeIn(2).rev()),part(\"p\",\"a\",1/7)).repeat()",
    ),
  )
  let b = @build.bus_reader()
  let q = @build.query_buffer()
  for i in 0..<6 {
    let t = @time.Rational(i.to_int64(), 2L)
    query_window(q, s, 0, 0, t, t + @time.Rational(1L, 10000L))
    assert_eq(@build.row_count(q), 1)
    let row = @build.row(q, 0)
    assert_eq(
      test_read_control(q, 0, b, Gain).get(),
      Some((i.to_double() / 4.0).min(1.0)),
    )
    assert_eq(
      sample_bus(
        b,
        s.words,
        @build.row_route(row),
        Gain,
        7L,
        2L,
        @time.Rational(0L, 1L),
      ).get(),
      Some(1.0),
    )
  }
}

///|
test "an admitted onset has a scaled age denominator larger than UInt64" {
  let s = finish_score(
    PlaybackInput::text(
      "note(\"60 62@16 62@16 62@16 62@16 62@16 62@16 62@4\").gain(ramp.slow(9999991))",
    ),
    hz=384000,
    window=@pattern.QueryWindow::from_span(@time.Rational(1L, 720L)).unwrap(),
  )
  let q = @build.query_buffer()
  let b = @build.bus_reader()
  let lo = @build.position(912475247L, 92160000000L)
  let hi = @build.position(1L, 100L)
  let entry = @time.Rational(912475247L, 92160000000L)
  @fixture.query_entry(q, @build.material(s.program, 0), 0, lo, hi, 912475247L)
  let mut found = 0
  for i in 0..<@build.row_count(q) {
    let e = @build.row(q, i)
    if @build.components(@build.row_start(e)).1 == 1L &&
      @build.components(@build.row_start(e)).2 == 101L {
      let g = test_read_control(q, i, b, Gain).get().unwrap()
      assert_true((g / 5.69393389241729e-19 - 1.0).abs() < 5.0e-16)
      assert_eq(@build.components(@build.age(b)).1, 53L)
      assert_eq(@build.components(@build.age(b)).2, 9308160000000L)
      assert_eq(
        sample_bus(b, s.words, @build.row_route(e), Gain, 1L, 101L, entry).get(),
        Some(g),
      )
      found += 1
    }
  }
  assert_eq(found, 1)
}

///|
test "clock: all route rates, every mirror position, shared entry scratch" {
  let programs = [
    for
      suffix in [
        ".fadeIn(4).rev().fast(3).slow(2)", ".rev().fadeIn(4).fast(3).slow(2)", ".fadeIn(4).fast(3).slow(2).rev()",
        ".fadeIn(4).slow(2).rev().fast(3).rev()",
      ] => finish_score(PlaybackInput::text("note(\"60\")" + suffix))
  ]
  let b = @build.bus_reader()
  @qc.quick_check_fn_error(
    fn(x : (UInt32, UInt32, Byte)) raise {
      let hz = [44100L, 48000L, 96000L, 192000L, 384000L][x.2.to_int() % 5]
      let t = 240000L * hz
      let entered = 100000000L * t - x.0.to_int64()
      let delta = x.1.to_int64() * 100L % (4L * t)
      let entry = @time.Rational(entered, t)
      let expected = (3.0 * delta.to_double() / (8.0 * t.to_double())).min(1.0)
      for s in programs {
        let w = s.words
        let got = sample_bus(
            b,
            w,
            @build.route_root(w, w[15]),
            Gain,
            entered + delta,
            t,
            entry,
          )
          .get()
          .unwrap()
        assert_true((got - expected).abs() <= 3.0e-16)
      }
      true
    },
    max_success=2000,
  )
}

///|
test "every is gated by position, while the fade uses route-local age" {
  for
    (text, inside) in [
      ("note(\"60\").fadeIn(4).every(2,fast(2))", true),
      ("note(\"60\").every(2,fast(2)).fadeIn(4)", false),
    ] {
    let s = finish_score(PlaybackInput::text(text))
    let w = s.words
    let b = @build.bus_reader()
    let q = @build.query_buffer()
    for i in [1L, 2L, 3L, 4L, 5L, 6L] {
      let lo = @build.position(i, 1L)
      let hi = @build.position(i * 10000L + 1L, 10000L)
      let entry = @time.Rational(3L, 4L)
      @fixture.query_entry(
        q,
        @build.material(s.program, 0),
        0,
        lo,
        hi,
        s.ticks / 4L * 3L,
      )
      assert_eq(@build.row_count(q), 1)
      let expected = ((i.to_double() - 0.75) *
      (if inside && i % 2L == 0L { 0.5 } else { 0.25 })).min(1.0)
      let row = @build.row(q, 0)
      assert_eq(test_read_control(q, 0, b, Gain).get(), Some(expected))
      assert_eq(
        sample_bus(b, w, @build.row_route(row), Gain, i, 1L, entry).get(),
        Some(expected),
      )
    }
  }
}
