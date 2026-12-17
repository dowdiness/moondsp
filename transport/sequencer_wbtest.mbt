///|
test "a block past the clock's range is refused and moves nothing, until a restart" {
  let sequencer = Sequencer(
    Steps::over([Some(1)], cycles=1),
    Tempo(1000.0),
    sample_rate=SampleRate(48000.0),
  )
  sequencer.start()
  for _ in 0..<268 {
    assert_true(sequencer.clock.advance(4294967295U) is Completed)
  }
  let before = (
    sequencer.clock.sample(),
    sequencer.clock.position().num,
    sequencer.track.distance_to_next_step,
  )
  let frames = BlockFrames(65536)
  for _ in 0..<100000 {
    let status = sequencer.begin_block(frames)
    if !(status is Ready) {
      assert_eq(status, BlockStatus::ClockExhausted)
      assert_true(sequencer.track.next_onset() is End)
      let after = (
        sequencer.clock.sample(),
        sequencer.clock.position().num,
        sequencer.track.distance_to_next_step,
      )
      assert_true(after.0 >= before.0)
      assert_eq(sequencer.begin_block(frames), BlockStatus::ClockExhausted)
      assert_true(sequencer.track.next_onset() is End)
      assert_true(
        (
          sequencer.clock.sample(),
          sequencer.clock.position().num,
          sequencer.track.distance_to_next_step,
        ) ==
        after,
      )
      sequencer.start()
      assert_true(sequencer.begin_block(frames) is Ready)
      assert_true(
        sequencer.track.next_onset() is Step(offset=0, payload=Some(1), ..),
      )
      return
    }
    while sequencer.track.next_onset() is Step(..) {

    }
  }
  fail("the clock never reached the end of its range")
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
      Tempo(120.0),
      sample_rate=SampleRate(48000.0),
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
          BlockFrames((frames % 4096U).reinterpret_as_int() + 1),
        )
        is Ready,
      )
      assert_true(sequencer.track.distance_to_next_step > -behind)
      while sequencer.track.next_onset() is Step(..) {

      }
      sequencer.set_tempo(
        Tempo::of_milli(
          (milli % 1000000U).to_uint64().reinterpret_as_int64() + 1L,
        ),
      )
    }
    true
  })
}

///|
test "a track reuses one view and releases its hit on drain or clock reset" {
  let clock = Clock::at_start(Tempo(120.0), SampleRate(48000.0))
  let notes = Steps([Some("kick"), Some("snare")], StepRate(steps=16))
  let track = Track(notes, clock)
  let frames = BlockFrames(6001)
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
test "playhead index and phase do not overflow at max rate, max steps, and near clock exhaustion" {
  let steps : Array[Int32?] = Array::make(MAX_STEPS, None)
  let sequencer = Sequencer(
    Steps::over(steps[:], cycles=1),
    Tempo(1000.0),
    sample_rate=SampleRate(384000.0),
  )
  sequencer.start()
  for _ in 0..<200 {
    assert_true(sequencer.clock.advance(4294967295U) is Completed)
  }
  assert_true(sequencer.clock.ticks > 0L)
  let step = sequencer.track.playhead.index()
  let phase_rat = sequencer.track.playhead.phase()
  let num = phase_rat.num
  let den = phase_rat.den
  let phase = phase_rat.to_double()
  assert_true(step >= 0 && step < MAX_STEPS)
  assert_true(num >= 0L && num < den)
  assert_true(den >= 1L)
  assert_true(phase >= 0.0 && phase < 1.0)
}
