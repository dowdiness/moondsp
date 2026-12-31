///|
priv enum TransportOp {
  ChangeTempo(@meter.Tempo)
  StopClock
  StartClock
}

///|
fn make_track_patterns(
  track_count : Int32,
  steps_seed : UInt32,
  rests_seed : UInt64,
) -> Array[Array[Int32?]] {
  let patterns = []
  for t in 0..<track_count {
    let shift = t * 7 % 24
    let count = (((steps_seed >> shift) + t.reinterpret_as_uint() * 3U) % 64U).reinterpret_as_int() +
      1
    let rests = rests_seed ^
      (t.to_int64().reinterpret_as_uint64() * 0x9E3779B97F4A7C15UL)
    let pattern = [
      for i in 0..<count => {
        if ((rests >> (i % 64)) & 1UL) == 1UL {
          None
        } else {
          Some(t * 1000 + i)
        }
      }
    ]
    patterns.push(pattern)
  }
  patterns
}

///|
test "prop: tracks on one clock match independent sequencers across tempo, start/stop, and any partition" {
  @qc.quick_check_fn_error((
    values : (
      UInt32,
      UInt32,
      UInt32,
      UInt32,
      UInt64,
      (Array[UInt32], Array[(UInt32, UInt32, UInt32)]),
    ),
  ) => {
    let (
      rate_raw,
      milli_raw,
      tracks_raw,
      steps_raw,
      rests_raw,
      (raw_lengths, raw_ops),
    ) = values
    let rate = (rate_raw.to_uint64() % 376001UL).reinterpret_as_int64() + 8000L
    let milli = (milli_raw.to_uint64() % 1000000UL).reinterpret_as_int64() + 1L
    let track_count = (tracks_raw % 5U).reinterpret_as_int() + 1
    let patterns = make_track_patterns(track_count, steps_raw, rests_raw)
    let sample_rate = @meter.SampleRate(rate.to_double())
    let initial_tempo = millibeats(milli.to_int())
    let block_lengths = lengths(raw_lengths)
    let until = 20000L

    let ops : Array[(Int64, TransportOp)] = []
    for (at_raw, kind_raw, tempo_raw) in raw_ops {
      let at = (at_raw.to_uint64() % until.reinterpret_as_uint64()).reinterpret_as_int64()
      let op = match kind_raw % 3U {
        0U =>
          ChangeTempo(
            millibeats((tempo_raw % 1000000U).reinterpret_as_int() + 1),
          )
        1U => StopClock
        _ => StartClock
      }
      ops.push((at, op))
    }

    let shared_clock = @transport.Clock::at_start(initial_tempo, sample_rate)
    let tracks : Array[@transport.Track[Int32]] = []
    let sequencers : Array[@transport.Sequencer[Int32]] = []
    let track_traces : Array[Array[(Int64, Int32)]] = []
    let seq_traces : Array[Array[(Int64, Int32)]] = []
    for pattern in patterns {
      tracks.push(
        @transport.Track(
          @transport.Steps::over(pattern[:], cycles=1),
          shared_clock,
        ),
      )
      sequencers.push(
        @transport.Sequencer(
          @transport.Steps::over(pattern[:], cycles=1),
          initial_tempo,
          sample_rate~,
        ),
      )
      track_traces.push([])
      seq_traces.push([])
    }

    shared_clock.start()
    for seq in sequencers {
      seq.start()
    }

    let mut sample = 0L
    let mut i = 0
    while sample < until {
      let mut limit = until
      for (at, op) in ops {
        if at == sample {
          match op {
            ChangeTempo(tempo) => {
              shared_clock.set_tempo(tempo)
              for seq in sequencers {
                seq.set_tempo(tempo)
              }
            }
            StopClock => {
              shared_clock.stop()
              for seq in sequencers {
                seq.stop()
              }
            }
            StartClock => {
              shared_clock.start()
              for seq in sequencers {
                seq.start()
              }
            }
          }
        } else if sample < at && at < limit {
          limit = at
        }
      }
      let wanted = block_lengths[i % block_lengths.length()].to_int64()
      let length = (if wanted < limit - sample {
        wanted
      } else {
        limit - sample
      }).to_int()
      i += 1
      let frames = @meter.BlockFrames(length)

      guard shared_clock.next_block(frames) is Some(shared_block) else {
        assert_false(shared_clock.is_running())
        for t in 0..<track_count {
          assert_true(sequencers[t].next_block(frames) is None)
          assert_false(sequencers[t].is_running())
          assert_eq(
            tracks[t].playhead.index(),
            sequencers[t].track.playhead.index(),
          )
          assert_eq(
            tracks[t].playhead.phase(),
            sequencers[t].track.playhead.phase(),
          )
        }
        sample += length.to_int64()
        continue
      }
      for t in 0..<track_count {
        while tracks[t].next_hit(shared_block)
              is Some({ offset, payload: Some(payload), .. }) {
          assert_true(offset >= 0 && offset < length)
          track_traces[t].push((sample + offset.to_int64(), payload))
        }

        guard sequencers[t].next_block(frames) is Some(seq_block) else {
          fail("expected running sequencer block")
        }
        while sequencers[t].track.next_hit(seq_block)
              is Some({ offset, payload: Some(payload), .. }) {
          assert_true(offset >= 0 && offset < length)
          seq_traces[t].push((sample + offset.to_int64(), payload))
        }

        assert_eq(
          tracks[t].playhead.index(),
          sequencers[t].track.playhead.index(),
        )
        assert_eq(
          tracks[t].playhead.phase(),
          sequencers[t].track.playhead.phase(),
        )
      }
      sample += length.to_int64()
    }

    assert_eq(track_traces, seq_traces)
    true
  })
}

