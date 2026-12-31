///|
test "the final score and tail blocks can each be shorter than a block" {
  let window = Window(frames=267, onsets_until=134)
  assert_eq(window.tail_frames(), 133)
  assert_true(window.next(0, 128) is Render(128))
  assert_true(window.next(128, 128) is Render(6))
  assert_true(window.next(134, 128) is BeginTail(128))
  assert_true(window.next(262, 128) is Render(5))
  assert_true(window.next(267, 128) is Done)
  assert_true(Window(frames=0).next(0, 128) is Done)
  assert_true(Window(frames=7, onsets_until=0).next(0, 128) is BeginTail(7))
  assert_true(Window(frames=128).next(128, 128) is Done)
  assert_eq(Window(frames=MAX_FRAMES).tail_frames(), 0)
}

///|
test "validate both frame limits before narrowing to stereo array indices" {
  for
    (onsets_until, frames) in [
      (-1L, 0L),
      (1L, 0L),
      (0L, MAX_FRAMES + 1L),
      (0L, 4294967296L),
    ] {
    try Window(frames~, onsets_until~) catch {
      InvalidWindow => ()
    } noraise {
      _ => fail("invalid recording limits")
    }
  }
}
