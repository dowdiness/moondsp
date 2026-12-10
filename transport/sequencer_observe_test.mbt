///|
/// Plays blocks cycling through `lengths` up to `until`, recording every step
/// boundary (including rests) as `(sample, step_index, payload)`.
fn[T] stepped(
  sequencer : @transport.Sequencer[T],
  lengths : Array[Int32],
  until : Int64,
  steps? : @transport.Steps[T],
  changes~ : Array[(Int64, Change[T])] = [],
) -> Array[(Int64, Int32, T?)] raise {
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
            let played = @transport.Steps(table[:], cycles=1)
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
      sequencer.begin_block(@transport.BlockFrames::BlockFrames(length))
      is Ready,
    )
    while sequencer.next_step() is Some(step) {
      let offset = sequencer.step_offset()
      assert_true(offset >= 0 && offset < length)
      trace.push((sample + offset.to_int64(), step, sequencer.step_payload()))
    }
    sample += length.to_int64()
  }
  trace
}

///|
fn Config::expected_steps(
  self : Config,
  until : Int64,
) -> Array[(Int64, Int32, Int32?)] {
  let expected = []
  for k = 0L; self.onset(k) < until; k = k + 1L {
    let index = (k % self.pattern.length().to_int64()).to_int()
    expected.push((self.onset(k), index, self.pattern[index]))
  }
  expected
}

///|
fn quantize_nearest_step(
  sequencer : @transport.Sequencer[Int32],
  step_count : Int32,
) -> Int32 {
  let step = sequencer.current_step()
  let num = sequencer.step_phase_num()
  let den = sequencer.step_phase_den()
  if 2L * num >= den {
    (step + 1) % step_count
  } else {
    step
  }
}

///|
fn advance_to(
  sequencer : @transport.Sequencer[Int32],
  lengths : Array[Int32],
  until : Int64,
  tempo_change? : (Int64, @transport.Tempo),
) -> Unit raise {
  let mut sample = 0L
  let mut i = 0
  while sample < until {
    let mut limit = until
    if tempo_change is Some((at, tempo)) {
      if at == sample {
        sequencer.set_tempo(tempo)
      } else if sample < at && at < limit {
        limit = at
      }
    }
    let wanted = lengths[i % lengths.length()].to_int64()
    let length = (if wanted < limit - sample { wanted } else { limit - sample }).to_int()
    i += 1
    assert_true(
      sequencer.begin_block(@transport.BlockFrames::BlockFrames(length))
      is Ready,
    )
    while sequencer.next_step() is Some(_) {

    }
    sample += length.to_int64()
  }
}

