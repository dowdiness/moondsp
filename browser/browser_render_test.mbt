///|
#cfg(target="native")
fn connect_test_memory(words : FixedArray[Int32]) -> Unit {
  @playback_host.connect_scores(words)
}

///|
#cfg(not(target="native"))
fn connect_test_memory(words : FixedArray[Int32]) -> Unit {
  @playback_host.connect_scores(i => words[i])
}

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
    player.compile(@mini.PlaybackInput::text(source)),
    @render.Frames((blocks * 128).to_int64()),
  )
  assert_true(@browser.init_scheduler_graph(128))
  assert_true(@browser.set_scheduler_gain(0.3))
  let memory = @build.arena_words(@build.HEADER_WORDS + @build.SLOT_WORDS)
  let words = @build.view_words(memory)
  connect_test_memory(words)
  let keys = FixedArray::makei(@browser.pools(), i => {
    let mask = @browser.key_mask(i)
    let controls = [
      for j, key in @control.Control::all() if (mask & (1U << j)) != 0U => key
    ]
    FixedArray::from_array(controls[:])
  })
  let window = @scheduler.max_query_window_for(
    sample_rate=@transport.SampleRate(48000.0),
    frames=@transport.BlockFrames(128),
  )
  let (compiled, _) = @mini.compile_for(@mini.PlaybackInput::text(source), {
    hz: 48000,
    window,
    keys,
  })
  let (program, _) = @compiled.unpack(compiled)
  words[@build.SIZE] = @build.copy_image(memory, 1, program)
  words[@build.PREFIX] = @read.executable_words(program)
  assert_true(@browser.decide(1, false, true) is Accepted)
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
