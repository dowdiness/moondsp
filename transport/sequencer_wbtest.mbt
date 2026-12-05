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
    sequencer.clock.now(),
    sequencer.ahead,
  )
  let frames = BlockFrames::BlockFrames(65536)
  for _ in 0..<100000 {
    if sequencer.begin_block(frames) is Some(error) {
      assert_eq(error, TimeOutOfRange)
      assert_eq(sequencer.next_onset(), None)
      let after = (
        sequencer.clock.sample(),
        sequencer.clock.now(),
        sequencer.ahead,
      )
      assert_true(after.0 >= before.0)
      // A step due at a refused block's start does not play in it.
      sequencer.ahead = 0L
      let after = (after.0, after.1, 0L)
      assert_true(sequencer.begin_block(frames) is Some(TimeOutOfRange))
      assert_eq(sequencer.next_onset(), None)
      assert_true(
        (sequencer.clock.sample(), sequencer.clock.now(), sequencer.ahead) ==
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
test "a block whose onset distance would leave Int64 is refused and moves nothing" {
  let sequencer = Sequencer::Sequencer(
    [Some(1)],
    Tempo::Tempo(1000.0),
    sample_rate=48000.0,
  )
  sequencer.start()
  let frames = BlockFrames::BlockFrames(65536)
  assert_true(sequencer.begin_block(frames) is None)
  sequencer.ahead = -9223372036854775807L - 1L + sequencer.covered - 1L
  let before = (sequencer.clock.sample(), sequencer.ahead)
  assert_true(sequencer.begin_block(frames) is Some(TimeOutOfRange))
  assert_eq(sequencer.next_onset(), None)
  assert_true((sequencer.clock.sample(), sequencer.ahead) == before)
}
