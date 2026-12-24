///|
test "parsed block spans are total across transport bounds and ignore live anchors" {
  fn check(rate : Int32, size : Int32, milli : Int32) -> Unit raise {
    let tempo = millibeats(milli)
    let frames = @transport.BlockFrames(size)
    let clock = at_start(@transport.Tempo(73.123), rate.to_double())
    let expected = @time.Rational(
      size.to_int64() * milli.to_int64(),
      rate.to_int64() * 240000L,
    )
    assert_true(clock.block_span(frames, tempo~) == expected)
    let at_tempo = at_start(tempo, rate.to_double())
    assert_true(at_tempo.block_span(frames) == expected)
    assert_true(now(advanced(at_tempo, size.reinterpret_as_uint())) == expected)
    assert_true(
      advanced(clock, 1234567U).block_span(frames, tempo~) == expected,
    )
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
const FASTEST_SCALE : Int64 = 92160000000L

///|
fn at_position(clock : @transport.Clock, ticks : BigInt) -> Bool {
  let pos = clock.position()
  let num = pos.numerator()
  let den = pos.denominator()
  // `Rational` reduces, so an unchanged numerator means lowest terms.
  den > 0L &&
  @time.Rational(num, den).numerator() == num &&
  BigInt::from_int64(num) * BigInt::from_int64(RATE_SCALE) ==
  ticks * BigInt::from_int64(den)
}

///|
test "a clock advanced in place reaches the closed-form position across tempo edits" {
  @qc.quick_check_fn_error((steps : Array[(UInt32, UInt32)]) => {
    let head = at_start(@transport.Tempo(120.0), 48000.0)
    let mut sample = 0L
    let mut ticks = BigInt::from_int(0)
    for (count, milli) in steps {
      let count = count % 10000000U
      let milli = (milli % 1000000U).reinterpret_as_int() + 1
      head.set_tempo(millibeats(milli))
      assert_true(head.advance(count) is Completed)
      sample += count.to_uint64().reinterpret_as_int64()
      ticks = ticks + BigInt::from_uint(count) * BigInt::from_int(milli)
      assert_eq(head.sample(), sample)
      assert_true(at_position(head, ticks))
    }
    true
  })
}

///|
test "prop: a clock advances exactly to the last tick every clock reaches, and no further" {
  @qc.quick_check_fn_error((rate : UInt32) => {
    let rate = (rate % 384000U).to_uint64().reinterpret_as_int64() + 1L
    let last = (BigInt::from_int64(9223372036854775807L) *
    BigInt::from_int64(rate * 240000L) /
    BigInt::from_int64(FASTEST_SCALE)).to_int64()
    let clock = at_start(millibeats(1000000), rate.to_double())
    let bulk = 4294967295L * 1000000L
    for _ in 0L..<(last / bulk) {
      assert_true(clock.advance(4294967295U) is Completed)
    }
    let rest = last % bulk
    assert_true(
      clock.advance((rest / 1000000L).reinterpret_as_uint64().to_uint())
      is Completed,
    )
    clock.set_tempo(millibeats(1))
    assert_true(
      clock.advance((rest % 1000000L).reinterpret_as_uint64().to_uint())
      is Completed,
    )
    assert_true(@transport.reachable(now(clock)) is Some(_))
    assert_true(clock.advance(1U) is Exhausted)
    true
  })
}

///|
test "prop: an advance past the range every clock reaches reports it and moves nothing" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, Array[UInt32])) => {
    let (rate, milli, counts) = values
    let rate = (rate % 384000U).to_uint64().reinterpret_as_int64() + 1L
    let limit = BigInt::from_int64(9223372036854775807L) *
      BigInt::from_int64(rate * 240000L) /
      BigInt::from_int64(FASTEST_SCALE)
    let milli = 500000 + (milli % 500001U).reinterpret_as_int()
    let tempo = millibeats(milli)
    let head = at_start(tempo, rate.to_double())
    let step = 4294967295U
    let near = limit.to_int64() / milli.to_int64() / 4294967295L - 1L
    let near = if near < 0L { 0L } else { near }
    for _ in 0L..<near {
      assert_true(head.advance(step) is Completed)
    }
    let mut ticks = BigInt::from_int64(near) *
      BigInt::from_uint(step) *
      BigInt::from_int(milli)
    for count in counts {
      let count = if count % 2U == 0U { count % 1000000U } else { count }
      let before = (head.sample(), head.position())
      let reached = ticks + BigInt::from_uint(count) * BigInt::from_int(milli)
      match head.advance(count) {
        Completed => {
          assert_true(reached <= limit)
          ticks = reached
          assert_eq(
            BigInt::from_int64(head.position().numerator()) *
            BigInt::from_int64(rate * 240000L),
            ticks * BigInt::from_int64(head.position().denominator()),
          )
        }
        Exhausted => {
          assert_true(reached > limit)
          assert_true((head.sample(), head.position()) == before)
        }
      }
    }
    true
  })
}

