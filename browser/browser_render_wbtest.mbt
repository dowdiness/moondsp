///|

///|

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
  @presets.load_generated(store, rate)
  let player = @player.Player(
    @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store),
    @presets.standard(),
  )
  assert_true(player.set_gain(0.3))
  player.compile(@mini.compile(source)).start()
  let samples = @render.capture(
      player,
      @render.Frames((blocks * 128).to_int64()),
    ).samples
  assert_true(player_init(128))
  assert_true(player_set_gain(0.3))
  assert_eq(submit_for_test(source), Accepted)
  let mut energy = 0.0
  for block in 0..<blocks {
    assert_true(player_process())
    for i in 0..<128 {
      let frame = block * 128 + i
      assert_eq(samples[frame * 2].to_double(), player_left_sample(i))
      assert_eq(samples[frame * 2 + 1].to_double(), player_right_sample(i))
      energy += samples[frame * 2].abs().to_double()
    }
  }
  energy
}

///|
test "offline renders with the standard sounds and bank samples are what the browser plays" {
  playback_host.state = NoStore
  assert_true(sample_store_init(48000.0))
  assert_false(sample_store_init(48000.0))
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