///|
test "next_step observes all 16 steps including rests at 48 kHz and 120 BPM" {
  let steps = [ for i in 0..<16 => if i % 4 == 0 { Some(i) } else { None } ]
  let sequencer = @transport.Sequencer::Sequencer(
    @transport.Steps(steps[:], cycles=1),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  assert_eq(
    stepped(sequencer, [256], 96001L),
    [
      for i in 0..<=16 => {
        let index = i % 16
        (i.to_int64() * 6000L, index, steps[index])
      }
    ],
  )
}

///|
test "next_step observes every boundary in an all-rest pattern while next_onset yields nothing" {
  let pattern : Array[Int32?] = [None, None, None, None]
  let a = @transport.Sequencer::Sequencer(
    @transport.Steps(pattern[:], cycles=1),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  let b = @transport.Sequencer::Sequencer(
    @transport.Steps(pattern[:], cycles=1),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  a.start()
  b.start()
  assert_eq(played(a, [256], 96001L), [])
  assert_eq(stepped(b, [256], 96001L), [
    (0L, 0, None),
    (24000L, 1, None),
    (48000L, 2, None),
    (72000L, 3, None),
    (96000L, 0, None),
  ])
  assert_eq(b.current_step(), 0)
  assert_eq(b.step_phase_num(), 1L)
  assert_eq(b.step_phase_den(), 24000L)
}

///|
test "step_phase and nearest-step quantization at exact fractions and wraparound" {
  let steps = [ for i in 0..<16 => Some(i) ]
  let sequencer = @transport.Sequencer::Sequencer(
    @transport.Steps(steps[:], cycles=1),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  sequencer.start()
  assert_eq(sequencer.current_step(), 0)
  assert_eq(sequencer.step_phase_num(), 0L)
  assert_eq(sequencer.step_phase_den(), 1L)
  assert_eq(sequencer.step_phase(), 0.0)
  assert_eq(quantize_nearest_step(sequencer, 16), 0)

  // 1500 / 6000 = 1 / 4 of step 0
  advance_to(sequencer, [256], 1500L)
  assert_eq(sequencer.current_step(), 0)
  assert_eq(sequencer.step_phase_num(), 1L)
  assert_eq(sequencer.step_phase_den(), 4L)
  assert_eq(sequencer.step_phase(), 0.25)
  assert_eq(quantize_nearest_step(sequencer, 16), 0)

  // 2999 / 6000 -> still quantizes to step 0
  advance_to(sequencer, [256], 1499L)
  assert_eq(sequencer.current_step(), 0)
  assert_eq(sequencer.step_phase_num(), 2999L)
  assert_eq(sequencer.step_phase_den(), 6000L)
  assert_eq(quantize_nearest_step(sequencer, 16), 0)

  // 3000 / 6000 = 1 / 2 -> quantizes to step 1
  advance_to(sequencer, [1], 1L)
  assert_eq(sequencer.current_step(), 0)
  assert_eq(sequencer.step_phase_num(), 1L)
  assert_eq(sequencer.step_phase_den(), 2L)
  assert_eq(sequencer.step_phase(), 0.5)
  assert_eq(quantize_nearest_step(sequencer, 16), 1)

  // 6000 samples -> exact start of step 1
  advance_to(sequencer, [256], 3000L)
  assert_eq(sequencer.current_step(), 1)
  assert_eq(sequencer.step_phase_num(), 0L)
  assert_eq(sequencer.step_phase_den(), 1L)
  assert_eq(sequencer.step_phase(), 0.0)
  assert_eq(quantize_nearest_step(sequencer, 16), 1)

  // 93000 samples -> step 15 at phase 1/2 -> wraps quantization to step 0
  advance_to(sequencer, [1024], 87000L)
  assert_eq(sequencer.current_step(), 15)
  assert_eq(sequencer.step_phase_num(), 1L)
  assert_eq(sequencer.step_phase_den(), 2L)
  assert_eq(quantize_nearest_step(sequencer, 16), 0)

  // 96000 samples -> exact cycle wraparound to step 0
  advance_to(sequencer, [512], 3000L)
  assert_eq(sequencer.current_step(), 0)
  assert_eq(sequencer.step_phase_num(), 0L)
  assert_eq(sequencer.step_phase_den(), 1L)
  assert_eq(sequencer.step_phase(), 0.0)
}

///|
test "stopped sequencer yields no steps and freezes playhead until restart" {
  let steps = [ for i in 0..<4 => if i % 2 == 0 { Some(i) } else { None } ]
  let sequencer = @transport.Sequencer::Sequencer(
    @transport.Steps(steps[:], cycles=1),
    @transport.Tempo(120.0),
    sample_rate=@transport.SampleRate(48000.0),
  )
  assert_eq(sequencer.next_step(), None)
  assert_eq(sequencer.current_step(), 0)
  assert_eq(sequencer.step_phase_num(), 0L)
  assert_eq(sequencer.step_phase_den(), 1L)

  sequencer.start()
  advance_to(sequencer, [256], 30000L)
  assert_eq(sequencer.current_step(), 1)
  assert_eq(sequencer.step_phase_num(), 1L)
  assert_eq(sequencer.step_phase_den(), 4L)

  sequencer.stop()
  assert_eq(sequencer.next_step(), None)
  assert_true(
    sequencer.begin_block(@transport.BlockFrames::BlockFrames(256)) is Ready,
  )
  assert_eq(sequencer.next_step(), None)
  assert_eq(sequencer.current_step(), 1)
  assert_eq(sequencer.step_phase_num(), 1L)
  assert_eq(sequencer.step_phase_den(), 4L)

  sequencer.start()
  assert_eq(sequencer.current_step(), 0)
  assert_eq(sequencer.step_phase_num(), 0L)
  assert_eq(sequencer.step_phase_den(), 1L)
}

///|
test "prop: next_step reports every step boundary including rests under any partition" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, Array[UInt32]),
  ) => {
    let (rate, milli, steps, rests, raw) = values
    let config = config(rate, milli, steps, rests)
    let until = config.until(20000L)
    let partition = lengths(raw)
    let step_trace = stepped(config.started(), partition, until)
    assert_eq(step_trace, config.expected_steps(until))
    let onsets_from_steps = []
    for entry in step_trace {
      if entry.2 is Some(payload) {
        onsets_from_steps.push((entry.0, payload))
      }
    }
    assert_eq(onsets_from_steps, played(config.started(), partition, until))
    true
  })
}

///|
test "prop: next_step agrees with next_onset across live edits, play, and tempo changes" {
  @qc.quick_check_fn_error((
    values : (
      UInt32,
      UInt32,
      UInt32,
      UInt64,
      Array[UInt32],
      Array[(UInt64, UInt64)],
    ),
  ) => {
    let (rate, milli, steps, rests, raw, edits) = values
    let config = config(rate, milli, steps, rests, lowest_rate=8000L)
    let until = config.until(12800L)
    let change_list = changes(config, until, edits)
    let partition = lengths(raw)
    let steps_a = config.steps()
    let steps_b = config.steps()
    let step_trace = stepped(
      config.playing(steps_a),
      partition,
      until,
      steps=steps_a,
      changes=change_list,
    )
    let onset_trace = played(
      config.playing(steps_b),
      partition,
      until,
      steps=steps_b,
      changes=change_list,
    )
    let filtered = []
    for entry in step_trace {
      if entry.2 is Some(payload) {
        filtered.push((entry.0, payload))
      }
    }
    assert_eq(filtered, onset_trace)
    true
  })
}

