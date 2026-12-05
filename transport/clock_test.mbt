///|
test "tempo edits preserve the anchor and retime only remaining distance" {
  let clock = @transport.Clock::at_start(@transport.Tempo(120.0), 48000.0)
  let clock = advanced(clock, 480000U)
  assert_true(clock.position(clock.sample()) == @pattern.Rational::from_int(5))
  let slower = clock.with_tempo(@transport.Tempo(60.0))
  assert_true(
    slower.position(slower.sample()) == clock.position(clock.sample()),
  )
  assert_eq(slower.sample_at(@pattern.Rational::from_int(6)), 672000L)
  let slower = advanced(slower, 96000U)
  assert_true(slower.position(576000L) == @pattern.Rational(11L, 2L))
}

///|
test "conversion rounds onsets upward and retains millibpm precision" {
  let clock = @transport.Clock::at_start(@transport.Tempo(120.123), 48000.0)
  assert_eq(clock.tempo().bpm(), 120.123)
  assert_true(
    clock.position(128L) == @pattern.Rational(128L * 120123L, 11520000000L),
  )
  let clock = clock.with_tempo(@transport.Tempo(120.0))
  for
    entry in [
      (1L, 3L, 32000L),
      (1L, 7L, 13715L),
      (-1L, 7L, -13714L),
      (0L, 1L, 0L),
    ] {
    let (n, d, expected) = entry
    assert_eq(clock.sample_at(@pattern.Rational(n, d)), expected)
  }
}

///|
test "many tempo edits keep exact position without denominator growth" {
  let clock = @transport.Clock::at_start(@transport.Tempo(120.0), 48000.0)
  for _ in 0..<10000 {
    clock.assign(clock.with_tempo(@transport.Tempo(120.123)))
    assert_true(clock.advance(128U) is None)
    clock.assign(clock.with_tempo(@transport.Tempo(89.987)))
    assert_true(clock.advance(128U) is None)
  }
  let expected = @pattern.Rational(
    10000L * 128L * (120123L + 89987L),
    11520000000L,
  )
  assert_true(clock.position(clock.sample()) == expected)
  assert_eq(clock.sample_at(expected), 2560000L)
}

///|
test "invalid input and integer overflow raise" {
  let tempo = @transport.Tempo(1000.0)
  for sr in [0.0, 48000.5, 384001.0, 0.0 / 0.0] {
    assert_true(
      (Ok(@transport.Clock::at_start(tempo, sr)) catch { e => Err(e) })
      is Err(InvalidSampleRate),
    )
  }
  let clock = @transport.Clock::at_start(tempo, 48000.0)
  assert_true(
    (Ok(clock.position(9223372036854775807L)) catch { e => Err(e) })
    is Err(TimeOutOfRange),
  )
  assert_true(
    (Ok(clock.sample_at(@pattern.Rational(9223372036854775807L, 1L))) catch {
      e => Err(e)
    })
    is Err(TimeOutOfRange),
  )
}

///|
test "fractional tempo remains queryable after eight hours" {
  let clock = @transport.Clock::at_start(@transport.Tempo(120.123), 48000.0)
  let clock = advanced(clock, 1382400000U)
  let arc = @pattern.TimeSpan(
    clock.position(clock.sample()),
    clock.position(clock.sample() + 128L),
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
  let clock = @transport.Clock::at_start(@transport.Tempo(120.0), 48000.0)
  // 120 BPM: four beats last two seconds.
  assert_true(clock.position(96000L) == @pattern.Rational::from_int(1))
  assert_eq(clock.sample_at(@pattern.Rational(1L, 4L)), 24000L)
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
    let tempo = millibeats(milli)
    let frames = @transport.BlockFrames(size)
    let clock = @transport.Clock::at_start(
      @transport.Tempo(73.123),
      rate.to_double(),
    )
    let expected = @pattern.Rational(
      size.to_int64() * milli.to_int64(),
      rate.to_int64() * 240000L,
    )
    assert_true(clock.block_span(frames, tempo) == expected)
    assert_true(clock.with_tempo(tempo).position(size.to_int64()) == expected)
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
    assert_true(
      (Ok(@transport.BlockFrames(size)) catch { e => Err(e) })
      is Err(InvalidBlockSize),
    )
  }
}

