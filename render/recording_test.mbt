///|
test "two boundaries at the same sample still consume musical time" {
  // At 2 Hz and 1000 BPM ten cycles occupy just 4.8 frames.
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(2),
    block_size=1,
  )
  let silent = @player.VoicePatch::build(voices=1, b => b.constant(0.0))
  let sounds = @player.Sounds(drum=_ => silent, instrument=_ => silent, sampler=() =>
    silent)
  let p = @player.Player(ctx, sounds)
  let cue = p.compile("bpm(1000); silence()")
  cue.start()
  let whole = @render.capture(p, Cycles(10))
  cue.start()
  let parts = Array::makei(10, _ => @render.capture(p, Cycles(1)).frames())
  assert_eq(parts, [1, 0, 1, 0, 1, 0, 1, 0, 1, 0])
  assert_eq(parts.fold(init=0, (a, b) => a + b), whole.frames())
}