///|
test "prop: tracks on one clock match independent sequencers when observing all steps including rests" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt32, UInt64, Array[UInt32]),
  ) => {
    let (rate_raw, milli_raw, tracks_raw, steps_raw, rests_raw, raw_lengths) = values
    let rate = (rate_raw.to_uint64() % 376001UL).reinterpret_as_int64() + 8000L
    let milli = (milli_raw.to_uint64() % 1000000UL).reinterpret_as_int64() + 1L
    let track_count = (tracks_raw % 4U).reinterpret_as_int() + 1
    let patterns = make_track_patterns(track_count, steps_raw, rests_raw)
    let sample_rate = @meter.SampleRate(rate.to_double())
    let initial_tempo = millibeats(milli.to_int())
    let block_lengths = lengths(raw_lengths)
    let until = 16000L

    let shared_clock = @transport.Clock::at_start(initial_tempo, sample_rate)
    let tracks : Array[@transport.Track[Int32]] = []
    let sequencers : Array[@transport.Sequencer[Int32]] = []
    let track_traces : Array[Array[(Int64, Int32, Int32?)]] = []
    let seq_traces : Array[Array[(Int64, Int32, Int32?)]] = []
    for pattern in patterns {
      tracks.push(
        @transport.Track(
          @transport.Steps::over(pattern[:], cycles=1),
          shared_clock,
        ),
      )
      sequencers.push(
        @transport.Sequencer(
          @transport.Steps::over(pattern[:], cycles=1),
          initial_tempo,
          sample_rate~,
        ),
      )
      track_traces.push([])
      seq_traces.push([])
    }

    shared_clock.start()
    for seq in sequencers {
      seq.start()
    }

    let mut sample = 0L
    let mut i = 0
    while sample < until {
      let wanted = block_lengths[i % block_lengths.length()].to_int64()
      let length = (if wanted < until - sample {
        wanted
      } else {
        until - sample
      }).to_int()
      i += 1
      let frames = @meter.BlockFrames(length)

      guard shared_clock.next_block(frames) is Some(shared_block) else {
        fail("expected shared block")
      }
      for t in 0..<track_count {
        while tracks[t].next(shared_block)
              is Some({ index: step, offset, payload, }) {
          track_traces[t].push((sample + offset.to_int64(), step, payload))
        }

        guard sequencers[t].next_block(frames) is Some(seq_block) else {
          fail("expected sequencer block")
        }
        while sequencers[t].track.next(seq_block)
              is Some({ index: step, offset, payload, }) {
          seq_traces[t].push((sample + offset.to_int64(), step, payload))
        }
      }
      sample += length.to_int64()
    }

    assert_eq(track_traces, seq_traces)
    true
  })
}

