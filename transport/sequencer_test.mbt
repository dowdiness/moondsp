///|
priv struct Config {
  rate : Int64
  milli : Int64
  pattern : Array[Int32?]
}

///|
fn config(
  rate : UInt32,
  milli : UInt32,
  steps : UInt32,
  rests : UInt64,
  lowest_rate~ : Int64 = 1L,
  fastest~ : Int64 = 1000000L,
) -> Config {
  let rate = (rate.to_uint64() %
    (384001UL - lowest_rate.reinterpret_as_uint64())).reinterpret_as_int64() +
    lowest_rate
  let steps = (steps % 64U).reinterpret_as_int() + 1
  let fastest = if fastest < 1000000L { fastest } else { 1000000L }
  let milli = (milli.to_uint64() % fastest.reinterpret_as_uint64()).reinterpret_as_int64() +
    1L
  let pattern = [
    for i in 0..<steps => if (rests >> i) % 2UL == 1UL { None } else { Some(i) }
  ]
  { rate, milli, pattern, }
}

///|
fn Config::steps(self : Config) -> @transport.Steps[Int32] raise {
  @transport.Steps(self.pattern[:])
}

///|
fn Config::playing(
  self : Config,
  steps : @transport.Steps[Int32],
) -> @transport.Sequencer[Int32] raise {
  let sequencer = @transport.Sequencer::Sequencer(
    steps,
    millibeats(self.milli.to_int()),
    sample_rate=self.rate.to_double(),
  )
  sequencer.start()
  sequencer
}

///|
fn Config::started(self : Config) -> @transport.Sequencer[Int32] raise {
  self.playing(self.steps())
}

///|
/// The first sample at or after step `k`, at a fixed tempo from the start.
fn Config::onset(self : Config, k : Int64) -> Int64 {
  let steps = self.pattern.length().to_int64()
  ceil_div(k * self.rate * 240000L, steps * self.milli)
}

///|
/// A length of at most `cap` samples holding about `onsets` steps.
fn Config::until(self : Config, cap : Int64, onsets~ : Int64 = 2000L) -> Int64 {
  let steps = self.pattern.length().to_int64()
  let holding = onsets * self.rate * 240000L / (steps * self.milli)
  if holding < 1L {
    1L
  } else if holding < cap {
    holding
  } else {
    cap
  }
}

///|
fn Config::expected(self : Config, until : Int64) -> Array[(Int64, Int32)] {
  let expected = []
  for k = 0L; self.onset(k) < until; k = k + 1L {
    let index = (k % self.pattern.length().to_int64()).to_int()
    if self.pattern[index] is Some(payload) {
      expected.push((self.onset(k), payload))
    }
  }
  expected
}

///|
/// Block lengths: the common 64, 128, 256 and 100, or any from 1 to 4096.
fn lengths(raw : Array[UInt32]) -> Array[Int32] {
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
/// A change made between blocks: an edit of the steps last played, other
/// steps to play, or a tempo.
priv enum Change[T] {
  Edit(Int32, T?)
  Play(Array[T?])
  SetTempo(@transport.Tempo)
}

///|
/// Plays blocks cycling through `lengths` up to `until`, recording each onset
/// as its absolute sample and payload. Each of `changes` is made, in order,
/// before the block that starts at its sample, which becomes a block boundary.
fn[T] played(
  sequencer : @transport.Sequencer[T],
  lengths : Array[Int32],
  until : Int64,
  steps? : @transport.Steps[T],
  changes~ : Array[(Int64, Change[T])] = [],
) -> Array[(Int64, T)] raise {
  let mut steps = steps
  let trace = []
  let mut sample = 0L
  let mut i = 0
  while sample < until {
    let mut limit = until
    for change in changes {
      let (at, change) = change
      if at == sample {
        match change {
          Edit(index, step) => {
            guard steps is Some(steps) else { fail("no steps to edit") }
            steps[index] = step
          }
          Play(table) => {
            let played = @transport.Steps(table[:])
            sequencer.play(played)
            steps = Some(played)
          }
          SetTempo(tempo) => sequencer.set_tempo(tempo)
        }
      } else if sample < at && at < limit {
        limit = at
      }
    }
    let wanted = lengths[i % lengths.length()].to_int64()
    let length = (if wanted < limit - sample { wanted } else { limit - sample }).to_int()
    i += 1
    assert_true(
      sequencer.begin_block(@transport.BlockFrames::BlockFrames(length)) is None,
    )
    while sequencer.next_onset() is Some(payload) {
      let offset = sequencer.onset_offset()
      assert_true(offset >= 0 && offset < length)
      trace.push((sample + offset.to_int64(), payload))
    }
    sample += length.to_int64()
  }
  trace
}

///|
test "four on the floor at 48 kHz and 120 BPM plays every 24000 samples" {
  let steps = [ for i in 0..<16 => if i % 4 == 0 { Some(i) } else { None } ]
  let sequencer = @transport.Sequencer::Sequencer(
    @transport.Steps(steps[:]),
    @transport.Tempo(120.0),
    sample_rate=48000.0,
  )
  sequencer.start()
  assert_eq(
    played(sequencer, [256], 192001L),
    [
      for i in 0..<9 => (i.to_int64() * 24000L, i % 4 * 4)
    ],
  )
}

///|
test "prop: each onset plays at the first sample at or after its step, under any partition" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, Array[UInt32]),
  ) => {
    let (rate, milli, steps, rests, raw) = values
    let config = config(rate, milli, steps, rests)
    let until = config.until(20000L)
    assert_eq(
      played(config.started(), lengths(raw), until),
      config.expected(until),
    )
    true
  })
}