///|
fn advanced(clock : @transport.Clock, count : UInt32) -> @transport.Clock {
  guard clock.advance(count) is Completed else { abort("advance out of range") }
  clock
}

///|
test "prop: a clock has reached a position exactly from the sample it converts to" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (rate, milli, count, num, den) = values
    let clock = advanced(
      at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
      ),
      count % 1000000U,
    )
    let position = @time.Rational(
      (num % 2000001U).to_uint64().reinterpret_as_int64() - 1000000L,
      (den % 1000U).to_uint64().reinterpret_as_int64() + 1L,
    )
    match @transport.reachable(position) {
      Some(reachable) =>
        assert_eq(
          clock.has_reached(reachable),
          clock.sample_at(reachable) <= clock.sample(),
        )
      None => assert_true(position.numerator() < 0L)
    }
    let now = now(clock)
    guard @transport.reachable(now) is Some(now) else {
      fail("now is reachable")
    }
    assert_true(clock.has_reached(now))
    assert_eq(clock.sample_at(now), clock.sample())
    true
  })
}

///|
test "a clock near the end of its range reaches exactly the positions behind it" {
  @qc.quick_check_fn_error((values : (UInt32, Int64, UInt32)) => {
    let (count, num, den) = values
    let clock = at_start(@transport.Tempo(1000.0), 48000.0)
    for _ in 0..<268 {
      assert_true(clock.advance(4294967295U) is Completed)
    }
    assert_true(clock.advance(count % 1000000U) is Completed)
    let num = if num < 0L { -(num / 2L) } else { num }
    let den = den.to_uint64().reinterpret_as_int64() + 1L
    let behind = BigInt::from_int64(clock.position().numerator()) *
      BigInt::from_int64(den) >=
      BigInt::from_int64(num) *
      BigInt::from_int64(clock.position().denominator())
    match @transport.reachable(@time.Rational(num, den)) {
      Some(position) => {
        assert_eq(clock.has_reached(position), behind)
        if behind {
          assert_true(clock.sample_at(position) <= clock.sample())
        }
      }
      None => assert_true(!behind)
    }
    true
  })
}

///|
/// A clock at `tempo` and `hz`, which must be a sample rate.
fn at_start(tempo : @transport.Tempo, hz : Double) -> @transport.Clock raise {
  @transport.Clock::at_start(tempo, @transport.SampleRate(hz))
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
      Err(error) => {
        assert_true(!(bpm >= 0.001 && bpm <= 1000.0))
        assert_eq(error.message(), "tempo must be 0.001..1000 BPM")
      }
    }
    true
  })
}

///|
test "prop: a position is reachable exactly when its ticks fit the fastest transport" {
  let limit = BigInt::from_int64(9223372036854775807L)
  @qc.quick_check_fn_error((values : (Int64, UInt32)) => {
    let (num, den) = values
    let num = num / 2L
    let den = den.to_uint64().reinterpret_as_int64() + 1L
    let fits = num >= 0L &&
      BigInt::from_int64(num) * BigInt::from_int64(FASTEST_SCALE) <=
      limit * BigInt::from_int64(den)
    assert_eq(@transport.reachable(@time.Rational(num, den)) is Some(_), fits)
    true
  })
}

///|
#derive(Debug)
priv struct WrapNum(Int64)

///|
impl @cqc.Arbitrary for WrapNum with fn arbitrary(size, rs) {
  WrapNum(
    @cqc.int_range(0, 9_999_999, inclusive=true)
    .map(dn => 9_207_359_238_179_680_711L + dn.to_int64())
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for WrapNum with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 9_207_359_238_179_680_711L)
  .filter(d => d >= 0L)
  .map(d => WrapNum(9_207_359_238_179_680_711L + d))
}