///|
test "prop: a single tempo change on the shared clock reaches every track at the same sample" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt32, UInt32, UInt32, (UInt32, Array[UInt32])),
  ) => {
    let (
      rate_raw,
      first_raw,
      second_raw,
      tracks_raw,
      steps_raw,
      (change_raw, raw_lengths),
    ) = values
    let rate = (rate_raw.to_uint64() % 376001UL).reinterpret_as_int64() + 8000L
    let first = millibeats((first_raw % 1000000U).reinterpret_as_int() + 1)
    let second = millibeats((second_raw % 1000000U).reinterpret_as_int() + 1)
    let track_count = (tracks_raw % 5U).reinterpret_as_int() + 2
    let sample_rate = @meter.SampleRate(rate.to_double())
    let block_lengths = lengths(raw_lengths)
    let change_at = (change_raw.to_uint64() % 8000UL).reinterpret_as_int64() +
      1L
    let until = change_at + 8000L

    // Each track has its own step count, all firing on every step so cycle
    // boundaries (step 0) and exact onset traces can be compared across tracks.
    let step_counts : Array[Int32] = []
    let clock = @transport.Clock::at_start(first, sample_rate)
    let tracks : Array[@transport.Track[Int32]] = []
    let cycle_starts : Array[Array[Int64]] = []
    let traces : Array[Array[(Int64, Int32)]] = []
    for t in 0..<track_count {
      let count = (((steps_raw >> (t * 5 % 24)) + t.reinterpret_as_uint() * 2U) %
        32U).reinterpret_as_int() +
        1
      step_counts.push(count)
      let pattern : Array[Int32?] = [ for s in 0..<count => Some(s) ]
      tracks.push(
        @transport.Track(@transport.Steps::over(pattern[:], cycles=1), clock),
      )
      cycle_starts.push([])
      traces.push([])
    }

    clock.start()
    let mut sample = 0L
    let mut i = 0
    while sample < until {
      if sample == change_at {
        clock.set_tempo(second)
      }
      let limit = if sample < change_at { change_at } else { until }
      let wanted = block_lengths[i % block_lengths.length()].to_int64()
      let length = (if wanted < limit - sample {
        wanted
      } else {
        limit - sample
      }).to_int()
      i += 1
      let frames = @meter.BlockFrames(length)
      guard clock.next_block(frames) is Some(block) else {
        fail("expected block")
      }
      for t in 0..<track_count {
        while tracks[t].next_hit(block)
              is Some({ offset, payload: Some(step), .. }) {
          let at = sample + offset.to_int64()
          traces[t].push((at, step))
          if step == 0 {
            cycle_starts[t].push(at)
          }
        }
      }
      sample += length.to_int64()
    }

    // Every track hits cycle start (step 0) at the exact same samples, both
    // before and after the single tempo change.
    for t in 1..<track_count {
      assert_eq(cycle_starts[t], cycle_starts[0])
    }

    // And every track matches the exact reference onset trace for the tempo
    // change applied at `change_at`.
    for t in 0..<track_count {
      let count = step_counts[t].to_int64()
      let reference = []
      for
        entry in onset_trace(
          rate.to_double(),
          first,
          second,
          change_at,
          until,
          count,
          [change_at.reinterpret_as_uint64().to_uint()],
        ) {
        let (step, at) = entry
        if at < until {
          reference.push((at, (step % count).to_int()))
        }
      }
      assert_eq(traces[t], reference)
    }
    true
  })
}

///|
test "prop: a single restart on the shared clock reaches every track at the same sample" {
  @qc.quick_check_fn_error((
    values : (
      UInt32,
      UInt32,
      UInt32,
      UInt32,
      UInt64,
      (UInt32, UInt32, Array[UInt32]),
    ),
  ) => {
    let (
      rate_raw,
      milli_raw,
      tracks_raw,
      steps_raw,
      rests_raw,
      (before_raw, reads_raw, raw_lengths),
    ) = values
    let rate = (rate_raw.to_uint64() % 376001UL).reinterpret_as_int64() + 8000L
    let milli = (milli_raw.to_uint64() % 1000000UL).reinterpret_as_int64() + 1L
    let track_count = (tracks_raw % 5U).reinterpret_as_int() + 2
    let patterns = make_track_patterns(track_count, steps_raw, rests_raw)
    // Ensure step 0 is non-rest on every track so we directly observe aligned restart at offset 0.
    for t in 0..<track_count {
      patterns[t][0] = Some(t * 1000)
    }
    let sample_rate = @meter.SampleRate(rate.to_double())
    let tempo = millibeats(milli.to_int())
    let block_lengths = lengths(raw_lengths)
    let until = 16000L

    let clock = @transport.Clock::at_start(tempo, sample_rate)
    let tracks : Array[@transport.Track[Int32]] = []
    for pattern in patterns {
      tracks.push(
        @transport.Track(@transport.Steps::over(pattern[:], cycles=1), clock),
      )
    }

    clock.start()
    let before_blocks = (before_raw % 8U).reinterpret_as_int()
    let mut last_block : @transport.Block? = None
    for b in 0..<=before_blocks {
      let frames = @meter.BlockFrames(block_lengths[b % block_lengths.length()])
      guard clock.next_block(frames) is Some(block) else {
        fail("expected block")
      }
      last_block = Some(block)
      for t in 0..<track_count {
        if b < before_blocks {
          while tracks[t].next_hit(block) is Some(_) {

          }
        } else {
          // Leave some tracks partially read before stop/restart.
          for _ in 0..<(reads_raw % 4U).reinterpret_as_int() {
            ignore(tracks[t].next_hit(block))
          }
        }
      }
    }

    // One stop silences every track immediately, including partially read blocks.
    clock.stop()
    assert_false(clock.is_running())
    guard last_block is Some(stale_block) else { fail("missing block") }
    for t in 0..<track_count {
      assert_true(tracks[t].next_hit(stale_block) is None)
      assert_true(tracks[t].next(stale_block) is None)
    }
    assert_true(clock.next_block(@meter.BlockFrames(128)) is None)

    // One restart aligns every track at sample 0 (offset 0 of the first block)
    // and reproduces fresh independent sequencers identically.
    clock.start()
    assert_true(clock.is_running())
    let fresh_seqs : Array[@transport.Sequencer[Int32]] = []
    let restarted_traces : Array[Array[(Int64, Int32)]] = []
    let fresh_traces : Array[Array[(Int64, Int32)]] = []
    for pattern in patterns {
      let seq = @transport.Sequencer(
        @transport.Steps::over(pattern[:], cycles=1),
        tempo,
        sample_rate~,
      )
      seq.start()
      fresh_seqs.push(seq)
      restarted_traces.push([])
      fresh_traces.push([])
    }

    let mut sample = 0L
    let mut i = 0
    while sample < until {
      let wanted = block_lengths[i % block_lengths.length()].to_int64()
      let length = (if wanted < until - sample {
        wanted
      } else {
        until - sample
      }).to_int()
      i += 1
      let frames = @meter.BlockFrames(length)
      guard clock.next_block(frames) is Some(block) else {
        fail("expected block")
      }
      for t in 0..<track_count {
        while tracks[t].next_hit(block)
              is Some({ offset, payload: Some(payload), .. }) {
          restarted_traces[t].push((sample + offset.to_int64(), payload))
        }
        guard fresh_seqs[t].next_block(frames) is Some(seq_block) else {
          fail("expected sequencer block")
        }
        while fresh_seqs[t].track.next_hit(seq_block)
              is Some({ offset, payload: Some(payload), .. }) {
          fresh_traces[t].push((sample + offset.to_int64(), payload))
        }
      }
      sample += length.to_int64()
    }

    // Every track restarted at sample 0.
    for t in 0..<track_count {
      assert_true(restarted_traces[t].length() > 0)
      assert_eq(restarted_traces[t][0], (0L, t * 1000))
    }
    assert_eq(restarted_traces, fresh_traces)
    true
  })
}

