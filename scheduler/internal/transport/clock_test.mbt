///|
test "tempo edits preserve the anchor and retime only remaining distance" {
  let clock = @transport.Clock::at_start(
      @transport.Tempo::from_bpm(120.0).unwrap(),
      48000.0,
    )
    .unwrap()
    .advance(480000)
    .unwrap()
  assert_true(
    clock.position(clock.sample()).unwrap() == @pattern.Rational::from_int(5),
  )
  let slower = clock.with_tempo(@transport.Tempo::from_bpm(60.0).unwrap())
  assert_true(
    slower.position(slower.sample()).unwrap() ==
    clock.position(clock.sample()).unwrap(),
  )
  assert_eq(slower.sample_at(@pattern.Rational::from_int(6)).unwrap(), 672000L)
  assert_true(
    slower.advance(96000).unwrap().position(576000L).unwrap() ==
    @pattern.Rational(11L, 2L),
  )
}

///|
test "conversion rounds onsets upward and retains millibpm precision" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo::from_bpm(120.1234).unwrap(),
    48000.0,
  ).unwrap()
  assert_eq(clock.tempo().bpm(), 120.123)
  assert_true(
    clock.position(128L).unwrap() ==
    @pattern.Rational(128L * 120123L, 11520000000L),
  )
  let clock = clock.with_tempo(@transport.Tempo::from_bpm(120.0).unwrap())
  for
    entry in [
      (1L, 3L, 32000L),
      (1L, 7L, 13715L),
      (-1L, 7L, -13714L),
      (0L, 1L, 0L),
    ] {
    let (n, d, expected) = entry
    assert_eq(clock.sample_at(@pattern.Rational(n, d)).unwrap(), expected)
  }
}

///|
test "many tempo edits keep exact position without denominator growth" {
  let mut clock = @transport.Clock::at_start(
    @transport.Tempo::from_bpm(120.0).unwrap(),
    48000.0,
  ).unwrap()
  for _ in 0..<10000 {
    clock = clock
      .with_tempo(@transport.Tempo::from_bpm(120.123).unwrap())
      .advance(128)
      .unwrap()
    clock = clock
      .with_tempo(@transport.Tempo::from_bpm(89.987).unwrap())
      .advance(128)
      .unwrap()
  }
  let expected = @pattern.Rational(
    10000L * 128L * (120123L + 89987L),
    11520000000L,
  )
  assert_true(clock.position(clock.sample()).unwrap() == expected)
  assert_eq(clock.sample_at(expected).unwrap(), 2560000L)
}

///|
test "invalid input and integer overflow return errors" {
  for bpm in [0.0, -1.0, 1000.001, 0.0 / 0.0, 1.0 / 0.0] {
    assert_true(@transport.Tempo::from_bpm(bpm) is Err(_))
  }
  let tempo = @transport.Tempo::from_bpm(1000.0).unwrap()
  for sr in [0.0, 48000.5, 384001.0, 0.0 / 0.0] {
    assert_true(@transport.Clock::at_start(tempo, sr) is Err(_))
  }
  let clock = @transport.Clock::at_start(tempo, 48000.0).unwrap()
  assert_true(clock.position(9223372036854775807L) is Err(_))
  assert_true(
    clock.sample_at(@pattern.Rational(9223372036854775807L, 1L)) is Err(_),
  )
  assert_true(clock.advance(-1) is Err(_))
}

///|
test "fractional tempo remains queryable after eight hours" {
  let clock = @transport.Clock::at_start(
      @transport.Tempo::from_bpm(120.123).unwrap(),
      48000.0,
    )
    .unwrap()
    .advance(1382400000)
    .unwrap()
  let arc = @pattern.TimeSpan(
    clock.position(clock.sample()).unwrap(),
    clock.position(clock.sample() + 128L).unwrap(),
  )
  assert_true(arc.duration() == @pattern.Rational(120123L, 90000000L))
  let events = @pattern.sequence([@score.note(60.0), @score.note(64.0)])
    .slow(@pattern.TimeScale::new(@pattern.Rational::from_int(3)).unwrap())
    .query(arc)
  assert_eq(events.length(), 1)
  assert_eq(pitch_of(events[0].value), Some(64.0))
  assert_true(events[0].part == arc)
}

///|
test "one cycle is a four-beat bar at the authored BPM" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo::from_bpm(120.0).unwrap(),
    48000.0,
  ).unwrap()
  // 120 BPM: four beats last two seconds.
  assert_true(clock.position(96000L).unwrap() == @pattern.Rational::from_int(1))
  assert_eq(clock.sample_at(@pattern.Rational(1L, 4L)).unwrap(), 24000L)
}

///|
fn pitch_of(event : @score.ScoreEvent) -> Double? {
  match event.sound {
    Note(_, pitch~) | Play(_, pitch~) => Some(pitch)
    Hit(_) => None
  }
}

///|
test "parsed block spans are total across transport bounds and ignore live anchors" {
  fn check(rate : Int32, size : Int32, milli : Int32) -> Unit raise {
    let tempo = @transport.Tempo::from_bpm(milli.to_double() / 1000.0).unwrap()
    let frames = @transport.BlockFrames::new(size).unwrap()
    let clock = @transport.Clock::at_start(
      @transport.Tempo::from_bpm(73.123).unwrap(),
      rate.to_double(),
    ).unwrap()
    let expected = @pattern.Rational(
      size.to_int64() * milli.to_int64(),
      rate.to_int64() * 240000L,
    )
    assert_true(clock.block_span(frames, tempo) == expected)
    assert_true(
      clock.with_tempo(tempo).position(size.to_int64()).unwrap() == expected,
    )
    let moved = clock.advance(1234567).unwrap()
    assert_true(moved.block_span(frames, tempo) == expected)
  }
  for rate in [1, 384000] {
    for size in [1, 65536] {
      for milli in [1, 1000000] {
        check(rate, size, milli)
      }
    }
  }
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32)) => {
    let (rate, size, milli) = values
    check(
      (rate % 384000U).reinterpret_as_int() + 1,
      (size % 65536U).reinterpret_as_int() + 1,
      (milli % 1000000U).reinterpret_as_int() + 1,
    )
    true
  })
  for size in [-1, 0, 65537] {
    assert_true(@transport.BlockFrames::new(size) is Err(InvalidBlockSize))
  }
}
