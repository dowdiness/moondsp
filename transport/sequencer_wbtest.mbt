///|
test "a block past the clock's range is refused and moves nothing" {
  let sequencer = Sequencer::Sequencer(
    [Some(1)],
    Tempo::Tempo(1000.0),
    sample_rate=48000.0,
  )
  sequencer.start()
  for _ in 0..<2147 {
    assert_true(sequencer.clock.advance(4294967295U) is None)
  }
  let before = (
    sequencer.clock.sample(),
    sequencer.clock.position_num(),
    sequencer.next_step_distance,
  )
  let frames = BlockFrames::BlockFrames(65536)
  for _ in 0..<100000 {
    if sequencer.begin_block(frames) is Some(error) {
      assert_eq(error, Time(TimeOutOfRange))
      assert_eq(sequencer.next_onset(), None)
      let after = (
        sequencer.clock.sample(),
        sequencer.clock.position_num(),
        sequencer.next_step_distance,
      )
      assert_true(after.0 >= before.0)
      // A step due at a refused block's start does not play in it.
      sequencer.next_step_distance = 0L
      let after = (after.0, after.1, 0L)
      assert_eq(sequencer.begin_block(frames), Some(Time(TimeOutOfRange)))
      assert_eq(sequencer.next_onset(), None)
      assert_true(
        (
          sequencer.clock.sample(),
          sequencer.clock.position_num(),
          sequencer.next_step_distance,
        ) ==
        after,
      )
      return
    }
    while sequencer.next_onset() is Some(_) {

    }
  }
  fail("the clock never reached the end of its range")
}

///|
test "prop: a block is refused exactly when the next step's distance would leave Int64" {
  @qc.quick_check_fn_error((values : (UInt32, UInt64, Bool)) => {
    let (frames, margin, inside) = values
    let sequencer = Sequencer::Sequencer(
      [Some(1)],
      Tempo::Tempo(1000.0),
      sample_rate=48000.0,
    )
    sequencer.start()
    let frames = BlockFrames::BlockFrames(
      (frames % 65536U).reinterpret_as_int() + 1,
    )
    assert_true(sequencer.begin_block(frames) is None)
    while sequencer.next_onset() is Some(_) {

    }
    let margin = (margin % sequencer.block_distance.reinterpret_as_uint64()).reinterpret_as_int64()
    let lowest = -MAX_TIME - 1L + sequencer.block_distance
    sequencer.next_step_distance = if inside {
      lowest + margin
    } else {
      lowest - 1L - margin
    }
    let before = (sequencer.clock.sample(), sequencer.next_step_distance)
    match sequencer.begin_block(frames) {
      None => assert_true(inside)
      Some(error) => {
        assert_eq(error, Time(TimeOutOfRange))
        assert_true(!inside)
        assert_eq(sequencer.next_onset(), None)
        assert_true(
          (sequencer.clock.sample(), sequencer.next_step_distance) == before,
        )
      }
    }
    true
  })
}
