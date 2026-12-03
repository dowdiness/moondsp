///|
test "an offline render with the standard sounds is what the browser plays" {
  let source = "stack(s(\"bd sd hh sd\"), note(\"60 [64 67]\").room(0.4))"
  let blocks = 40
  let player = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    @sounds.standard(),
  )
  player.set_gain(0.3)
  let samples = @render.render(
    player,
    player.compile(@mini.PlaybackInput::text(source)),
    @render.Frames((blocks * 128).to_int64()),
  )
  assert_true(@browser.init_scheduler_graph(48000.0, 128))
  @browser.set_scheduler_gain(0.3)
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
      assert_eq(samples[frame * 2], @browser.scheduler_left_sample(i))
      assert_eq(samples[frame * 2 + 1], @browser.scheduler_right_sample(i))
      energy += samples[frame * 2].abs()
    }
  }
  assert_true(energy > 0.0)
}

///|
test "an offline render of the generated bank samples is what the browser plays" {
  let source = "stack(s(\"ping ~ burst ~\"), note(\"57 [64 69]\").s(\"ping\").pan(\"0 1\"))"
  let blocks = 400
  let rate = @moondsp.SampleRate(48000.0)
  let store = @moondsp.SampleStore(entries=16, max_length=72000, capacity=86400)
  @sounds.load_bank(store, rate, [])
  let player = @player.Player(
    @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store),
    @sounds.standard(),
  )
  player.set_gain(0.3)
  let samples = @render.render(
    player,
    player.compile(@mini.PlaybackInput::text(source)),
    @render.Frames((blocks * 128).to_int64()),
  )
  assert_true(@browser.init_sample_store(48000.0) > 0)
  assert_true(@browser.init_scheduler_graph(48000.0, 128))
  @browser.set_scheduler_gain(0.3)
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
      assert_eq(samples[frame * 2], @browser.scheduler_left_sample(i))
      assert_eq(samples[frame * 2 + 1], @browser.scheduler_right_sample(i))
      energy += samples[frame * 2].abs()
    }
  }
  assert_true(energy > 100.0)
}