///|
const RATE_SCALE : Int64 = 11520000000L

///|
fn at_position(clock : @transport.Clock, ticks : BigInt) -> Bool raise {
  let num = clock.position_num()
  let den = clock.position_den()
  // `Rational` reduces, so an unchanged numerator means lowest terms.
  den > 0L &&
  @pattern.Rational(num, den).num == num &&
  BigInt::from_int64(num) * BigInt::from_int64(RATE_SCALE) ==
  ticks * BigInt::from_int64(den) &&
  clock.position(clock.sample()) == @pattern.Rational(num, den)
}

///|
test "a clock advanced in place reaches the closed-form position across tempo edits" {
  @qc.quick_check_fn_error((steps : Array[(UInt32, UInt32)]) => {
    let head = @transport.Clock::at_start(@transport.Tempo(120.0), 48000.0)
    let mut sample = 0L
    let mut ticks = BigInt::from_int(0)
    for step in steps {
      let (count, milli) = step
      let count = count % 10000000U
      let milli = (milli % 1000000U).reinterpret_as_int() + 1
      head.assign(head.with_tempo(millibeats(milli)))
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
    let tempo = millibeats(milli)
    let head = @transport.Clock::at_start(tempo, 48000.0)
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
      let before = (head.sample(), head.now())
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
          assert_true((head.sample(), head.now()) == before)
        }
      }
    }
    true
  })
}

///|
fn advanced(clock : @transport.Clock, count : UInt32) -> @transport.Clock {
  guard clock.advance(count) is None else { abort("advance out of range") }
  clock
}

///|
test "an assigned clock stands where its source stands and moves apart from it" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32)) => {
    let (rate, milli, count, other) = values
    let clock = advanced(
      @transport.Clock::at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
      ),
      count % 100000000U,
    )
    let head = @transport.Clock::at_start(
      @transport.Tempo(120.0),
      ((other % 384000U).reinterpret_as_int() + 1).to_double(),
    )
    head.assign(clock)
    assert_true(head == clock)
    assert_true(head.now() == clock.now())
    assert_true(
      @pattern.Rational(head.position_num(), head.position_den()) ==
      clock.position(clock.sample()),
    )
    let sample = clock.sample()
    assert_true(head.advance(1U) is None)
    assert_true(clock.with_tempo(clock.tempo()).advance(1U) is None)
    assert_eq(clock.sample(), sample)
    true
  })
}

///|
test "a clock reaches a position at the sample the position converts to" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (rate, milli, count, num, den) = values
    let clock = advanced(
      @transport.Clock::at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
      ),
      count % 100000000U,
    )
    let position = @pattern.Rational(
      (num % 2000001U).to_uint64().reinterpret_as_int64() - 1000000L,
      (den % 1000U).to_uint64().reinterpret_as_int64() + 1L,
    )
    let sample = clock.sample_at(position)
    match clock.reached(position) {
      Some(reached) =>
        assert_true(reached == sample && sample <= clock.sample())
      None => assert_true(sample > clock.sample())
    }
    assert_true(clock.reached(clock.now()) == Some(clock.sample()))
    true
  })
}

