///|
test "a block past the clock's range is refused and moves nothing, until a restart" {
  let sequencer = Sequencer::Sequencer(
    Steps::Steps([Some(1)][:]),
    Tempo::Tempo(1000.0),
    sample_rate=48000.0,
  )
  sequencer.start()
  for _ in 0..<2147 {
    assert_true(sequencer.clock.advance(4294967295U) is None)
  }
  sequencer.covered = sequencer.clock.ticks - 1L
  let before = (
    sequencer.clock.sample(),
    sequencer.clock.position_num(),
    sequencer.next_step_distance,
  )
  let frames = BlockFrames::BlockFrames(65536)
  for _ in 0..<100000 {
    if sequencer.begin_block(frames) is Some(error) {
      assert_eq(error, ClockExhausted)
      assert_eq(sequencer.next_onset(), None)
      let after = (
        sequencer.clock.sample(),
        sequencer.clock.position_num(),
        sequencer.next_step_distance,
      )
      assert_true(after.0 >= before.0)
      assert_eq(sequencer.begin_block(frames), Some(ClockExhausted))
      assert_eq(sequencer.next_onset(), None)
      assert_true(
        (
          sequencer.clock.sample(),
          sequencer.clock.position_num(),
          sequencer.next_step_distance,
        ) ==
        after,
      )
      sequencer.start()
      assert_true(sequencer.begin_block(frames) is None)
      assert_eq(sequencer.next_onset(), Some(1))
      assert_eq(sequencer.onset_offset(), 0)
      return
    }
    while sequencer.next_onset() is Some(_) {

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
      Steps::Steps(steps[:]),
      Tempo::Tempo(120.0),
      sample_rate=48000.0,
    )
    sequencer.start()
    for block in blocks {
      let (frames, milli) = block
      let behind = sequencer.sample_distance
      assert_true(
        sequencer.begin_block(
          BlockFrames::BlockFrames((frames % 4096U).reinterpret_as_int() + 1),
        )
        is None,
      )
      assert_true(sequencer.next_step_distance > -behind)
      while sequencer.next_onset() is Some(_) {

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