///|
test "prop: next_step enforces block draining before begin_block without dropping steps" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, Array[UInt32], Array[UInt32]),
  ) => {
    let (rate, milli, steps, rests, raw, limits) = values
    let config = config(rate, milli, steps, rests)
    let partition = lengths(raw)
    let limits = if limits.is_empty() { [3U] } else { limits }
    let until = config.until(20000L)
    let sequencer = config.started()
    let trace = []
    let mut sample = 0L
    for i = 0; sample < until; i = i + 1 {
      let wanted = partition[i % partition.length()].to_int64()
      let length = (if wanted < until - sample {
        wanted
      } else {
        until - sample
      }).to_int()
      let frames = @transport.BlockFrames::BlockFrames(length)
      assert_true(sequencer.begin_block(frames) is Ready)
      let mut ended = false
      for _ in 0..<(limits[i % limits.length()] % 4U).reinterpret_as_int() {
        match sequencer.next_step() {
          Some(step) =>
            trace.push(
              (
                sample + sequencer.step_offset().to_int64(),
                step,
                sequencer.step_payload(),
              ),
            )
          None => {
            ended = true
            break
          }
        }
      }
      if !ended {
        assert_eq(sequencer.begin_block(frames), OnsetsUnread)
      }
      while sequencer.next_step() is Some(step) {
        trace.push(
          (
            sample + sequencer.step_offset().to_int64(),
            step,
            sequencer.step_payload(),
          ),
        )
      }
      sample += length.to_int64()
    }
    assert_eq(trace, config.expected_steps(until))
    true
  })
}

///|
test "prop: current_step and step_phase are identical across arbitrary block partitions and tempo changes" {
  @qc.quick_check_fn_error((
    values : (
      UInt32,
      UInt32,
      UInt32,
      UInt32,
      UInt64,
      (Array[UInt32], Array[UInt32], UInt32),
    ),
  ) => {
    let (rate, first, second, steps, rests, (raw_a, raw_b, target)) = values
    let config = config(rate, first, steps, rests, lowest_rate=8000L)
    let second = millibeats((second % 1000000U).reinterpret_as_int() + 1)
    let until = (target % 20000U).to_uint64().reinterpret_as_int64() + 1L
    let change_at = until / 2L
    let seq_a = config.started()
    let seq_b = config.started()
    advance_to(seq_a, lengths(raw_a), until, tempo_change=(change_at, second))
    advance_to(seq_b, lengths(raw_b), until, tempo_change=(change_at, second))
    let count = config.pattern.length()
    assert_eq(seq_a.current_step(), seq_b.current_step())
    assert_eq(seq_a.step_phase_num(), seq_b.step_phase_num())
    assert_eq(seq_a.step_phase_den(), seq_b.step_phase_den())
    assert_eq(seq_a.step_phase(), seq_b.step_phase())
    assert_eq(
      quantize_nearest_step(seq_a, count),
      quantize_nearest_step(seq_b, count),
    )
    assert_true(seq_a.current_step() >= 0 && seq_a.current_step() < count)
    assert_true(
      seq_a.step_phase_num() >= 0L &&
      seq_a.step_phase_num() < seq_a.step_phase_den(),
    )
    assert_true(seq_a.step_phase_den() >= 1L)
    assert_true(seq_a.step_phase() >= 0.0 && seq_a.step_phase() < 1.0)
    true
  })
}

///|
test "prop: current_step and step_phase match exact rational tick position across wraparound" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt64, Array[UInt32], UInt32),
  ) => {
    let (rate, milli, steps, rests, raw, target) = values
    let config = config(rate, milli, steps, rests)
    let until = (target % 50000U).to_uint64().reinterpret_as_int64() + 1L
    let sequencer = config.started()
    advance_to(sequencer, lengths(raw), until)
    let scale = config.rate * 240000L
    let count = config.pattern.length().to_int64()
    let ticks = until * config.milli
    let scaled = ticks % scale * count
    let expected_step = (scaled / scale).to_int()
    let expected_rem = scaled % scale
    assert_eq(sequencer.current_step(), expected_step)
    let num = sequencer.step_phase_num()
    let den = sequencer.step_phase_den()
    assert_true(scale % den == 0L)
    assert_eq(num * (scale / den), expected_rem)
    assert_eq(
      sequencer.step_phase(),
      expected_rem.to_double() / scale.to_double(),
    )
    true
  })
}
