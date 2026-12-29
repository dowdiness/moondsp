///|
test "a block past the clock's range is refused and moves nothing, until a restart" {
  @feat.small_check_error(
    (c : ExhaustionBlockCase) => {
      let step_count = c.step_count
      let block_len = c.block_len
      let hits = [ for i in 0..<step_count => Some(i + 1) ]
      let sequencer = Sequencer(
        Steps::over(hits[:], cycles=1),
        @meter.Tempo(1000.0),
        sample_rate=@meter.SampleRate(48000.0),
      )
      sequencer.start()
      for _ in 0..<268 {
        assert_true(sequencer.clock.advance(4294967295U) is Completed)
      }
      let before = (
        sequencer.clock.sample(),
        sequencer.clock.position().numerator,
        sequencer.track.distance_to_next_step,
      )
      let frames = @meter.BlockFrames(block_len)
      let mut exhausted = false
      for _ in 0..<100000 {
        let status = sequencer.begin_block(frames)
        if !(status is Ready) {
          assert_eq(status, BlockStatus::ClockExhausted)
          assert_true(sequencer.track.next_onset() is End)
          let after = (
            sequencer.clock.sample(),
            sequencer.clock.position().numerator,
            sequencer.track.distance_to_next_step,
          )
          assert_true(after.0 >= before.0)
          assert_eq(sequencer.begin_block(frames), BlockStatus::ClockExhausted)
          assert_true(sequencer.track.next_onset() is End)
          assert_true(
            (
              sequencer.clock.sample(),
              sequencer.clock.position().numerator,
              sequencer.track.distance_to_next_step,
            ) ==
            after,
          )
          sequencer.start()
          assert_true(sequencer.begin_block(frames) is Ready)
          assert_true(
            sequencer.track.next_onset() is Step(offset=0, payload=Some(1), ..),
          )
          exhausted = true
          break
        }
        while sequencer.track.next_onset() is Step(..) {

        }
      }
      assert_true(exhausted)
    },
    max_size=6,
  )
}

///|
test "prop: after a block is read to its end, the next step is less than one sample behind the next block" {
  @qc.quick_check_fn_error((values : (UInt32, UInt64, Array[(UInt32, UInt32)])) => {
    let (count, rests, blocks) = values
    let count = (count % 64U).reinterpret_as_int() + 1
    let steps = [
      for i in 0..<count => {
        if (rests >> i) % 2UL == 1UL {
          None
        } else {
          Some(i)
        }
      }
    ]
    let notes = Steps::over(steps[:], cycles=1)
    let sequencer = Sequencer(
      notes,
      @meter.Tempo(120.0),
      sample_rate=@meter.SampleRate(48000.0),
    )
    sequencer.start()
    for (frames, milli) in blocks {
      let rate = StepRate(
        steps=(milli % 128U).reinterpret_as_int() + 1,
        cycles=(frames % 7U).reinterpret_as_int() + 1,
      )
      notes.set_step_rate(rate)
      let previous_width = sequencer.clock.last_sample_ticks
      let behind = previous_width * rate.steps.to_int64()
      assert_true(
        sequencer.begin_block(
          @meter.BlockFrames((frames % 4096U).reinterpret_as_int() + 1),
        )
        is Ready,
      )
      assert_true(sequencer.track.distance_to_next_step > -behind)
      while sequencer.track.next_onset() is Step(..) {

      }
      sequencer.set_tempo(
        @meter.Tempo::from_valid_milli(
          (milli % 1000000U).reinterpret_as_int() + 1,
        ),
      )
    }
    true
  })
}

///|
test "a track reuses one view and releases its hit on drain or clock reset" {
  let clock = Clock::at_start(@meter.Tempo(120.0), @meter.SampleRate(48000.0))
  let notes = Steps([Some("kick"), Some("snare")], StepRate(steps=16))
  let track = Track(notes, clock)
  let frames = @meter.BlockFrames(6001)
  clock.start()
  assert_true(clock.begin_block(frames).is_completed())
  assert_true(track.begin_block().is_ready())
  guard track.borrow_next_step() is Some(first) else { fail("missing kick") }
  assert_eq(first.payload, Some("kick"))
  assert_eq(track.begin_block(), BlockUnread)
  assert_eq(first.payload, Some("kick"))
  guard track.borrow_next_step() is Some(second) else { fail("missing snare") }
  // Inspect the expired view here to verify that the track reused it.
  assert_eq(second.payload, Some("snare"))
  assert_eq(first.payload, second.payload)
  assert_eq(first.offset, 6000)
  assert_true(track.borrow_next_step() is None)
  assert_true(track.borrowed_step.payload is None)
  assert_eq(clock.begin_block(frames), Completed)
  assert_eq(track.begin_block(), Ready)
  assert_true(track.borrow_next_step() is Some(_))
  assert_eq(track.borrowed_step.payload, Some("kick"))
  clock.reset()
  assert_eq(track.begin_block(), Ready)
  assert_true(track.borrowed_step.payload is None)
  assert_true(track.borrow_next_step() is None)
}