///|
test "a shared tempo change takes effect on every track in the next block" {
  let sample_rate = @meter.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(@meter.Tempo(120.0), sample_rate)
  let steps_a = @transport.Steps::over([Some(1), None, Some(2), None], cycles=1)
  let steps_b = @transport.Steps::over(
    [Some(10), Some(20), Some(30), Some(40)],
    cycles=1,
  )
  let track_a = @transport.Track(steps_a, clock)
  let track_b = @transport.Track(steps_b, clock)
  let frames = @meter.BlockFrames(48000)

  clock.start()
  guard clock.next_block(frames) is Some(b0) else { fail("expected b0") }
  assert_true(track_a.next_hit(b0) is Some({ payload: Some(1), .. }))
  // Change tempo mid-block before track_b even begins reading this block.
  clock.set_tempo(@meter.Tempo(240.0))
  while track_a.next_hit(b0) is Some(_) {

  }
  let b_offsets = []
  while track_b.next_hit(b0) is Some({ offset, payload: Some(_), .. }) {
    b_offsets.push(offset)
  }
  // At 120 BPM (not 240 BPM), 4 steps per 4-beat cycle = 1 beat = 24000 samples per step.
  assert_eq(b_offsets, [0, 24000])

  // Next block runs at 240 BPM for both tracks (12000 samples per step).
  guard clock.next_block(frames) is Some(b1) else { fail("expected b1") }
  let a_next = []
  while track_a.next_hit(b1) is Some({ offset, payload: Some(p), .. }) {
    a_next.push((offset, p))
  }
  let b_next = []
  while track_b.next_hit(b1) is Some({ offset, payload: Some(p), .. }) {
    b_next.push((offset, p))
  }
  assert_eq(a_next, [(0, 2), (24000, 1)])
  assert_eq(b_next, [(0, 30), (12000, 40), (24000, 10), (36000, 20)])
}

///|
test "each instrument takes its edits at its first read of the shared block" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let sixteenths = @transport.StepRate(steps=16)
  let triplets = @transport.StepRate(steps=12)
  let kick = @transport.Steps([Some("kick"), None], sixteenths)
  let hat = @transport.Steps([Some("closed"), None], sixteenths)
  let kick_track = @transport.Track(kick, clock)
  let hat_track = @transport.Track(hat, clock)
  clock.start()
  guard clock.next_block(@meter.BlockFrames(16001)) is Some(b0) else {
    fail("expected b0")
  }
  // kick_track opens b0 on its first read before the edits.
  guard kick_track.next_hit(b0)
    is Some({ offset: 0, payload: Some("kick"), .. }) else {
    fail("missing kick")
  }
  kick[0] = Some("accent")
  hat[0] = Some("open")
  for pattern in [kick, hat] {
    assert_eq(pattern.set_loop_length(1), Accepted)
    pattern.set_step_rate(triplets)
  }
  // kick_track keeps its pre-edit snapshot for the rest of b0.
  guard kick_track.next_hit(b0)
    is Some({ offset: 12000, payload: Some("kick"), .. }) else {
    fail("missing second kick")
  }
  // hat_track opens b0 on its first read after the edits.
  for offset in [0, 8000, 16000] {
    guard hat_track.next_hit(b0) is Some({ offset: at, payload, .. }) else {
      fail("missing hit")
    }
    assert_eq(at, offset)
    assert_eq(payload, Some("open"))
  }
  assert_true(kick_track.next_hit(b0) is None)
  assert_true(hat_track.next_hit(b0) is None)
  // At sample 24,000 both instruments play triplets together.
  guard clock.next_block(@meter.BlockFrames(8000)) is Some(b1) else {
    fail("expected b1")
  }
  assert_true(
    kick_track.next_hit(b1)
    is Some({ offset: 7999, payload: Some("accent"), .. }),
  )
  assert_true(
    hat_track.next_hit(b1) is Some({ offset: 7999, payload: Some("open"), .. }),
  )
  assert_true(kick_track.next_hit(b1) is None)
  assert_true(hat_track.next_hit(b1) is None)
}