///|
#derive(Debug)
priv struct WrapDen(Int64)

///|
impl @cqc.Arbitrary for WrapDen with fn arbitrary(size, rs) {
  WrapDen(
    @cqc.int_range(0, 999_999, inclusive=true)
    .map(dd => 46_000_000_000L + dd.to_int64())
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for WrapDen with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 46_000_000_000L)
  .filter(d => d >= 0L)
  .map(d => WrapDen(46_000_000_000L + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct WrapPositionCase {
  num : WrapNum
  den : WrapDen
}

///|
test "reachable rejects positions whose ceil_ticks quotient wraps UInt64" {
  @cqc.check(
    (c : WrapPositionCase) => {
      let position = @time.Rational(c.num.0, c.den.0)
      assert_true(@transport.reachable(position) is None)
      true
    },
    count=100,
  )
}

///|
test "prop: a grid rounds a position up to the first reachable tick, which converts to the same sample" {
  let limit = BigInt::from_int64(9223372036854775807L)
  @qc.quick_check_fn_error((values : (UInt32, Int64, UInt32, UInt32, Bool)) => {
    let (rate, num, den, milli, edge) = values
    let rate = (rate % 384000U).to_uint64().reinterpret_as_int64() + 1L
    let scale = rate * 240000L
    let tempo = millibeats((milli % 1000000U).reinterpret_as_int() + 1)
    let clock = at_start(tempo, rate.to_double())
    let (num, den) = if edge {
      (9223372036854775807L - (num & 1048575L), FASTEST_SCALE)
    } else {
      (num / 2L, den.to_uint64().reinterpret_as_int64() + 1L)
    }
    let position = @time.Rational(num, den)
    let scaled = BigInt::from_int64(num) * BigInt::from_int64(scale)
    let den_big = BigInt::from_int64(den)
    let ceil = (scaled + den_big - BigInt::from_int(1)) / den_big
    let fits = ceil * BigInt::from_int64(FASTEST_SCALE) <=
      limit * BigInt::from_int64(scale)
    match clock.grid().at_or_after(position) {
      None => assert_true(num < 0L || !fits)
      Some(tick) => {
        assert_true(num >= 0L && fits)
        assert_true(tick.0.0 == @time.Rational(ceil.to_int64(), scale))
        guard @transport.reachable(position) is Some(position) else {
          fail("the position before a tick is reachable")
        }
        assert_eq(clock.sample_at(tick.0), clock.sample_at(position))
      }
    }
    true
  })
}

///|
test "at 48 kHz and 120 BPM a sixteenth is exactly 6000 samples and a bar 96000" {
  let clock = at_start(@transport.Tempo(120.0), 48000.0)
  for step in 0L..<=64L {
    let position = @time.Rational(step, 16L)
    assert_eq(sample_of(clock, position), step * 6000L)
  }
  for step in 1..<=16 {
    assert_true(
      now(advanced(clock, 6000U)) == @time.Rational(step.to_int64(), 16L),
    )
  }
}

///|
test "prop: a clock starts at sample and position zero, and a reset returns it there" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32)) => {
    let (rate, milli, count) = values
    let clock = at_start(
      millibeats((milli % 1000000U).reinterpret_as_int() + 1),
      ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
    )
    assert_eq(clock.sample(), 0L)
    assert_eq(clock.position(), @time.Rational(0L, 1L))
    assert_eq(sample_of(clock, @time.Rational::from_int(0)), 0L)
    let fresh = at_start(
      clock.tempo(),
      ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
    )
    let count = count % 1000000U
    let moved = advanced(clock, count)
    assert_eq(moved.sample(), count.to_uint64().reinterpret_as_int64())
    moved.reset()
    assert_eq(moved.sample(), fresh.sample())
    assert_true(now(moved) == now(fresh))
    assert_true(moved.tempo() == fresh.tempo())
    true
  })
}