///|
test "the final block stays exact at both rate limits and exhaustion leaves edits pending" {
  let frames = @meter.BlockFrames(65536)
  for
    rate in [
      StepRate(steps=65536),
      StepRate(steps=1, cycles=65536),
      StepRate(steps=255, cycles=257),
    ] {
    let clock = Clock::at_start(
      @meter.Tempo(1000.0),
      @meter.SampleRate(384000.0),
    )
    let notes = Steps::generate(StepLayout(loop_length=65535, step_rate=rate), index => {
      Some(index)
    })
    let track = Track(notes, clock)
    clock.start()
    // Place the exclusive end exactly on the horizon, including the
    // fractional sample left over from previous tempo changes.
    let width = clock.tempo.milli_bpm().to_int64()
    let start = clock.last_tick - clock.block_ticks(frames)
    clock.ticks = start
    clock.sample = start / width + 1L
    clock.last_sample_ticks = width
    assert_eq(clock.begin_block(frames), Completed)
    assert_eq(clock.tick(), clock.last_tick)
    assert_eq(track.begin_block(), Ready)
    let steps = BigInt::from_int64(rate.steps.to_int64())
    let period = BigInt::from_int64(
      clock.ticks_per_cycle() * rate.cycles.to_int64(),
    )
    let end = BigInt::from_int64(clock.last_tick) * steps
    assert_eq(
      track.playhead.index(),
      (end / period % 65535N).to_int64().to_int(),
    )
    assert_eq(
      track.playhead.phase(),
      @time.Rational((end % period).to_int64(), period.to_int64()),
    )
    let mut boundary = BigInt::from_int64(start - width) * steps / period + 1N
    let stride = BigInt::from_int64(width) * steps
    while boundary * period <= end - stride {
      let event = track.next_step()
      let distance = boundary * period - BigInt::from_int64(start) * steps
      let offset = if distance <= 0N {
        0N
      } else {
        (distance + stride - 1N) / stride
      }
      guard event is Step(index~, offset=sample, payload~) else {
        fail("missing boundary")
      }
      assert_eq(index, (boundary % 65535N).to_int64().to_int())
      assert_eq(payload, Some(index))
      assert_eq(sample, offset.to_int64().to_int())
      boundary += 1N
    }
    assert_true(track.next_step() is End)
    notes[0] = Some(123)
    assert_eq(notes.set_loop_length(7), Accepted)
    notes.set_step_rate(StepRate(steps=16))
    assert_eq(clock.begin_block(@meter.BlockFrames(1)), Exhausted)
    assert_eq(track.begin_block(), Ready)
    assert_eq(track.playhead.step_rate(), rate)
    assert_eq(track.playhead.length(), 65535)
    assert_eq(track.playhead.slots[0], Some(0))
    assert_true(track.next_step() is End)
    clock.start()
    assert_eq(clock.begin_block(@meter.BlockFrames(1)), Completed)
    assert_eq(track.begin_block(), Ready)
    assert_eq(track.playhead.length(), 7)
    assert_eq(track.playhead.step_rate(), StepRate(steps=16))
    assert_true(track.next_step() is Step(payload=Some(123), ..))
  }
}

///|
test "playhead index and phase do not overflow at max rate, max steps, and near clock exhaustion" {
  let steps : Array[Int32?] = Array::make(MAX_STEPS, None)
  let sequencer = Sequencer(
    Steps::over(steps[:], cycles=1),
    @meter.Tempo(1000.0),
    sample_rate=@meter.SampleRate(384000.0),
  )
  sequencer.start()
  for _ in 0..<200 {
    assert_true(sequencer.clock.advance(4294967295U) is Completed)
  }
  assert_true(sequencer.clock.ticks > 0L)
  let step = sequencer.track.playhead.index()
  let phase_rat = sequencer.track.playhead.phase()
  let num = phase_rat.numerator
  let den = phase_rat.denominator
  let phase = phase_rat.to_double()
  assert_true(step >= 0 && step < MAX_STEPS)
  assert_true(num >= 0L && num < den)
  assert_true(den >= 1L)
  assert_true(phase >= 0.0 && phase < 1.0)
}

///|
#derive(Debug)
priv struct ExhaustionBlockCase {
  step_count : Int32
  block_len : Int32
}

///|
impl @feat.Enumerable for ExhaustionBlockCase with fn enumerate() {
  let cases : Array[ExhaustionBlockCase] = []
  for step_count in [1, 2, 4] {
    for block_len in [32768, 65536] {
      cases.push(ExhaustionBlockCase::{ step_count, block_len, })
    }
  }
  @feat.finite(@list.List(cases))
}
