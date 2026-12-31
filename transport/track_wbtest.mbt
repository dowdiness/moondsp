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
