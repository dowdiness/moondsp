///|
test "a block past the clock's range is refused and moves nothing, until a restart" {
  let sequencer = Sequencer::Sequencer(
    Steps::Steps([Some(1)][:], cycles=1),
    Tempo::Tempo(1000.0),
    sample_rate=SampleRate::SampleRate(48000.0),
  )
  sequencer.start()
  for _ in 0..<268 {
    assert_true(sequencer.clock.advance(4294967295U) is Completed)
  }
  let before = (
    sequencer.clock.sample(),
    sequencer.clock.position().num,
    sequencer.cursor.next_step_distance,
  )
  let frames = BlockFrames::BlockFrames(65536)
  for _ in 0..<100000 {
    let status = sequencer.begin_block(frames)
    if !(status is Ready) {
      assert_eq(status, BlockStatus::ClockExhausted)
      assert_true(sequencer.next_onset().is_empty())
      let after = (
        sequencer.clock.sample(),
        sequencer.clock.position().num,
        sequencer.cursor.next_step_distance,
      )
      assert_true(after.0 >= before.0)
      assert_eq(sequencer.begin_block(frames), BlockStatus::ClockExhausted)
      assert_true(sequencer.next_onset().is_empty())
      assert_true(
        (
          sequencer.clock.sample(),
          sequencer.clock.position().num,
          sequencer.cursor.next_step_distance,
        ) ==
        after,
      )
      sequencer.start()
      assert_true(sequencer.begin_block(frames) is Ready)
      assert_eq(sequencer.next_onset(), { offset: 0, payload: Some(1), })
      return
    }
    while sequencer.next_onset().payload is Some(_) {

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
    let sequencer = Sequencer::Sequencer(
      Steps::Steps(steps[:], cycles=1),
      Tempo::Tempo(120.0),
      sample_rate=SampleRate::SampleRate(48000.0),
    )
    sequencer.start()
    for block in blocks {
      let (frames, milli) = block
      let behind = sequencer.cursor.sample_distance
      assert_true(
        sequencer.begin_block(
          BlockFrames::BlockFrames((frames % 4096U).reinterpret_as_int() + 1),
        )
        is Ready,
      )
      assert_true(sequencer.cursor.next_step_distance > -behind)
      while sequencer.next_onset().payload is Some(_) {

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
test "current_step and step_phase do not overflow at max rate, max steps, and near clock exhaustion" {
  let steps : Array[Int32?] = Array::make(MAX_STEPS, None)
  let sequencer = Sequencer::Sequencer(
    Steps::Steps(steps[:], cycles=1),
    Tempo::Tempo(1000.0),
    sample_rate=SampleRate::SampleRate(384000.0),
  )
  sequencer.start()
  for _ in 0..<200 {
    assert_true(sequencer.clock.advance(4294967295U) is Completed)
  }
  assert_true(sequencer.clock.ticks > 0L)
  let step = sequencer.current_step()
  let phase_rat = sequencer.step_phase()
  let num = phase_rat.num
  let den = phase_rat.den
  let phase = phase_rat.to_double()
  assert_true(step >= 0 && step < MAX_STEPS)
  assert_true(num >= 0L && num < den)
  assert_true(den >= 1L)
  assert_true(phase >= 0.0 && phase < 1.0)
}