///|
test "prop: block boundaries on onset samples change nothing" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt64, UInt64)) => {
    let (rate, milli, steps, rests, cuts) = values
    let config = config(rate, milli, steps, rests)
    let until = config.until(200000L, onsets=60L)
    let lengths = []
    let mut boundary = 0L
    for k = 0L; config.onset(k) < until; k = k + 1L {
      let at = config.onset(k)
      if at > boundary && (cuts >> (k % 64L).to_int()) % 2UL == 1UL {
        for length = at - boundary; length > 0L; length = length - 65536L {
          lengths.push(if length < 65536L { length.to_int() } else { 65536 })
        }
        boundary = at
      }
    }
    for _ in 0..<4 {
      lengths.push(65536)
    }
    let trace = []
    let sequencer = config.started()
    let mut sample = 0L
    for length in lengths {
      guard sample < until else { break }
      assert_true(
        sequencer.begin_block(@transport.BlockFrames::BlockFrames(length))
        is None,
      )
      while sequencer.next_onset() is Some(payload) {
        let at = sample + sequencer.onset_offset().to_int64()
        if at < until {
          trace.push((at, payload))
        }
      }
      sample += length.to_int64()
    }
    assert_eq(trace, config.expected(until))
    true
  })
}

///|
test "prop: an hour of blocks keeps every onset on its exact sample" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, UInt64)) => {
    let (rate, milli, steps, rests) = values
    let steps = (steps % 64U).reinterpret_as_int() + 1
    let config = config(
      rate,
      milli,
      (steps - 1).reinterpret_as_uint(),
      rests,
      lowest_rate=8000L,
      fastest=2000000L / steps.to_int64(),
    )
    let hour = config.rate * 3600L
    assert_eq(played(config.started(), [65536], hour), config.expected(hour))
    true
  })
}

///|
test "prop: every partition plays the clock's onset trace across a tempo change" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt32, UInt64, Array[UInt32]),
  ) => {
    let (rate, first, second, steps, rests, raw) = values
    let config = config(rate, first, steps, rests, lowest_rate=8000L)
    let second = millibeats((second % 1000000U).reinterpret_as_int() + 1)
    let steps = config.pattern.length().to_int64()
    let reference = []
    for
      entry in onset_trace(
        config.rate.to_double(),
        millibeats(config.milli.to_int()),
        second,
        6400L,
        12800L,
        steps,
        [6400U],
      ) {
      let (step, at) = entry
      if at < 12800L && config.pattern[(step % steps).to_int()] is Some(payload) {
        reference.push((at, payload))
      }
    }
    assert_eq(
      played(config.started(), lengths(raw), 12800L, changes=[
        (6400L, SetTempo(second)),
      ]),
      reference,
    )
    true
  })
}

///|
test "prop: a tempo change while a block is read takes effect from the next block" {
  @qc.quick_check_fn_error((
    values : (
      UInt32,
      UInt32,
      UInt32,
      UInt64,
      UInt32,
      (UInt32, UInt32, Array[UInt32]),
    ),
  ) => {
    let (rate, milli, steps, rests, second, (block, reads, raw)) = values
    let config = config(rate, milli, steps, rests)
    let second = millibeats((second % 1000000U).reinterpret_as_int() + 1)
    let lengths = lengths(raw)
    let until = config.until(20000L)
    let change_block = (block % 8U).reinterpret_as_int()
    let change_after = (reads % 8U).reinterpret_as_int()
    let run = (mid_block : Bool) => {
      let sequencer = config.started()
      let trace = []
      let mut sample = 0L
      for i = 0; sample < until; i = i + 1 {
        let length = lengths[i % lengths.length()]
        assert_true(
          sequencer.begin_block(@transport.BlockFrames::BlockFrames(length))
          is None,
        )
        let mut read = 0
        while sequencer.next_onset() is Some(payload) {
          trace.push((sample + sequencer.onset_offset().to_int64(), payload))
          read += 1
          if mid_block && i == change_block && read == change_after {
            sequencer.set_tempo(second)
          }
        }
        if i == change_block {
          sequencer.set_tempo(second)
        }
        sample += length.to_int64()
      }
      trace
    }
    assert_eq(run(true), run(false))
    true
  })
}