///|
test "prop: a position converts to the first sample at which the clock reaches it" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (rate, milli, count, num, den) = values
    let clock = advanced(
      at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
      ),
      count % 1000000U,
    )
    let den = (den % 1000U).to_uint64().reinterpret_as_int64() + 1L
    let position = now(clock) +
      @time.Rational(
        (num % 2000001U).to_uint64().reinterpret_as_int64() - 1000000L,
        den,
      )
    guard @transport.reachable(position) is Some(reachable) else {
      assert_true(position.numerator() < 0L)
      return true
    }
    let sample = clock.sample_at(reachable)
    assert_eq(sample, closed_form(clock, position, clock.tempo()))
    true
  })
}

///|
test "prop: a tempo change keeps the sample and position and converts every sample on the new tempo" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt32, UInt32)) => {
    let (rate, milli, count, next, ahead) = values
    let rate = (rate % 384000U).reinterpret_as_int() + 1
    let clock = advanced(
      at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        rate.to_double(),
      ),
      count % 1000000U,
    )
    let sample = clock.sample()
    let before = now(clock)
    let next = (next % 1000000U).reinterpret_as_int() + 1
    let probe = @time.Rational(ahead.to_int64(), 1000L) + before
    guard @transport.reachable(probe) is Some(probe) else { fail("reachable") }
    let predicted = closed_form(clock, probe.0, millibeats(next))
    clock.set_tempo(millibeats(next))
    assert_eq(clock.sample(), sample)
    assert_true(now(clock) == before)
    assert_eq(clock.tempo().bpm(), next.to_double() / 1000.0)
    assert_eq(clock.sample_at(probe), predicted)
    let count = ahead % 1000000U
    assert_true(
      now(advanced(clock, count)) ==
      before +
      @time.Rational(
        count.to_uint64().reinterpret_as_int64() * next.to_int64(),
        rate.to_int64() * 240000L,
      ),
    )
    true
  })
}

///|
test "prop: a sample rate is made exactly from the integral rates 1 through 384000" {
  let edges = [
    0.0 / 0.0,
    1.0 / 0.0,
    -1.0 / 0.0,
    -48000.0,
    0.999,
    1.0,
    384000.0,
    384000.5,
    384001.0,
  ]
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32)) => {
    let (whole, part, edge) = values
    let rate = if edge % 4U == 0U {
      edges[(edge / 4U % edges.length().reinterpret_as_uint()).reinterpret_as_int()]
    } else {
      (whole % 400000U).to_double() -
      1000.0 +
      (if part % 2U == 0U { 0.0 } else { 0.5 })
    }
    let integral = rate >= 1.0 && rate <= 384000.0 && rate.floor() == rate
    match (Ok(@transport.SampleRate(rate)) catch { e => Err(e) }) {
      Ok(_) => assert_true(integral)
      Err(error) => {
        assert_true(!integral)
        assert_eq(error, InvalidSampleRate)
      }
    }
    true
  })
}

