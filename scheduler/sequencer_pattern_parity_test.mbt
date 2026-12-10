///|
/// Cross-package parity test and comparison benchmark between
/// `@transport.Sequencer` and `@pattern.Pat` queries. Lives in `scheduler`
/// because `transport` sits beside `pattern` above `time` and does not import
/// `pattern`.
const PARITY_BENCH_BLOCKS : Int32 = 375

///|
fn parity_bench_steps(dense : Bool) -> Array[Int32?] {
  [
    for i in 0..<16 => if dense || i % 4 == 0 { Some(i + 1) } else { None }
  ]
}

///|
fn parity_at_start(
  tempo : @transport.Tempo,
  hz : Double,
) -> @transport.Clock raise {
  @transport.Clock::at_start(tempo, @transport.SampleRate(hz))
}

///|
fn parity_millibeats(milli : Int32) -> @transport.Tempo raise {
  @transport.Tempo(milli.to_double() / 1000.0)
}

///|
fn parity_now(clock : @transport.Clock) -> @time.Rational {
  @time.Rational(clock.position_num(), clock.position_den())
}

///|
fn parity_sample_of(
  clock : @transport.Clock,
  position : @time.Rational,
) -> Int64 raise {
  guard @transport.reachable(position) is Some(reachable) else {
    fail("\{position} is out of the clock's range")
  }
  clock.sample_at(reachable)
}

///|
fn parity_query_pattern(steps : Array[Int32?]) -> @pattern.Pat[Int32] {
  @pattern.sequence(
    [
      for step in steps => {
        match step {
          Some(value) => @pattern.Pat::pure(value)
          None => @pattern.Pat::silence()
        }
      }
    ],
  )
}

///|
fn parity_query_second(pattern : @pattern.Pat[Int32]) -> Int64 raise {
  let clock = parity_at_start(@transport.Tempo(120.0), 48000.0)
  let mut sum = 0L
  for _ in 0..<PARITY_BENCH_BLOCKS {
    let begin = parity_now(clock)
    let first = clock.sample()
    guard clock.advance(128U) is Completed else { fail("advance") }
    let span = @pattern.TimeSpan(begin, parity_now(clock))
    for event in pattern.query(span) {
      guard event.whole is Some(whole) && span.contains(whole.begin) else {
        continue
      }
      sum += (parity_sample_of(clock, whole.begin) - first) *
        event.value.to_int64()
    }
  }
  sum
}

///|
fn parity_lengths(raw : Array[UInt32]) -> Array[Int32] {
  let lengths = [
    for l in raw => {
      if l % 2U == 0U {
        [64, 128, 256, 100][(l / 2U % 4U).reinterpret_as_int()]
      } else {
        (l % 4096U).reinterpret_as_int() + 1
      }
    }
  ]
  if lengths.is_empty() {
    [100]
  } else {
    lengths
  }
}

///|
fn parity_played(
  sequencer : @transport.Sequencer[Int32],
  lengths : Array[Int32],
  until : Int64,
) -> Array[(Int64, Int32)] raise {
  let trace = []
  let mut sample = 0L
  let mut i = 0
  while sample < until {
    let wanted = lengths[i % lengths.length()].to_int64()
    let length = if wanted < until - sample { wanted } else { until - sample }
    let frames = @transport.BlockFrames::BlockFrames(length.to_int())
    guard sequencer.begin_block(frames) is Ready else { fail("block") }
    while sequencer.next_onset() is Some(payload) {
      trace.push((sample + sequencer.onset_offset().to_int64(), payload))
    }
    sample += length
    i += 1
  }
  trace
}

///|
test "prop: the sequencer plays the onsets the pattern query finds" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, Array[UInt32]),
  ) => {
    let (rate_raw, milli_raw, steps_raw, rests, raw) = values
    let rate = (rate_raw.to_uint64() % 384000UL).reinterpret_as_int64() + 1L
    let steps = (steps_raw % 64U).reinterpret_as_int() + 1
    let milli = (milli_raw.to_uint64() % 1000000UL).reinterpret_as_int64() + 1L
    let pattern_steps = [
      for i in 0..<steps => {
        if (rests >> i) % 2UL == 1UL {
          None
        } else {
          Some(i)
        }
      }
    ]
    let holding = 2000L * rate * 240000L / (steps.to_int64() * milli)
    let until = if holding < 1L {
      1L
    } else if holding < 20000L {
      holding
    } else {
      20000L
    }
    let partition = parity_lengths(raw)
    let pattern = parity_query_pattern(pattern_steps)
    let clock = parity_at_start(
      parity_millibeats(milli.to_int()),
      rate.to_double(),
    )
    let found = []
    for i = 0; clock.sample() < until; i = i + 1 {
      let wanted = partition[i % partition.length()].to_int64()
      let length = if wanted < until - clock.sample() {
        wanted
      } else {
        until - clock.sample()
      }
      let begin = parity_now(clock)
      assert_true(
        clock.advance(length.to_int().reinterpret_as_uint()) is Completed,
      )
      let span = @pattern.TimeSpan(begin, parity_now(clock))
      for event in pattern.query(span) {
        guard event.whole is Some(whole) && span.contains(whole.begin) else {
          continue
        }
        let at = parity_sample_of(clock, whole.begin)
        if at < until {
          found.push((at, event.value))
        }
      }
    }
    let sequencer = @transport.Sequencer::Sequencer(
      @transport.Steps(pattern_steps[:], cycles=1),
      parity_millibeats(milli.to_int()),
      sample_rate=@transport.SampleRate(rate.to_double()),
    )
    sequencer.start()
    let played = parity_played(sequencer, partition, until)
    played.sort()
    found.sort()
    assert_eq(played, found)
    true
  })
}

///|
test "bench/transport-sequencer-query-baseline" (b : @bench.T) {
  for dense in [false, true] {
    let steps = parity_bench_steps(dense)
    let pattern = parity_query_pattern(steps)
    let label = if dense { "16 hits" } else { "4 hits" }
    b.bench(name="query/\{label}", () => {
      b.keep(parity_query_second(pattern) catch { _ => abort("query") })
    })
  }
}
