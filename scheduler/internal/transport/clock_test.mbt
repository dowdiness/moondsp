///|
test "tempo edits preserve the anchor and retime only remaining distance" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo::from_bpm(120.0).unwrap(),
    48000.0,
  ).unwrap()
  let clock = advanced(clock, 480000U)
  assert_true(
    clock.position(clock.sample()).unwrap() == @pattern.Rational::from_int(5),
  )
  let slower = clock.with_tempo(@transport.Tempo::from_bpm(60.0).unwrap())
  assert_true(
    slower.position(slower.sample()).unwrap() ==
    clock.position(clock.sample()).unwrap(),
  )
  assert_eq(slower.sample_at(@pattern.Rational::from_int(6)).unwrap(), 672000L)
  let slower = advanced(slower, 96000U)
  assert_true(slower.position(576000L).unwrap() == @pattern.Rational(11L, 2L))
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
  let head = @transport.Playhead(
    @transport.Clock::at_start(
      @transport.Tempo::from_bpm(120.0).unwrap(),
      48000.0,
    ).unwrap(),
  )
  for _ in 0..<10000 {
    head.assign(
      head.clock().with_tempo(@transport.Tempo::from_bpm(120.123).unwrap()),
    )
    assert_true(head.advance(128U) is None)
    head.assign(
      head.clock().with_tempo(@transport.Tempo::from_bpm(89.987).unwrap()),
    )
    assert_true(head.advance(128U) is None)
  }
  let clock = head.clock()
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
}

///|
test "fractional tempo remains queryable after eight hours" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo::from_bpm(120.123).unwrap(),
    48000.0,
  ).unwrap()
  let clock = advanced(clock, 1382400000U)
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
    assert_true(advanced(clock, 1234567U).block_span(frames, tempo) == expected)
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

///|
const RATE_SCALE : Int64 = 11520000000L

///|
fn at_position(head : @transport.Playhead, ticks : BigInt) -> Bool {
  let num = head.position_num()
  let den = head.position_den()
  let clock = head.clock()
  // `Rational` reduces, so an unchanged numerator means lowest terms.
  den > 0L &&
  @pattern.Rational(num, den).num == num &&
  BigInt::from_int64(num) * BigInt::from_int64(RATE_SCALE) ==
  ticks * BigInt::from_int64(den) &&
  clock.position(clock.sample()).unwrap() == @pattern.Rational(num, den)
}

///|
test "a playhead advanced in place reaches the closed-form position across tempo edits" {
  @qc.quick_check_fn_error((steps : Array[(UInt32, UInt32)]) => {
    let head = @transport.Playhead(
      @transport.Clock::at_start(
        @transport.Tempo::from_bpm(120.0).unwrap(),
        48000.0,
      ).unwrap(),
    )
    let mut sample = 0L
    let mut ticks = BigInt::from_int(0)
    for step in steps {
      let (count, milli) = step
      let count = count % 10000000U
      let milli = (milli % 1000000U).reinterpret_as_int() + 1
      head.assign(
        head
        .clock()
        .with_tempo(
          @transport.Tempo::from_bpm(milli.to_double() / 1000.0).unwrap(),
        ),
      )
      assert_true(head.advance(count) is None)
      sample += count.to_uint64().reinterpret_as_int64()
      ticks = ticks + BigInt::from_uint(count) * BigInt::from_int(milli)
      assert_eq(head.sample(), sample)
      assert_true(at_position(head, ticks))
    }
    true
  })
}

///|
test "an advance past the representable range reports it and moves nothing" {
  let limit = BigInt::from_int64(9223372036854775807L)
  @qc.quick_check_fn_error((values : (UInt32, Array[UInt32])) => {
    let (milli, counts) = values
    let milli = 500000 + (milli % 500001U).reinterpret_as_int()
    let tempo = @transport.Tempo::from_bpm(milli.to_double() / 1000.0).unwrap()
    let head = @transport.Playhead(
      @transport.Clock::at_start(tempo, 48000.0).unwrap(),
    )
    let step = 4294967295U
    let near = 9223372036854775807L / milli.to_int64() / 4294967295L - 1L
    for _ in 0L..<near {
      assert_true(head.advance(step) is None)
    }
    let mut ticks = BigInt::from_int64(near) *
      BigInt::from_uint(step) *
      BigInt::from_int(milli)
    for count in counts {
      let count = if count % 2U == 0U { count % 1000000U } else { count }
      let before = head.clock()
      let reached = ticks + BigInt::from_uint(count) * BigInt::from_int(milli)
      match head.advance(count) {
        None => {
          assert_true(reached <= limit)
          ticks = reached
          assert_true(at_position(head, ticks))
        }
        Some(error) => {
          assert_eq(error, TimeOutOfRange)
          assert_true(reached > limit)
          assert_true(head.clock() == before)
        }
      }
    }
    true
  })
}

///|
fn advanced(clock : @transport.Clock, count : UInt32) -> @transport.Clock {
  let head = @transport.Playhead(clock)
  guard head.advance(count) is None else { abort("advance out of range") }
  head.clock()
}

///|
test "an assigned playhead stands exactly where its clock stands" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32)) => {
    let (rate, milli, count, other) = values
    let clock = advanced(
      @transport.Clock::at_start(
        @transport.Tempo::from_bpm(
          ((milli % 1000000U).reinterpret_as_int() + 1).to_double() / 1000.0,
        ).unwrap(),
        ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
      ).unwrap(),
      count % 100000000U,
    )
    let head = @transport.Playhead(
      @transport.Clock::at_start(
        @transport.Tempo::from_bpm(120.0).unwrap(),
        ((other % 384000U).reinterpret_as_int() + 1).to_double(),
      ).unwrap(),
    )
    head.assign(clock)
    assert_true(head.clock() == clock)
    assert_true(
      head.position(head.sample()).unwrap() ==
      clock.position(clock.sample()).unwrap(),
    )
    assert_true(
      @pattern.Rational(head.position_num(), head.position_den()) ==
      clock.position(clock.sample()).unwrap(),
    )
    true
  })
}