///|
/// Each step's onset as the scheduler finds it: converted on the clock after
/// the block advances, carried when it converts to the block's end.
fn onset_trace(
  rate : Double,
  before : @transport.Tempo,
  after : @transport.Tempo,
  change : Int64,
  total : Int64,
  steps : Int64,
  lengths : Array[UInt32],
) -> Array[(Int64, Int64)] raise {
  let clock = at_start(before, rate)
  let trace = []
  let mut next = 0L
  let mut i = 0
  while clock.sample() < total {
    if clock.sample() == change {
      clock.set_tempo(after)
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
    assert_true(
      clock.advance(length.to_int().reinterpret_as_uint()) is Completed,
    )
    while true {
      let at = sample_of(clock, @time.Rational(next, steps))
      guard at <= clock.sample() else { break }
      trace.push((next, at))
      next += 1L
    }
  }
  trace
}

///|
test "prop: every block partition finds the same onsets, at the first sample of each step" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt32, Array[UInt32]),
  ) => {
    let (rate, first, second, steps, raw) = values
    let rate = (rate % 376001U).to_uint64().reinterpret_as_int64() + 8000L
    let first = (first % 1000000U).to_uint64().reinterpret_as_int64() + 1L
    let second = (second % 1000000U).to_uint64().reinterpret_as_int64() + 1L
    let steps = (steps % 64U).to_uint64().reinterpret_as_int64() + 1L
    let partition = [ for l in lengths(raw) => l.reinterpret_as_uint() ]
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
    assert_eq(trace(partition), whole)
    let scale = rate * 240000L
    for (step, at) in whole {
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
fn closed_form(
  clock : @transport.Clock,
  position : @time.Rational,
  tempo : @transport.Tempo,
) -> Int64 raise {
  let milli = BigInt::from_int64((tempo.bpm() * 1000.0 + 0.5).to_int64())
  let scale = BigInt::from_int64(position_scale(clock))
  let ticks = BigInt::from_int64(clock.position().numerator()) *
    scale /
    BigInt::from_int64(clock.position().denominator())
  let num = BigInt::from_int64(position.numerator()) * scale -
    ticks * BigInt::from_int64(position.denominator())
  let den = BigInt::from_int64(position.denominator()) * milli
  let quotient = num / den
  let ceil = if num % den > 0N { quotient + 1N } else { quotient }
  clock.sample() + ceil.to_int64()
}

///|
fn position_scale(clock : @transport.Clock) -> Int64 raise {
  clock.block_span(@transport.BlockFrames(1), tempo=millibeats(1)).denominator()
}

///|
fn sample_of(
  clock : @transport.Clock,
  position : @time.Rational,
) -> Int64 raise {
  guard @transport.reachable(position) is Some(reachable) else {
    fail("\{position} is out of the clock's range")
  }
  clock.sample_at(reachable)
}

///|
test "prop: a reachable position converts exactly, at any tempo, to the first sample at or after it" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, (Int64, UInt64, UInt32)),
  ) => {
    let (rate, milli, count, (num, den, other)) = values
    let clock = advanced(
      at_start(
        millibeats((milli % 1000000U).reinterpret_as_int() + 1),
        ((rate % 384000U).reinterpret_as_int() + 1).to_double(),
      ),
      count % 1000000U,
    )
    let tempo = millibeats((other % 1000000U).reinterpret_as_int() + 1)
    let position = @time.Rational(
      num & 9223372036854775807L,
      (den % 9223372036854775807UL).reinterpret_as_int64() + 1L,
    )
    match @transport.reachable(position) {
      Some(reachable) => {
        assert_eq(
          clock.sample_at(reachable),
          closed_form(clock, position, clock.tempo()),
        )
        let expected = closed_form(clock, position, tempo)
        clock.set_tempo(tempo)
        assert_eq(clock.sample_at(reachable), expected)
      }
      None =>
        assert_true(
          BigInt::from_int64(position.numerator()) *
          BigInt::from_int64(FASTEST_SCALE) >
          BigInt::from_int64(9223372036854775807L) *
          BigInt::from_int64(position.denominator()),
        )
    }
    true
  })
}

///|
fn now(clock : @transport.Clock) -> @time.Rational {
  clock.position()
}

///|
test "clock exhaustion boundary matches MAX_TIME / FASTEST_SCALE cycles (~278 days at 1000 BPM)" {
  let max_cycles = 9223372036854775807L / FASTEST_SCALE
  assert_eq(max_cycles, 100079991L)
  @cqc.check(
    (c : HorizonOffsetCase) => {
      let delta = c.delta.0
      if c.inside {
        assert_true(
          @transport.reachable(@time.Rational(max_cycles - delta, 1L))
          is Some(_),
        )
      } else {
        assert_true(
          @transport.reachable(@time.Rational(max_cycles + 1L + delta, 1L))
          is None,
        )
      }
      true
    },
    observe=c => {
      [
        @cqc.classify(c.delta.0 == 0L, "exact horizon"),
        @cqc.classify(c.inside, "inside horizon"),
        @cqc.classify(!c.inside, "past horizon"),
      ]
    },
    count=100,
  )
}

///|
#derive(Debug)
priv struct HorizonDelta(Int64)

///|
impl @cqc.Arbitrary for HorizonDelta with fn arbitrary(size, rs) {
  HorizonDelta(
    @cqc.frequency([
      (1, @cqc.pure(0L)),
      (4, @cqc.int_range(1, 99_999, inclusive=true).map(d => d.to_int64())),
    ]).run(size, rs),
  )
}

///|
impl @cqc.Shrink for HorizonDelta with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 0L).map(v => HorizonDelta(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct HorizonOffsetCase {
  delta : HorizonDelta
  inside : Bool
}