///|
test "a clock near the end of its range reaches exactly the positions behind it" {
  let clock = @transport.Clock::at_start(@transport.Tempo(1000.0), 48000.0)
  for _ in 0..<2147 {
    assert_true(clock.advance(4294967295U) is None)
  }
  @qc.quick_check_fn_error((values : (UInt32, Int64, UInt32)) => {
    let (count, num, den) = values
    let clock = clock.with_tempo(clock.tempo())
    assert_true(clock.advance(count % 1000000U) is None)
    let num = if num < 0L { -(num / 2L) } else { num }
    let den = den.to_uint64().reinterpret_as_int64() + 1L
    let behind = BigInt::from_int64(clock.position_num()) *
      BigInt::from_int64(den) >=
      BigInt::from_int64(num) * BigInt::from_int64(clock.position_den())
    assert_eq(clock.reached(@pattern.Rational(num, den)) is Some(_), behind)
    true
  })
}

///|
/// The tempo of `milli` thousandths of a beat per minute.
fn millibeats(milli : Int32) -> @transport.Tempo raise {
  @transport.Tempo(milli.to_double() / 1000.0)
}

///|
test "prop: a tempo is made exactly from 0.001 through 1000 BPM, to the nearest 0.001" {
  let edges = [
    0.0 / 0.0,
    1.0 / 0.0,
    -1.0 / 0.0,
    -0.0,
    0.0,
    0.000999999,
    0.0009996,
    0.001,
    1000.0,
    1000.0000001,
    1000.0004,
    1.0e300,
  ]
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32)) => {
    let (whole, part, edge) = values
    let bpm = if edge % 4U == 0U {
      edges[(edge / 4U % edges.length().reinterpret_as_uint()).reinterpret_as_int()]
    } else {
      (whole % 1100002U).to_double() / 1000.0 -
      0.001 +
      (part % 1000U).to_double() / 1000000.0
    }
    match (Ok(@transport.Tempo(bpm)) catch { e => Err(e) }) {
      Ok(tempo) => {
        assert_true(bpm >= 0.001 && bpm <= 1000.0)
        assert_eq(tempo.bpm(), (bpm * 1000.0 + 0.5).floor() / 1000.0)
      }
      Err(TempoOutOfRange) => assert_true(!(bpm >= 0.001 && bpm <= 1000.0))
    }
    true
  })
}

///|
test "a position is reachable exactly when its ticks fit the transport" {
  let limit = BigInt::from_int64(9223372036854775807L)
  @qc.quick_check_fn_error((values : (UInt32, Int64, UInt32)) => {
    let (rate, num, den) = values
    let rate = ((rate % 384000U).reinterpret_as_int() + 1).to_double()
    let clock = @transport.Clock::at_start(@transport.Tempo(120.0), rate)
    let num = if num < 0L { -(num / 2L) } else { num }
    let den = den.to_uint64().reinterpret_as_int64() + 1L
    let fits = BigInt::from_int64(num) *
      BigInt::from_int64(rate.to_int64() * 240000L) <=
      limit * BigInt::from_int64(den)
    assert_eq(clock.can_reach(@pattern.Rational(num, den)), fits)
    true
  })
}

///|
test "at 48 kHz and 120 BPM a sixteenth is exactly 6000 samples and a bar 96000" {
  let clock = @transport.Clock::at_start(@transport.Tempo(120.0), 48000.0)
  for step in 0L..<=64L {
    let position = @pattern.Rational(step, 16L)
    assert_eq(clock.sample_at(position), step * 6000L)
    assert_true(clock.position(step * 6000L) == position)
  }
  assert_true(clock.position(96000L) == @pattern.Rational::from_int(1))
}

///|
test "a clock starts, and resets to, sample zero at position zero keeping its tempo" {
  let tempo = @transport.Tempo(97.5)
  let clock = @transport.Clock::at_start(tempo, 44100.0)
  assert_eq(clock.sample(), 0L)
  assert_true(clock.now() == @pattern.Rational::from_int(0))
  assert_eq((clock.position_num(), clock.position_den()), (0L, 1L))
  assert_eq(clock.cycle_position(), 0.0)
  assert_eq(clock.sample_at(@pattern.Rational::from_int(0)), 0L)
  let moved = advanced(clock.with_tempo(clock.tempo()), 12345U)
  let reset = moved.reset()
  assert_true(reset == clock)
  assert_eq(moved.sample(), 12345L)
}

