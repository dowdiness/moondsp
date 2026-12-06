///|
/// One second at 48 kHz in 128-frame blocks, at 120 BPM.
const BENCH_BLOCKS : Int32 = 375

///|
fn bench_steps(dense : Bool) -> Array[Int32?] {
  [
    for i in 0..<16 => if dense || i % 4 == 0 { Some(i + 1) } else { None }
  ]
}

///|
/// The scheduler's way: query the block's span, then convert each onset.
fn query_second(pattern : @pattern.Pat[Int32]) -> Int64 raise {
  let clock = at_start(@transport.Tempo(120.0), 48000.0)
  let mut sum = 0L
  for _ in 0..<BENCH_BLOCKS {
    let begin = now(clock)
    let first = clock.sample()
    guard clock.advance(128U) is None else { fail("advance") }
    let span = @pattern.TimeSpan(begin, now(clock))
    for event in pattern.query(span) {
      guard event.whole is Some(whole) && span.contains(whole.begin) else {
        continue
      }
      sum += (sample_of(clock, whole.begin) - first) * event.value.to_int64()
    }
  }
  sum
}

///|
fn sequencer_second(steps : Array[Int32?]) -> Int64 raise {
  let sequencer = @transport.Sequencer::Sequencer(
    @transport.Steps(steps[:]),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  let frames = @transport.BlockFrames::BlockFrames(128)
  let mut sum = 0L
  for _ in 0..<BENCH_BLOCKS {
    guard sequencer.begin_block(frames) is None else { fail("block") }
    while sequencer.next_onset() is Some(value) {
      sum += sequencer.onset_offset().to_int64() * value.to_int64()
    }
  }
  sum
}

///|
/// `sequencer_second` with a step edited before every block, or other steps
/// played from every block, from values made before playing.
fn edited_second(steps : Array[Int32?], whole : Bool) -> Int64 raise {
  let edited = @transport.Steps(steps[:])
  let sequencer = @transport.Sequencer::Sequencer(
    edited,
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  let frames = @transport.BlockFrames::BlockFrames(128)
  let other = bench_steps(true)
  let tables = [@transport.Steps(other[:]), edited]
  let mut sum = 0L
  for block in 0..<BENCH_BLOCKS {
    if whole {
      sequencer.play(tables[block % 2])
    } else {
      edited[block % 16] = other[block % 16]
    }
    guard sequencer.begin_block(frames) is None else { fail("block") }
    while sequencer.next_onset() is Some(value) {
      sum += sequencer.onset_offset().to_int64() * value.to_int64()
    }
  }
  sum
}

///|
fn query_pattern(steps : Array[Int32?]) -> @pattern.Pat[Int32] {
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
test "prop: the sequencer plays the onsets the pattern query finds" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, Array[UInt32]),
  ) => {
    let (rate, milli, steps, rests, raw) = values
    let config = config(rate, milli, steps, rests)
    let until = config.until(20000L)
    let partition = lengths(raw)
    let pattern = query_pattern(config.pattern)
    let clock = at_start(
      millibeats(config.milli.to_int()),
      config.rate.to_double(),
    )
    let found = []
    for i = 0; clock.sample() < until; i = i + 1 {
      let wanted = partition[i % partition.length()].to_int64()
      let length = if wanted < until - clock.sample() {
        wanted
      } else {
        until - clock.sample()
      }
      let begin = now(clock)
      assert_true(clock.advance(length.to_int().reinterpret_as_uint()) is None)
      let span = @pattern.TimeSpan(begin, now(clock))
      for event in pattern.query(span) {
        guard event.whole is Some(whole) && span.contains(whole.begin) else {
          continue
        }
        let at = sample_of(clock, whole.begin)
        if at < until {
          found.push((at, event.value))
        }
      }
    }
    let played = played(config.started(), partition, until)
    played.sort()
    found.sort()
    assert_eq(played, found)
    true
  })
}

///|
test "bench/transport-sequencer" (b : @bench.T) {
  for dense in [false, true] {
    let steps = bench_steps(dense)
    let pattern = query_pattern(steps)
    let label = if dense { "16 hits" } else { "4 hits" }
    b.bench(name="query/\{label}", () => {
      b.keep(query_second(pattern) catch { _ => abort("query") })
    })
    b.bench(name="sequencer/\{label}", () => {
      b.keep(sequencer_second(steps) catch { _ => abort("sequencer") })
    })
  }
  let steps = bench_steps(false)
  b.bench(name="sequencer/4 hits, a step edited per block", () => {
    b.keep(edited_second(steps, false) catch { _ => abort("edit") })
  })
  b.bench(name="sequencer/4 hits, other steps played per block", () => {
    b.keep(edited_second(steps, true) catch { _ => abort("play") })
  })
}