///|
test "a shared track drops unread steps on the next block and replays a drained block nothing" {
  let sample_rate = @meter.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(@meter.Tempo(120.0), sample_rate)
  let track = @transport.Track(
    @transport.Steps::over([Some(1), Some(2), Some(3), Some(4)], cycles=1),
    clock,
  )
  let frames = @meter.BlockFrames(48000)

  clock.start()
  guard clock.next_block(frames) is Some(b0) else { fail("expected b0") }
  assert_true(track.next_hit(b0) is Some({ offset: 0, payload: Some(1), .. }))
  // Leave step 2 (offset 24000) unread and open the next block.
  guard clock.next_block(frames) is Some(b1) else { fail("expected b1") }
  // Stale b0 yields nothing.
  assert_true(track.next_hit(b0) is None)
  // Reading b1 drops unread step 2 and starts with step 3 at offset 0.
  assert_true(track.next_hit(b1) is Some({ offset: 0, payload: Some(3), .. }))
  assert_true(
    track.next_hit(b1) is Some({ offset: 24000, payload: Some(4), .. }),
  )
  assert_true(track.next_hit(b1) is None)
  // Reading b1 again after its end replays nothing.
  assert_true(track.next_hit(b1) is None)
}

///|
test "resetting a running clock discards unread steps" {
  let sample_rate = @meter.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(@meter.Tempo(120.0), sample_rate)
  let track = @transport.Track(
    @transport.Steps::over([Some(1), Some(2), Some(3), Some(4)], cycles=1),
    clock,
  )
  let frames = @meter.BlockFrames(48000)

  clock.start()
  guard clock.next_block(frames) is Some(b0) else { fail("expected b0") }
  assert_true(track.next_hit(b0) is Some({ payload: Some(1), .. }))

  // Resetting the running clock directly invalidates the in-flight block
  // so stale onsets are not emitted and the next block restarts at step 1.
  clock.reset()
  assert_true(track.next_hit(b0) is None)
  guard clock.next_block(frames) is Some(b1) else { fail("expected b1") }
  assert_true(track.next_hit(b1) is Some({ offset: 0, payload: Some(1), .. }))
}

///|
test "a track read with the clock's block gets each step in its own block" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let steps = @transport.Steps(
    [
      for i in 0..<16 => Some(i)
    ],
    @transport.StepRate(steps=16),
  )
  let track = @transport.Track(steps, clock)
  // Stopped clock opens no block, so there is no Block value to read with.
  assert_true(clock.next_block(@meter.BlockFrames(6001)) is None)
  clock.start()
  let sizes = [6001, 100, 5900, 6000]
  let per_block : Array[Array[(Int32, Int32)]] = []
  let mut prev : @transport.Block? = None
  for size in sizes {
    guard clock.next_block(@meter.BlockFrames(size)) is Some(block) else {
      fail("expected opened block")
    }
    if prev is Some(old) {
      assert_true(track.next(old) is None)
    }
    let got : Array[(Int32, Int32)] = []
    while track.next(block) is Some(step) {
      got.push((step.index, step.offset))
    }
    // Re-reading the drained block replays nothing.
    assert_true(track.next(block) is None)
    per_block.push(got)
    prev = Some(block)
  }
  assert_eq(per_block, [[(0, 0), (1, 6000)], [], [(2, 5899)], [(3, 5999)]])
}

///|
test "two rates on one clock, stop opens no block, start replays identically" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let track_a = @transport.Track(
    @transport.Steps(
      [
        for i in 0..<16 => Some(i)
      ],
      @transport.StepRate(steps=16),
    ),
    clock,
  )
  let track_b = @transport.Track(
    @transport.Steps(
      [
        for i in 0..<12 => Some(i)
      ],
      @transport.StepRate(steps=12),
    ),
    clock,
  )
  let run_three = () => {
    let a_out : Array[Array[(Int32, Int32)]] = []
    let b_out : Array[Array[(Int32, Int32)]] = []
    let frames = @meter.BlockFrames(5000)
    for _ in 0..<3 {
      guard clock.next_block(frames) is Some(block) else {
        fail("expected block")
      }
      let a_blk = []
      while track_a.next(block) is Some(step) {
        a_blk.push((step.index, step.offset))
      }
      let b_blk = []
      while track_b.next(block) is Some(step) {
        b_blk.push((step.index, step.offset))
      }
      a_out.push(a_blk)
      b_out.push(b_blk)
    }
    (a_out, b_out)
  }
  let expected_a = [[(0, 0)], [(1, 1000)], [(2, 2000)]]
  let expected_b = [[(0, 0)], [(1, 3000)], []]

  clock.start()
  let (a1, b1) = run_three()
  assert_eq(a1, expected_a)
  assert_eq(b1, expected_b)

  clock.stop()
  assert_true(clock.next_block(@meter.BlockFrames(5000)) is None)

  clock.start()
  let (a2, b2) = run_three()
  assert_eq(a2, expected_a)
  assert_eq(b2, expected_b)
}

