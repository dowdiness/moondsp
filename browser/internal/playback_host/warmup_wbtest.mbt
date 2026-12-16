///|
#cfg(target="wasm-gc")
test "warmup renders exactly the first stereo block of the default note" {
  let reference = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    test_sounds,
  )
  ignore(reference.compile(@mini.PlaybackInput::text("note(\"60\")")).start())
  assert_true(reference.process() is None)
  let actual = play_warmup_note(test_sounds)
  assert_eq(actual.sample_position(), 128.0)
  let expected = reference.output()
  let output = actual.output()
  let mut audible = false
  for i in 0..<128 {
    assert_eq(output.left()[i], expected.left()[i])
    assert_eq(output.right()[i], expected.right()[i])
    audible = audible || output.left()[i].abs() > 0.001
  }
  assert_true(audible)
}