///|
test "prop: a position converts to the first sample at which the clock reaches it" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (rate, milli, count, num, den) = values
    let clock = advanced(
      @transport.Clock::at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
      ),
      count % 100000000U,
    )
    let den = (den % 1000U).to_uint64().reinterpret_as_int64() + 1L
    let position = clock.now() +
      @pattern.Rational(
        (num % 2000001U).to_uint64().reinterpret_as_int64() - 1000000L,
        den,
      )
    let sample = clock.sample_at(position)
    if sample >= 0L {
      assert_true(clock.position(sample) >= position)
    }
    if sample >= 1L {
      assert_true(clock.position(sample - 1L) < position)
    }
    true
  })
}

///|
test "prop: a tempo change keeps the sample and position and retimes only what follows" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (rate, milli, count, next, ahead) = values
    let rate = (rate % 384000U).reinterpret_as_int() + 1
    let clock = advanced(
      @transport.Clock::at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        rate.to_double(),
      ),
      count % 100000000U,
    )
    let before = (clock.sample(), clock.now(), clock.tempo())
    let next = (next % 1000000U).reinterpret_as_int() + 1
    let changed = clock.with_tempo(millibeats(next))
    assert_true((clock.sample(), clock.now(), clock.tempo()) == before)
    assert_eq(changed.sample(), clock.sample())
    assert_true(changed.now() == clock.now())
    assert_eq(changed.tempo().bpm(), next.to_double() / 1000.0)
    let ahead = (ahead % 1000000U).to_uint64().reinterpret_as_int64()
    assert_true(
      changed.position(clock.sample() + ahead) ==
      clock.now() +
      @pattern.Rational(ahead * next.to_int64(), rate.to_int64() * 240000L),
    )
    true
  })
}

///|
test "a position converts on the current tempo, not the clock's history" {
  let clock = advanced(
    @transport.Clock::at_start(@transport.Tempo(120.0), 48000.0),
    96000U,
  )
  let slower = clock.with_tempo(@transport.Tempo(60.0))
  // At 120 BPM sample 48000 was half a cycle; the current tempo says 3/4.
  assert_true(slower.position(48000L) == @pattern.Rational(3L, 4L))
  assert_eq(slower.sample_at(@pattern.Rational(1L, 2L)), 0L)
}

///|
test "sample rates and samples outside their domains raise" {
  let tempo = @transport.Tempo(120.0)
  for sr in [-48000.0, 0.999, 1.0 / 0.0, -1.0 / 0.0] {
    assert_true(
      (Ok(@transport.Clock::at_start(tempo, sr)) catch { e => Err(e) })
      is Err(InvalidSampleRate),
    )
  }
  for sr in [1.0, 384000.0] {
    assert_eq(@transport.Clock::at_start(tempo, sr).sample(), 0L)
  }
  let clock = @transport.Clock::at_start(tempo, 48000.0)
  assert_true(
    (Ok(clock.position(-1L)) catch { e => Err(e) }) is Err(TimeOutOfRange),
  )
}

///|
/// The onsets of a `steps`-step cycle, found per block as the scheduler finds
/// them: after advancing by the block, convert each step on the clock; a step
/// converting to the block's end is carried and plays at that sample. `change`
/// switches to `after` at that sample, which every partition reaches as a
/// block boundary.
fn onset_trace(
  rate : Double,
  before : @transport.Tempo,
  after : @transport.Tempo,
  change : Int64,
  total : Int64,
  steps : Int64,
  lengths : Array[UInt32],
) -> Array[(Int64, Int64)] raise {
  let clock = @transport.Clock::at_start(before, rate)
  let trace = []
  let mut next = 0L
  let mut i = 0
  while clock.sample() < total {
    if clock.sample() == change {
      clock.assign(clock.with_tempo(after))
    }
    let limit = if clock.sample() < change { change } else { total }
    let wanted = lengths[i % lengths.length()]
      .to_uint64()
      .reinterpret_as_int64()
    let length = if wanted < limit - clock.sample() {
      wanted
    } else {
      limit - clock.sample()
    }
    i += 1
    assert_true(clock.advance(length.to_int().reinterpret_as_uint()) is None)
    while true {
      let at = clock.sample_at(@pattern.Rational(next, steps))
      guard at <= clock.sample() else { break }
      trace.push((next, at))
      next += 1L
    }
  }
  trace
}