///|
test "non-integer step widths at 22050 Hz and 256-frame blocks on one clock" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(22050.0),
  )
  let track_a = @transport.Track(
    @transport.Steps(
      [
        for i in 0..<16 => Some(i)
      ],
      @transport.StepRate(steps=16),
    ),
    clock,
  )
  let track_b = @transport.Track(
    @transport.Steps(
      [
        for i in 0..<11 => Some(i)
      ],
      @transport.StepRate(steps=11),
    ),
    clock,
  )
  let frames = @meter.BlockFrames(256)
  let a_hits : Array[(Int32, Int32, Int32)] = []
  let b_hits : Array[(Int32, Int32, Int32)] = []
  clock.start()
  for blk in 0..<48 {
    guard clock.next_block(frames) is Some(block) else {
      fail("expected block")
    }
    while track_a.next(block) is Some(step) {
      if step.index >= 1 && step.index <= 4 {
        a_hits.push((step.index, blk, step.offset))
      }
    }
    while track_b.next(block) is Some(step) {
      if step.index >= 1 && step.index <= 3 {
        b_hits.push((step.index, blk, step.offset))
      }
    }
  }
  assert_eq(a_hits, [(1, 10, 197), (2, 21, 137), (3, 32, 77), (4, 43, 17)])
  assert_eq(b_hits, [(1, 15, 170), (2, 31, 83), (3, 46, 252)])
}

///|
test "tempo change 120 to 60 BPM at sample 6000 across two tracks" {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let track_a = @transport.Track(
    @transport.Steps(
      [
        for i in 0..<16 => Some(i)
      ],
      @transport.StepRate(steps=16),
    ),
    clock,
  )
  let track_b = @transport.Track(
    @transport.Steps(
      [
        for i in 0..<12 => Some(i)
      ],
      @transport.StepRate(steps=12),
    ),
    clock,
  )
  let frames = @meter.BlockFrames(6000)
  let a_events : Array[(Int32, Int32, Int32)] = []
  let b_events : Array[(Int32, Int32, Int32)] = []
  clock.start()
  for blk in 0..<5 {
    if blk == 1 {
      clock.set_tempo(@meter.Tempo(60.0))
    }
    guard clock.next_block(frames) is Some(block) else {
      fail("expected block")
    }
    while track_a.next(block) is Some(step) {
      a_events.push((blk, step.index, step.offset))
    }
    while track_b.next(block) is Some(step) {
      b_events.push((blk, step.index, step.offset))
    }
  }
  assert_eq(a_events, [(0, 0, 0), (1, 1, 0), (3, 2, 0)])
  assert_eq(b_events, [(0, 0, 0), (1, 1, 4000), (4, 2, 2000)])
}

///|
/// Reads one step of a 6001-frame block, then takes the next 6000 frames,
/// samples 6001 up to 12001.
fn unread_step_is_dropped(
  track : @transport.Track[Int32],
  next_block : (Int32) -> @transport.Block? raise,
) -> Unit raise {
  guard next_block(6001) is Some(b0) else { fail("expected b0") }
  assert_true(
    track.next(b0) is Some({ index: 0, offset: 0, payload: Some(0), }),
  )
  // Step 1 at offset 6000 is left unread.
  guard next_block(6000) is Some(b1) else { fail("expected b1") }
  assert_true(track.next(b0) is None)
  assert_true(track.next_hit(b0) is None)
  // The first step delivered is step 2, at sample 12000.
  assert_true(
    track.next(b1) is Some({ index: 2, offset: 5999, payload: Some(2), }),
  )
  // The old block neither delivers nor disturbs the one being read.
  assert_true(track.next(b0) is None)
  assert_true(track.next(b1) is None)
  assert_true(track.next(b0) is None)
}

///|
test "an unread step is dropped, on a shared track and on a sequencer" {
  let steps = @transport.Steps(
    [
      for i in 0..<16 => Some(i)
    ],
    @transport.StepRate(steps=16),
  )
  let tempo = @meter.Tempo(120.0)
  let sample_rate = @meter.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let track = @transport.Track(steps, clock)
  clock.start()
  unread_step_is_dropped(track, frames => {
    clock.next_block(@meter.BlockFrames(frames))
  })
  let sequencer = @transport.Sequencer(steps, tempo, sample_rate~)
  sequencer.start()
  unread_step_is_dropped(sequencer.track, frames => {
    sequencer.next_block(@meter.BlockFrames(frames))
  })
}

