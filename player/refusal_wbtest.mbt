///|
test "rejected proposal preserves running player and clock" {
  let p = test_player(block_size=128)
  let playing = p.compile(@mini.compile("bpm(120); note(\"60\")"))
  playing.start()
  assert_true(p.process() is None)
  let pos = p.sample_position()
  let input = @mini.PlaybackInput::text(
    "bpm(1000); song(section(\"a\",1/256,note(\"60\")),part(\"p\",\"a\")).repeat()",
  )
  let proposal = @local.compile(
      p.scheduler,
      input.to_song(),
      sounds=sounds_pool_specs(p.sounds),
    ).0
  let refused = try {
    ignore(proposal.at(@meter.Tempo(1000.0), effects=@scheduler.no_effects))
    false
  } catch {
    @scheduler.FitError::RepeatShorterThanBlock => true
    e => raise e
  }
  assert_true(refused)
  assert_eq(p.sample_position(), pos)
  assert_eq(p.bpm(), 120.0)
  assert_true(p.process() is None)
  assert_eq(p.sample_position(), pos + 128.0)
}

///|
test "a change of layout explains why replacement needs a restart" {
  let p = test_player(block_size=128)
  p
  .compile(
    @mini.compile("song(section(\"a\",1,note(\"60\")),part(\"1\",\"a\"))"),
  )
  .start()
  assert_eq(p.process(), None)
  let longer = p.compile(
    @mini.compile("song(section(\"a\",2,note(\"60\")),part(\"1\",\"a\"))"),
  )
  try longer.replace() catch {
    RestartRequired as error =>
      assert_eq("\{error}", "song layout changed; restart required")
    error => raise error
  } noraise {
    _ => fail("layout change accepted during playback")
  }
  assert_true(p.state() is Playing)
  assert_eq(p.sample_position(), 128.0)
  assert_eq(p.process(), None)
  assert_eq(p.sample_position(), 256.0)
}
