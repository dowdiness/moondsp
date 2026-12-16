///|
test "rejected proposal preserves running player and clock" {
  let p = test_player(block_size=128)
  let playing = p.compile(@mini.PlaybackInput::text("bpm(120); note(\"60\")"))
  let perf = playing.start()
  assert_true(perf.process() is None)
  let pos = p.sample_position()
  let input = @mini.PlaybackInput::text(
    "bpm(1000); song(section(\"a\",1/256,note(\"60\")),part(\"p\",\"a\")).repeat()",
  )
  let proposal = @local.compile(p.scheduler, input).0
  let refused = try {
    ignore(proposal.at(@transport.Tempo(1000.0)))
    false
  } catch {
    @scheduler.FitError::RepeatShorterThanBlock => true
    e => raise e
  }
  assert_true(refused)
  assert_eq(p.sample_position(), pos)
  assert_eq(p.bpm(), 120.0)
  assert_true(perf.process() is None)
  assert_eq(p.sample_position(), pos + 128.0)
}