///|
/// A step is 6000 samples. The track reads samples 0 up to 5950 to their end,
/// so its cursor waits at step 1. Step 1 at sample 6000 then falls in 100
/// samples the track does not read. The next block starts at sample 6050: a
/// cursor kept from the first block would deliver step 1 there at offset 0;
/// a re-synced one delivers step 2, at 12000 - 6050 = 5950.
fn step_in_a_gap_is_dropped(
  gap : (@transport.Clock) -> Unit raise,
) -> Unit raise {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let track = @transport.Track(
    @transport.Steps(
      [
        for i in 0..<16 => Some(i)
      ],
      @transport.StepRate(steps=16),
    ),
    clock,
  )
  clock.start()
  guard clock.next_block(@meter.BlockFrames(5950)) is Some(b0) else {
    fail("expected b0")
  }
  assert_true(track.next(b0) is Some({ index: 0, offset: 0, .. }))
  assert_true(track.next(b0) is None)
  gap(clock)
  assert_eq(clock.sample(), 6050L)
  assert_true(track.next(b0) is None)
  guard clock.next_block(@meter.BlockFrames(6000)) is Some(b1) else {
    fail("expected b1")
  }
  assert_true(
    track.next(b1) is Some({ index: 2, offset: 5950, payload: Some(2), }),
  )
  assert_true(track.next(b1) is None)
}

///|
test "a step in skipped samples is dropped" {
  step_in_a_gap_is_dropped(clock => assert_eq(clock.advance(100U), Completed))
}

///|
test "a step in a block the track did not read is dropped" {
  step_in_a_gap_is_dropped(clock => {
    assert_true(clock.next_block(@meter.BlockFrames(100)) is Some(_))
  })
}

///|
test "advance ends the open block, and by zero samples changes nothing" {
  let playing = () => {
    let clock = @transport.Clock::at_start(
      @meter.Tempo(120.0),
      @meter.SampleRate(48000.0),
    )
    let track = @transport.Track(
      @transport.Steps(
        [
          for i in 0..<16 => Some(i)
        ],
        @transport.StepRate(steps=16),
      ),
      clock,
    )
    clock.start()
    (clock, track)
  }
  // The block holds steps 0, 1 and 2, at samples 0, 6000 and 12000.
  let (clock, track) = playing()
  guard clock.next_block(@meter.BlockFrames(12001)) is Some(b0) else {
    fail("expected b0")
  }
  assert_true(track.next(b0) is Some({ index: 0, offset: 0, .. }))
  assert_eq(clock.advance(100U), Completed)
  // Steps 1 and 2 are lost.
  assert_true(track.next(b0) is None)
  guard clock.next_block(@meter.BlockFrames(6000)) is Some(b1) else {
    fail("expected b1")
  }
  // The block begins at sample 12101, and step 3 is at 18000.
  assert_true(track.next(b1) is Some({ index: 3, offset: 5899, .. }))

  let (clock, track) = playing()
  guard clock.next_block(@meter.BlockFrames(12001)) is Some(b0) else {
    fail("expected b0")
  }
  assert_true(track.next(b0) is Some({ index: 0, offset: 0, .. }))
  assert_eq(clock.advance(0U), Completed)
  assert_true(track.next(b0) is Some({ index: 1, offset: 6000, .. }))
  assert_true(track.next(b0) is Some({ index: 2, offset: 12000, .. }))
  assert_true(track.next(b0) is None)
}

///|
/// A drum part owns the clock. Others get tracks on it, never the clock.
priv struct Drums {
  clock : @transport.Clock
  track : @transport.Track[String]
  heard : Array[(Int32, String)]
}

///|
fn Drums::new() -> Drums raise {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(22050.0),
  )
  let steps = @transport.Steps(
    [Some("kick"), None],
    @transport.StepRate(steps=16),
  )
  { clock, track: @transport.Track(steps, clock), heard: [], }
}

///|
fn Drums::start(self : Drums) -> Unit {
  self.clock.start()
}

///|
fn[T] Drums::track_beside(
  self : Drums,
  steps : @transport.Steps[T],
) -> @transport.Track[T] {
  @transport.Track(steps, self.clock)
}

///|
fn Drums::render(
  self : Drums,
  frames : @meter.BlockFrames,
) -> @transport.Block? {
  let block = self.clock.next_block(frames)
  if block is Some(block) {
    while self.track.next_hit(block)
          is Some({ offset, payload: Some(name), .. }) {
      self.heard.push((offset, name))
    }
  }
  block
}

///|
priv struct Bass {
  track : @transport.Track[Int32]
  heard : Array[(Int32, Int32)]
}

///|
fn Bass::render(self : Bass, block : @transport.Block) -> Unit {
  while self.track.next_hit(block) is Some({ offset, payload: Some(note), .. }) {
    self.heard.push((offset, note))
  }
}

///|
test "a drum part opens each block and a bass part reads with it" {
  let drums = Drums::new()
  let line = @transport.Steps(
    [Some(40), Some(43)],
    @transport.StepRate(steps=11),
  )
  let bass = Bass::{ track: drums.track_beside(line), heard: [], }
  let frames = @meter.BlockFrames(256)
  assert_true(drums.render(frames) is None)
  drums.start()
  for _ in 0..<48 {
    if drums.render(frames) is Some(block) {
      bass.render(block)
    }
  }
  // Drums: steps 0, 2 and 4 of 16. Bass: steps 0 to 3 of 11.
  assert_eq(drums.heard, [(0, "kick"), (137, "kick"), (17, "kick")])
  assert_eq(bass.heard, [(0, 40), (170, 43), (83, 40), (252, 43)])
}