///|
test "every block partition finds the same onsets, at the first sample of each step" {
  let tempo = @transport.Tempo(120.0)
  let reference = onset_trace(48000.0, tempo, tempo, 0L, 192000L, 16L, [192000U])
  assert_eq(reference.length(), 33)
  for entry in reference {
    let (step, at) = entry
    assert_eq(at, step * 6000L)
  }
  for lengths in [[64U], [128U], [256U], [100U], [1U, 255U, 37U, 4096U]] {
    assert_eq(
      onset_trace(48000.0, tempo, tempo, 0L, 192000L, 16L, lengths),
      reference,
    )
  }
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt32, Array[UInt32]),
  ) => {
    let (rate, first, second, steps, lengths) = values
    let rate = (rate % 376001U).to_uint64().reinterpret_as_int64() + 8000L
    let first = (first % 1000000U).to_uint64().reinterpret_as_int64() + 1L
    let second = (second % 1000000U).to_uint64().reinterpret_as_int64() + 1L
    let steps = (steps % 64U).to_uint64().reinterpret_as_int64() + 1L
    let lengths = [ for l in lengths => l % 4096U + 1U ]
    let lengths = if lengths.is_empty() { [100U] } else { lengths }
    let trace = (lengths : Array[UInt32]) => {
      onset_trace(
        rate.to_double(),
        millibeats(first.to_int()),
        millibeats(second.to_int()),
        6400L,
        12800L,
        steps,
        lengths,
      )
    }
    let whole = trace([6400U])
    assert_eq(trace(lengths), whole)
    // Each onset is the first sample of its step under the tempo then current.
    let scale = rate * 240000L
    for entry in whole {
      let (step, at) = entry
      let early = ceil_div(step * scale, steps * first)
      let expected = if early <= 6400L {
        early
      } else {
        6400L + ceil_div(step * scale - 6400L * first * steps, steps * second)
      }
      assert_eq(at, expected)
    }
    true
  })
}

///|
fn ceil_div(a : Int64, b : Int64) -> Int64 {
  let quotient = a / b
  if a % b > 0L {
    quotient + 1L
  } else {
    quotient
  }
}

///|
test "prop: converting into a slot writes what the raising conversion returns" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, Int64, UInt32)) => {
    let (rate, milli, count, num, den) = values
    let clock = advanced(
      @transport.Clock::at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
      ),
      count % 100000000U,
    )
    let position = @pattern.Rational(
      num,
      den.to_uint64().reinterpret_as_int64() + 1L,
    )
    let output = Ref(-7L)
    match (Ok(clock.sample_at(position)) catch { e => Err(e) }) {
      Ok(sample) => {
        assert_true(clock.sample_at_into(position, output) is None)
        assert_eq(output.val, sample)
      }
      Err(error) => {
        assert_eq(clock.sample_at_into(position, output), Some(error))
        assert_eq(output.val, -7L)
      }
    }
    true
  })
}

///|
test "a tempo out of range says which tempos play" {
  match (Ok(@transport.Tempo(1000.5)) catch { e => Err(e) }) {
    Err(error) => assert_eq(error.message(), "tempo must be 0.001..1000 BPM")
    Ok(_) => fail("1000.5 BPM is out of range")
  }
}
