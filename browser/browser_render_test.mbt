///|
fn browser_plays_offline_render(
  source : String,
  blocks : Int32,
) -> Double raise {
  let rate = @moondsp.SampleRate(48000.0)
  let store = try! @moondsp.SampleStore(
    max_entries=16,
    max_frames=FrameCount(72000),
    capacity=ScalarCount(86400),
  )
  @sounds.load_generated(store, rate)
  let player = @player.Player(
    @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store),
    @sounds.standard(),
  )
  assert_true(player.set_gain(0.3))
  let samples = @render.render(
    player.cue(
      @player.Score::from_mini(
        @mini.PlaybackInput::text(source).playable_within(player.query_window()),
      ),
    ),
    @render.Frames((blocks * 128).to_int64()),
  )
  assert_true(@browser.init_scheduler_graph(128))
  assert_true(@browser.set_scheduler_gain(0.3))
  @browser.clear_playback_input()
  let wire = @mini.PlaybackInput::text(source).encode_wire()
  for i in 0..<wire.length() {
    @browser.push_playback_char(wire[i].to_int())
  }
  assert_eq(@browser.player_restart_input(), 0)
  let mut energy = 0.0
  for block in 0..<blocks {
    assert_true(@browser.process_scheduler_block())
    for i in 0..<128 {
      let frame = block * 128 + i
      assert_eq(
        samples[frame * 2].to_double(),
        @browser.scheduler_left_sample(i),
      )
      assert_eq(
        samples[frame * 2 + 1].to_double(),
        @browser.scheduler_right_sample(i),
      )
      energy += samples[frame * 2].abs().to_double()
    }
  }
  energy
}

///|
test "offline renders with the standard sounds and bank samples are what the browser plays" {
  assert_true(@browser.init_sample_store(48000.0))
  assert_false(@browser.init_sample_store(48000.0))
  assert_true(
    browser_plays_offline_render(
      "stack(s(\"bd sd hh sd\"), note(\"60 [64 67]\").room(0.4))", 40,
    ) >
    0.0,
  )
  assert_true(
    browser_plays_offline_render(
      "stack(s(\"ping ~ burst ~\"), note(\"57 [64 69]\").s(\"ping\").pan(\"0 1\"))",
      400,
    ) >
    100.0,
  )
}