///|
test "prop: a restart plays what a fresh sequencer plays; a stopped one plays nothing" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, (UInt32, UInt32, Array[UInt32])),
  ) => {
    let (rate, milli, steps, rests, (before, reads, raw)) = values
    let config = config(rate, milli, steps, rests)
    let lengths = lengths(raw)
    let until = config.until(20000L)
    let sequencer = config.started()
    let last = (before % 8U).reinterpret_as_int()
    for i in 0..<=last {
      let frames = @transport.BlockFrames::BlockFrames(
        lengths[i % lengths.length()],
      )
      assert_true(sequencer.begin_block(frames) is None)
      if i < last {
        while sequencer.next_onset() is Some(_) {

        }
      } else {
        for _ in 0..<(reads % 4U).reinterpret_as_int() {
          ignore(sequencer.next_onset())
        }
      }
    }
    sequencer.stop()
    assert_eq(sequencer.next_onset(), None)
    assert_eq(played(sequencer, lengths, until), [])
    sequencer.start()
    assert_eq(
      played(sequencer, lengths, until),
      played(config.started(), lengths, until),
    )
    true
  })
}

///|
test "prop: a block is refused until the last one is read to its end, and no onset plays late" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, Array[UInt32], Array[UInt32]),
  ) => {
    let (rate, milli, steps, rests, raw, limits) = values
    let config = config(rate, milli, steps, rests)
    let lengths = lengths(raw)
    let limits = if limits.is_empty() { [3U] } else { limits }
    let until = config.until(20000L)
    let sequencer = config.started()
    let trace = []
    let mut sample = 0L
    for i = 0; sample < until; i = i + 1 {
      let wanted = lengths[i % lengths.length()].to_int64()
      let length = (if wanted < until - sample {
        wanted
      } else {
        until - sample
      }).to_int()
      let frames = @transport.BlockFrames::BlockFrames(length)
      assert_true(sequencer.begin_block(frames) is None)
      let mut ended = false
      for _ in 0..<(limits[i % limits.length()] % 4U).reinterpret_as_int() {
        match sequencer.next_onset() {
          Some(payload) =>
            trace.push((sample + sequencer.onset_offset().to_int64(), payload))
          None => {
            ended = true
            break
          }
        }
      }
      if !ended {
        assert_eq(sequencer.begin_block(frames), Some(OnsetsUnread))
      }
      while sequencer.next_onset() is Some(payload) {
        trace.push((sample + sequencer.onset_offset().to_int64(), payload))
      }
      sample += length.to_int64()
    }
    assert_eq(trace, config.expected(until))
    true
  })
}

///|
test "prop: steps are made of exactly 1 through 65536 of them" {
  let edges = [0, 1, 65536, 65537]
  @qc.quick_check_fn_error((count : UInt32) => {
    let count = if count % 4U == 0U {
      edges[(count / 4U % 4U).reinterpret_as_int()]
    } else {
      (count % 66000U).reinterpret_as_int()
    }
    let steps : Array[Int32?] = Array::make(count, None)
    let made = Ok(@transport.Steps(steps[:])) catch { e => Err(e) }
    match made {
      Ok(made) => {
        assert_true(count >= 1 && count <= 65536)
        assert_eq(made.length(), count)
      }
      Err(error) => {
        assert_eq(error, InvalidStepCount)
        assert_true(count < 1 || count > 65536)
      }
    }
    true
  })
}

///|
test "prop: a sequencer plays at exactly the integral sample rates from 1 through 384000" {
  let edges = [
    0.0 / 0.0,
    1.0 / 0.0,
    -1.0 / 0.0,
    0.0,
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
    let tempo = @transport.Tempo(120.0)
    let steps = @transport.Steps([Some(1)][:])
    let made = Ok(
      @transport.Sequencer::Sequencer(steps, tempo, sample_rate=rate),
    ) catch {
      e => Err(e)
    }
    let integral = rate >= 1.0 && rate <= 384000.0 && rate.floor() == rate
    match made {
      Ok(_) => assert_true(integral)
      Err(error) => {
        assert_eq(error, InvalidSampleRate)
        assert_true(!integral)
      }
    }
    true
  })
}

///|
test "prop: steps on the same sample play in step order" {
  @qc.quick_check_fn_error((values : (UInt32, UInt32, UInt32, Array[UInt32])) => {
    let (rate, milli, steps, raw) = values
    let steps = (steps % 57U).reinterpret_as_int() + 8
    let config = {
      rate: (rate % 8U).to_uint64().reinterpret_as_int64() + 1L,
      milli: (milli % 500001U).to_uint64().reinterpret_as_int64() + 500000L,
      pattern: [
        for i in 0..<steps => Some(i)
      ],
    }
    let until = config.until(64L, onsets=2000L)
    let trace = played(config.started(), lengths(raw), until)
    assert_eq(trace, config.expected(until))
    let shared = for i in 1..<trace.length() {
      if trace[i].0 == trace[i - 1].0 {
        break true
      }
    } nobreak {
      false
    }
    assert_true(shared)
    true
  })
}
