///|
/// One stretch of playback between edits. Times are tracked by the test,
/// independently of the production clock and track.
priv struct PlaybackSpan {
  start : Int64
  frames : Int32
  previous_width : Int64
  sample_width : Int64
  ticks_per_cycle : Int64
}

///|
fn PlaybackSpan::end_tick(self : PlaybackSpan) -> Int64 {
  self.start + self.frames.to_int64() * self.sample_width
}

///|
priv struct ExpectedBlock {
  steps : Array[(Int64, Int32, Int32?)]
  current_step : Int32
  phase : @time.Rational
}

///|
/// Use absolute boundary numbers and unbounded products. The first boundary
/// falls strictly after the last sample of the previous block. Ceil to the
/// first sample at or after each subsequent boundary.
fn PlaybackSpan::expected_block(
  self : PlaybackSpan,
  pattern : ArrayView[Int32?],
  rate : @transport.StepRate,
) -> ExpectedBlock {
  let steps = BigInt::from_int64(rate.steps.to_int64())
  let period = BigInt::from_int64(self.ticks_per_cycle * rate.cycles.to_int64())
  let length = BigInt::from_int64(pattern.length().to_int64())
  let start = BigInt::from_int64(self.start) * steps
  let stride = BigInt::from_int64(self.sample_width) * steps
  let end = BigInt::from_int64(self.end_tick()) * steps
  let first = if self.start == 0L {
    0N
  } else {
    BigInt::from_int64(self.start - self.previous_width) * steps / period + 1N
  }
  let last = (end - stride) / period
  let trace = []
  let mut boundary = first
  while boundary <= last {
    let distance = boundary * period - start
    let offset = if distance <= 0N {
      0L
    } else {
      ((distance + stride - 1N) / stride).to_int64()
    }
    let index = (boundary % length).to_int64().to_int()
    trace.push((offset, index, pattern[index]))
    boundary += 1N
  }
  {
    steps: trace,
    current_step: (end / period % length).to_int64().to_int(),
    phase: @time.Rational((end % period).to_int64(), period.to_int64()),
  }
}

///|
fn ExpectedBlock::check_track(
  self : ExpectedBlock,
  track : @transport.Track[Int32],
) -> Unit raise {
  assert_eq(track.begin_block(), Ready)
  assert_eq(track.playhead.index(), self.current_step)
  assert_eq(track.playhead.phase(), self.phase)
  let actual = []
  while track.borrow_next_step() is Some(step) {
    actual.push((step.offset.to_int64(), step.index, step.payload))
  }
  assert_eq(actual, self.steps)
}

///|
fn ExpectedBlock::check_partitions(
  self : ExpectedBlock,
  player : @transport.Sequencer[Int32],
  frames : Int32,
  partition : Array[Int32],
  hits_only~ : Bool,
) -> Unit raise {
  if hits_only {
    let hits = [
      for (offset, _, payload) in self.steps if payload is Some(value) => {
        (offset, value)
      }
    ]
    assert_eq(played(player, partition, frames.to_int64()), hits)
  } else {
    assert_eq(stepped(player, partition, frames.to_int64()), self.steps)
  }
  assert_eq(player.track.playhead.index(), self.current_step)
  assert_eq(player.track.playhead.phase(), self.phase)
}

///|
/// Two players share these steps. Only the reference model has its own copy.
priv struct TestLoop {
  pattern : Array[Int32?]
  notes : @transport.Steps[Int32]
}

///|
fn TestLoop::new(pattern : Array[Int32?]) -> TestLoop raise {
  let rate = @transport.StepRate(steps=16)
  { pattern, notes: @transport.Steps(pattern[:], rate), }
}

///|
fn TestLoop::edit(
  self : TestLoop,
  length : Int32,
  rate : @transport.StepRate,
  step : Int32,
  hit : Int32?,
) -> Unit raise {
  self.pattern[step] = hit
  assert_eq(self.notes.set_loop_length(length), Accepted)
  self.notes.set_step_rate(rate)
  self.notes[step] = hit
}

