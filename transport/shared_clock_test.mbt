///|
priv enum TransportOp {
  ChangeTempo(@transport.Tempo)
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
    let sample_rate = @transport.SampleRate(rate.to_double())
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
      let frames = @transport.BlockFrames(length)

      assert_true(shared_clock.begin_block(frames) is Completed)
      for t in 0..<track_count {
        assert_true(tracks[t].begin_block() is Ready)
        while tracks[t].next_onset() is Step(offset~, payload=Some(payload), ..) {
          assert_true(offset >= 0 && offset < length)
          track_traces[t].push((sample + offset.to_int64(), payload))
        }

        assert_true(sequencers[t].begin_block(frames) is Ready)
        while sequencers[t].track.next_onset()
              is Step(offset~, payload=Some(payload), ..) {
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
    let sample_rate = @transport.SampleRate(rate.to_double())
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
      let frames = @transport.BlockFrames(length)

      assert_true(shared_clock.begin_block(frames) is Completed)
      for t in 0..<track_count {
        assert_true(tracks[t].begin_block() is Ready)
        while tracks[t].next_step() is Step(index=step, offset~, payload~) {
          track_traces[t].push((sample + offset.to_int64(), step, payload))
        }

        assert_true(sequencers[t].begin_block(frames) is Ready)
        while sequencers[t].track.next_step()
              is Step(index=step, offset~, payload~) {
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
    let sample_rate = @transport.SampleRate(rate.to_double())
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
      let frames = @transport.BlockFrames(length)
      assert_true(clock.begin_block(frames) is Completed)
      for t in 0..<track_count {
        assert_true(tracks[t].begin_block() is Ready)
        while tracks[t].next_onset() is Step(offset~, payload=Some(step), ..) {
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
    let sample_rate = @transport.SampleRate(rate.to_double())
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
    for b in 0..<=before_blocks {
      let frames = @transport.BlockFrames(
        block_lengths[b % block_lengths.length()],
      )
      assert_true(clock.begin_block(frames) is Completed)
      for t in 0..<track_count {
        assert_true(tracks[t].begin_block() is Ready)
        if b < before_blocks {
          while tracks[t].next_onset() is Step(..) {

          }
        } else {
          // Leave some tracks partially read before stop/restart.
          for _ in 0..<(reads_raw % 4U).reinterpret_as_int() {
            ignore(tracks[t].next_onset())
          }
        }
      }
    }

    // One stop silences every track immediately, including partially read blocks.
    clock.stop()
    assert_false(clock.is_running())
    for t in 0..<track_count {
      assert_true(tracks[t].next_onset() is End)
      assert_true(tracks[t].next_step() is End)
    }
    assert_true(clock.begin_block(@transport.BlockFrames(128)) is Completed)
    for t in 0..<track_count {
      assert_true(tracks[t].begin_block() is Ready)
      assert_true(tracks[t].next_onset() is End)
    }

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
      let frames = @transport.BlockFrames(length)
      assert_true(clock.begin_block(frames) is Completed)
      for t in 0..<track_count {
        assert_true(tracks[t].begin_block() is Ready)
        while tracks[t].next_onset() is Step(offset~, payload=Some(payload), ..) {
          restarted_traces[t].push((sample + offset.to_int64(), payload))
        }
        assert_true(fresh_seqs[t].begin_block(frames) is Ready)
        while fresh_seqs[t].track.next_onset()
              is Step(offset~, payload=Some(payload), ..) {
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
  let sample_rate = @transport.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(@transport.Tempo(120.0), sample_rate)
  let steps_a = @transport.Steps::over([Some(1), None, Some(2), None], cycles=1)
  let steps_b = @transport.Steps::over(
    [Some(10), Some(20), Some(30), Some(40)],
    cycles=1,
  )
  let track_a = @transport.Track(steps_a, clock)
  let track_b = @transport.Track(steps_b, clock)
  let frames = @transport.BlockFrames(48000)

  clock.start()
  assert_true(clock.begin_block(frames) is Completed)
  assert_true(track_a.begin_block() is Ready)
  assert_true(track_a.next_onset() is Step(payload=Some(1), ..))
  // Change tempo mid-block before track_b even begins reading this block.
  clock.set_tempo(@transport.Tempo(240.0))
  while track_a.next_onset() is Step(..) {

  }
  assert_true(track_b.begin_block() is Ready)
  let b_offsets = []
  while track_b.next_onset() is Step(offset~, payload=Some(_), ..) {
    b_offsets.push(offset)
  }
  // At 120 BPM (not 240 BPM), 4 steps per 4-beat cycle = 1 beat = 24000 samples per step.
  assert_eq(b_offsets, [0, 24000])

  // Next block runs at 240 BPM for both tracks (12000 samples per step).
  assert_true(clock.begin_block(frames) is Completed)
  assert_true(track_a.begin_block() is Ready)
  assert_true(track_b.begin_block() is Ready)
  let a_next = []
  while track_a.next_onset() is Step(offset~, payload=Some(p), ..) {
    a_next.push((offset, p))
  }
  let b_next = []
  while track_b.next_onset() is Step(offset~, payload=Some(p), ..) {
    b_next.push((offset, p))
  }
  assert_eq(a_next, [(0, 2), (24000, 1)])
  assert_eq(b_next, [(0, 30), (12000, 40), (24000, 10), (36000, 20)])
}

///|
test "each instrument takes its edits when its track begins the shared block" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
  )
  let sixteenths = @transport.StepRate(steps=16)
  let triplets = @transport.StepRate(steps=12)
  let kick = @transport.Steps([Some("kick"), None], sixteenths)
  let hat = @transport.Steps([Some("closed"), None], sixteenths)
  let kick_track = @transport.Track(kick, clock)
  let hat_track = @transport.Track(hat, clock)
  clock.start()
  assert_eq(clock.begin_block(@transport.BlockFrames(16001)), Completed)
  assert_eq(kick_track.begin_block(), Ready)
  kick[0] = Some("accent")
  hat[0] = Some("open")
  for pattern in [kick, hat] {
    assert_eq(pattern.set_loop_length(1), Accepted)
    pattern.set_step_rate(triplets)
  }
  assert_eq(hat_track.begin_block(), Ready)
  for offset in [0, 12000] {
    guard kick_track.next_onset() is Step(offset=at, payload~, ..) else {
      fail("missing hit")
    }
    assert_eq(at, offset)
    assert_eq(payload, Some("kick"))
  }
  for offset in [0, 8000, 16000] {
    guard hat_track.next_onset() is Step(offset=at, payload~, ..) else {
      fail("missing hit")
    }
    assert_eq(at, offset)
    assert_eq(payload, Some("open"))
  }
  assert_true(kick_track.next_onset() is End)
  assert_true(hat_track.next_onset() is End)
  // At sample 24,000 both instruments play triplets together.
  assert_eq(clock.begin_block(@transport.BlockFrames(8000)), Completed)
  assert_eq(kick_track.begin_block(), Ready)
  assert_eq(hat_track.begin_block(), Ready)
  assert_true(
    kick_track.next_onset() is Step(offset=7999, payload=Some("accent"), ..),
  )
  assert_true(
    hat_track.next_onset() is Step(offset=7999, payload=Some("open"), ..),
  )
  assert_true(kick_track.next_onset() is End)
  assert_true(hat_track.next_onset() is End)
}

///|
test "a track must drain each block and can play it only once" {
  let sample_rate = @transport.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(@transport.Tempo(120.0), sample_rate)
  let track = @transport.Track(
    @transport.Steps::over([Some(1), Some(2), Some(3), Some(4)], cycles=1),
    clock,
  )
  let frames = @transport.BlockFrames(48000)

  clock.start()
  assert_true(clock.begin_block(frames) is Completed)
  assert_true(track.begin_block() is Ready)
  assert_true(track.next_onset() is Step(payload=Some(1), ..))
  // Still unread: calling begin_block again must refuse with BlockUnread.
  assert_eq(track.begin_block(), BlockUnread)
  assert_true(track.next_onset() is Step(payload=Some(2), ..))
  assert_true(track.next_onset() is End)

  // Calling begin_block again without advancing the clock produces nothing.
  assert_true(track.begin_block() is Ready)
  assert_true(track.next_onset() is End)
}

///|
test "resetting a running clock discards unread steps" {
  let sample_rate = @transport.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(@transport.Tempo(120.0), sample_rate)
  let track = @transport.Track(
    @transport.Steps::over([Some(1), Some(2), Some(3), Some(4)], cycles=1),
    clock,
  )
  let frames = @transport.BlockFrames(48000)

  clock.start()
  assert_true(clock.begin_block(frames) is Completed)
  assert_true(track.begin_block() is Ready)
  assert_true(track.next_onset() is Step(payload=Some(1), ..))

  // Resetting the running clock directly must invalidate the in-flight block
  // so stale onsets are not emitted and the next block is not refused.
  clock.reset()
  assert_true(track.next_onset() is End)
  assert_true(clock.begin_block(frames) is Completed)
  assert_true(track.begin_block() is Ready)
  assert_true(track.next_onset() is Step(offset=0, payload=Some(1), ..))
}