///|
fn four_sixteenths() -> (@transport.Clock, @transport.Steps[Int32]) raise {
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let notes = @transport.Steps(
    [Some(0), Some(1), Some(2), Some(3)],
    @transport.StepRate(steps=16),
  )
  (clock, notes)
}

///|
test "a block kept across a stop and a start has no steps, and the new block starts from zero" {
  let (clock, notes) = four_sixteenths()
  let track = @transport.Track(notes, clock)
  let frames = @meter.BlockFrames(6001)
  clock.start()
  guard clock.next_block(frames) is Some(kept) else { fail("no block") }
  assert_true(track.next(kept) is Some({ index: 0, offset: 0, .. }))
  clock.stop()
  clock.start()
  assert_true(track.next(kept) is None)
  guard clock.next_block(frames) is Some(block) else { fail("no block") }
  assert_true(track.next(kept) is None)
  assert_true(track.next(block) is Some({ index: 0, offset: 0, .. }))
  assert_true(track.next(block) is Some({ index: 1, offset: 6000, .. }))
  assert_true(track.next(block) is None)
}

///|
test "a track made while a block is open reads that block" {
  let (clock, notes) = four_sixteenths()
  clock.start()
  guard clock.next_block(@meter.BlockFrames(6001)) is Some(block) else {
    fail("no block")
  }
  let track = @transport.Track(notes, clock)
  assert_true(track.next(block) is Some({ index: 0, offset: 0, .. }))
  assert_true(track.next(block) is Some({ index: 1, offset: 6000, .. }))
  assert_true(track.next(block) is None)
}

///|
test "a cue and a timing chosen after next_block, before the first read, play in that block" {
  let (clock, notes) = four_sixteenths()
  let track = @transport.Track(notes, clock)
  let fill = track.cue(
    @transport.Steps([Some(10), Some(11)], @transport.StepRate(steps=16)),
  )
  clock.start()
  guard clock.next_block(@meter.BlockFrames(12000)) is Some(block) else {
    fail("no block")
  }
  fill.play()
  // A quarter of a step is 1,500 samples.
  track.set_timing(@transport.Timing(delay=0.25))
  assert_true(
    track.next(block) is Some({ index: 0, offset: 1500, payload: Some(10), }),
  )
  assert_true(
    track.next(block) is Some({ index: 1, offset: 7500, payload: Some(11), }),
  )
  assert_true(track.next(block) is None)
}

///|
test "before the first read of a block the playhead has the new position in the old pattern" {
  let (clock, notes) = four_sixteenths()
  let track = @transport.Track(notes, clock)
  let frames = @meter.BlockFrames(6000)
  clock.start()
  guard clock.next_block(frames) is Some(first) else { fail("no block") }
  assert_true(track.next(first) is Some({ index: 0, .. }))
  assert_true(track.next(first) is None)
  assert_eq(track.playhead.index(), 1)
  // Four steps become three. The clock is at step 4 after the next four blocks.
  assert_eq(notes.set_loop_length(3), Accepted)
  for _ in 0..<3 {
    guard clock.next_block(frames) is Some(block) else { fail("no block") }
    while track.next(block) is Some(_) {

    }
  }
  assert_eq(track.playhead.index(), 1)
  assert_eq(notes.set_loop_length(4), Accepted)
  guard clock.next_block(frames) is Some(block) else { fail("no block") }
  // Step 5 of a loop of three is index 2; of a loop of four, index 1.
  assert_eq(track.playhead.index(), 2)
  assert_true(track.next(block) is Some({ index: 0, offset: 0, .. }))
  assert_eq(track.playhead.index(), 1)
}

///|
test "after a restart a block that begins where an earlier one ended starts from the clock" {
  // The first 6,000 samples after the restart are a block the track does not
  // read, or are skipped.
  for skipped in [false, true] {
    let (clock, notes) = four_sixteenths()
    let track = @transport.Track(notes, clock)
    let frames = @meter.BlockFrames(6000)
    clock.start()
    guard clock.next_block(frames) is Some(first) else { fail("no block") }
    assert_true(track.next(first) is Some({ index: 0, offset: 0, .. }))
    assert_true(track.next(first) is None)
    // Step 1 moves from sample 6,000 back to 3,600, step 2 to 9,600.
    track.set_timing(@transport.Timing(delay=-0.4))
    clock.stop()
    clock.start()
    if skipped {
      assert_eq(clock.advance(6000U), Completed)
    } else {
      assert_true(clock.next_block(frames) is Some(_))
    }
    // Samples 6,000 to 11,999, as the block after `first` would have been. Had
    // the track kept its place from before the restart, step 1 would play at
    // once. Its time is past: step 2 is the first, 3,600 into the block.
    guard clock.next_block(frames) is Some(block) else { fail("no block") }
    assert_true(track.next(block) is Some({ index: 2, offset: 3600, .. }))
    assert_true(track.next(block) is None)
  }
}