///|
test "prop: independent loops match absolute musical time through edits and different block partitions" {
  @qc.quick_check_fn_error((
    values : (UInt32, UInt32, UInt64, Array[(UInt32, UInt32, UInt32)]),
  ) => {
    let (device, size, rests, edits) = values
    let hz = 8000 + (device % 40001U).reinterpret_as_int()
    let sample_rate = @transport.SampleRate(hz.to_double())
    let tempo = @transport.Tempo(120.0)
    let clock = @transport.Clock::at_start(tempo, sample_rate)
    let track_count = 2 + (device % 4U).reinterpret_as_int()
    let patterns = make_track_patterns(2 * track_count, size, rests)
    let loops = [ for pattern in patterns => TestLoop::new(pattern) ]
    let groove = loops[:track_count]
    let fill = loops[track_count:]
    let tracks = [
      for rhythm in groove => @transport.Track(rhythm.notes, clock)
    ]
    let solo = [
      for rhythm in groove => {
        @transport.Sequencer(rhythm.notes, tempo, sample_rate~)
      }
    ]
    let fills = [
      for i, rhythm in fill => {
        (tracks[i].cue(rhythm.notes), solo[i].track.cue(rhythm.notes))
      }
    ]
    let phrases = [
      (0U, 120000U, 4095U),
      (15U, 900000U, 4096U),
      (7U, 250000U, 1791U),
      (31U, 500000U, 863U),
      (13U, 123456U, 8000U),
      (26U, 230000U, 11999U),
      ..edits[:edits.length().min(12)],
    ]
    let mut tick = 0L
    let mut previous_width = 1L
    for phrase, edit in phrases {
      let (choice, speed, duration) = edit
      if phrase == 4 {
        clock.stop()
        for player in solo {
          player.stop()
        }
        assert_true(clock.begin_block(@transport.BlockFrames(1)) is Completed)
        for track in tracks {
          assert_eq(track.begin_block(), Ready)
          assert_true(track.borrow_next_step() is None)
        }
      }
      if phrase == 0 || phrase == 2 || phrase == 4 {
        if phrase == 2 {
          clock.reset()
        } else {
          clock.start()
        }
        for player in solo {
          player.start()
        }
        tick = 0L
        previous_width = 1L
      }
      let frames = 1 + (duration % 12000U).reinterpret_as_int()
      let milli = 1 + (speed % 1000000U).reinterpret_as_int()
      let span = PlaybackSpan::{
        start: tick,
        frames,
        previous_width,
        sample_width: milli.to_int64(),
        ticks_per_cycle: hz.to_int64() * 240000L,
      }
      let new_tempo = millibeats(milli)
      clock.set_tempo(new_tempo)
      assert_true(
        clock.begin_block(@transport.BlockFrames(frames)) is Completed,
      )
      // Alternate three phrases of the groove with three of the fill.
      let section = if phrase / 3 % 2 == 0 { groove } else { fill }
      for i, track in tracks {
        let player = solo[i]
        player.set_tempo(new_tempo)
        let rhythm = section[i]
        match phrase % 6 {
          0 => {
            track.main.play()
            player.track.main.play()
          }
          3 => {
            let (shared_fill, solo_fill) = fills[i]
            shared_fill.play()
            solo_fill.play()
          }
          _ => ()
        }
        let variant = (choice % 4096U).reinterpret_as_int() + i * 37
        let length = 1 + variant % rhythm.pattern.length()
        let rate = @transport.StepRate(
          steps=1 + variant % 64,
          cycles=1 + variant / 8 % 5,
        )
        let hit = if variant % 3 == 0 { None } else { Some(1000 + phrase) }
        rhythm.edit(length, rate, frames % length, hit)
        let expected = span.expected_block(rhythm.pattern[:length], rate)
        expected.check_track(track)
        let position = track.playhead
        assert_eq(position.length(), length)
        assert_eq(position.step_rate(), rate)
        assert_eq(position.payload(), rhythm.pattern[expected.current_step])
        expected.check_partitions(
          player,
          frames,
          [1 + variant % 256, 503, 63],
          hits_only=phrase % 2 == 1,
        )
      }
      tick = span.end_tick()
      previous_width = span.sample_width
    }
    true
  })
}
