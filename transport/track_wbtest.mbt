///|
test "edit revisions can wrap while a track is playing a three-step pattern" {
  let notes = Steps::over([Some(1), Some(2), Some(3)], cycles=1)
  notes.revision = 0xFFFFFFFFFFFFFFFFUL
  let player = Sequencer(
    notes,
    @meter.Tempo(120.0),
    sample_rate=@meter.SampleRate(100.0),
  )
  notes[2] = Some(30)
  notes[0] = Some(10)
  assert_eq(notes.revision, 1UL)
  player.start()
  guard player.next_block(@meter.BlockFrames(200)) is Some(block) else {
    fail("expected block")
  }
  for value in [10, 2, 30] {
    guard player.track.next(block) is Some({ payload: Some(actual), .. }) else {
      fail("missing hit")
    }
    assert_eq(actual, value)
  }
  assert_true(player.track.next(block) is None)
}

///|
test "a track opens a block whose name repeats after 2^32 blocks" {
  let clock = Clock::at_start(@meter.Tempo(120.0), @meter.SampleRate(48000.0))
  let notes = Steps([Some(1), Some(2), Some(3), Some(4)], StepRate(steps=16))
  let track = Track(notes, clock)
  let frames = @meter.BlockFrames(6000)
  clock.start()
  // Each block of 6,000 samples holds one sixteenth, at offset 0.
  guard clock.next_block(frames) is Some(first) else { fail("no block") }
  assert_true(track.next(first) is Some({ index: 0, offset: 0, .. }))
  assert_true(track.next(first) is None)
  // The track sleeps through 2^32 - 1 blocks. The next one has the name of
  // the block it read last.
  clock.blocks += 0xFFFFFFFFUL
  guard clock.next_block(frames) is Some(again) else { fail("no block") }
  assert_eq(again, first)
  assert_true(track.next(again) is Some({ index: 1, offset: 0, .. }))
  assert_true(track.next(again) is None)
}
