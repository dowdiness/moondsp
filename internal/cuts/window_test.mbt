///|
test "the final score and tail blocks can each be shorter than a block" {
  let window = @cuts.Window(frames=267, onsets_until=134)
  assert_eq(window.tail_frames(), 133)
  assert_eq(window.next(0, 128), Render(128))
  assert_eq(window.next(128, 128), Render(6))
  assert_eq(window.next(134, 128), BeginTail(128))
  assert_eq(window.next(262, 128), Render(5))
  assert_eq(window.next(267, 128), Done)
  assert_eq(@cuts.Window(frames=0).next(0, 128), Done)
  assert_eq(@cuts.Window(frames=7, onsets_until=0).next(0, 128), BeginTail(7))
  assert_eq(@cuts.Window(frames=128).next(128, 128), Done)
  assert_eq(@cuts.Window(frames=@cuts.MAX_FRAMES).tail_frames(), 0)
}

///|
test "validate both frame limits before narrowing to stereo array indices" {
  for
    (onsets_until, frames) in [
      (-1L, 0L),
      (1L, 0L),
      (0L, @cuts.MAX_FRAMES + 1L),
      (0L, 4294967296L),
    ] {
    try @cuts.Window(frames~, onsets_until~) catch {
      @cuts.WindowError::TooLong => ()
      e => raise e
    } noraise {
      _ => fail("invalid recording limits")
    }
  }
}
