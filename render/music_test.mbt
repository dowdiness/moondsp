///|
test "rendering a separate cut leaves the live performance sample-exact" {
  let live = player()
  let control = player()
  for p in [live, control] {
    p.compile("note(\"C4\").room(0.6)").start()
    for _ in 0..<5 {
      assert_eq(p.process(), None)
    }
    p.compile("note(\"D4\")").replace()
  }
  let before = live.sample_position()
  let audio = @render.mini(
    "note(\"C4 E4 G4\")",
    sample_rate=44100,
    length=Frames(257L),
  )
  assert_eq(audio.sample_rate(), 44100)
  assert_eq(audio.frames(), 257)
  assert_true(audio.samples().any(s => s != 0.0))
  assert_eq(live.sample_position(), before)
  assert_true(live.state() is Playing)
  assert_eq(live.process(), None)
  assert_eq(control.process(), None)
  assert_eq(live.output().left(), control.output().left())
  assert_eq(live.output().right(), control.output().right())
}

///|
test "a missing sample leaves the offline block and its pending edit available to retry" {
  let rate = @moondsp.SampleRate(48000)
  let store = @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(240000),
    capacity=ScalarCount(480000),
  )
  let ctx = @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store)
  let p = @sounds.standard().offline_renderer(ctx)
  let reference = @sounds.standard().offline_renderer(ctx)
  let block = ctx.make_stereo_buffer()
  let expected = ctx.make_stereo_buffer()
  let current = @mini.parse("note(\"C4\").pan(saw)")
  // The missing waveform is due at frame 192, after the next update at 128.
  let changed = @score.note(61).fast(500) + @score.sample("ping").fast(500)
  for renderer in [p, reference] {
    renderer.play(current)
    assert_true(renderer.render(output=block.mut_view(end=80)) is Completed)
    renderer.queue(changed)
  }
  let voices = p.active_note_count()
  assert_true(voices > 0)
  try p.render(output=block.mut_view()) catch {
    Sample(Missing(sample)) => assert_eq(sample.name(), "ping")
    e => raise e
  } noraise {
    _ => fail("the block needs a waveform")
  }
  assert_eq(p.sample_counter(), 80L)
  assert_eq(p.active_note_count(), voices)
  assert_true(block.view().left().all(v => v == 0.0))
  assert_true(block.view().right().all(v => v == 0.0))
  @sounds.load_generated(store, rate)
  for _ in 0..<4 {
    assert_true(reference.render(output=expected.mut_view()) is Completed)
    assert_true(p.render(output=block.mut_view()) is Completed)
    assert_eq(block.view().left(), expected.view().left())
    assert_eq(block.view().right(), expected.view().right())
  }
}

///|
test "a skipped gate never requests a sample and hold can still play it" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000),
    block_size=128,
  )
  let renderer = @sounds.standard().offline_renderer(ctx)
  let block = ctx.make_stereo_buffer()
  renderer.play(@mini.parse("s(\"bd\") + s(\"ping\").gate(0)"))
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_true(block.view().left().any(x => x != 0.0))
  renderer.play(@mini.parse("s(\"ping\").gate(0).hold(0.5)"))
  try renderer.render(output=block.mut_view()) catch {
    Sample(Missing(sample)) => assert_eq(sample.name(), "ping")
    e => raise e
  } noraise {
    _ => fail("an explicit hold still plays the sample")
  }
}

///|
test "a carried sample is checked in its dispatch block and survives a retry" {
  let rate = @moondsp.SampleRate(48000)
  let store = @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(240000),
    capacity=ScalarCount(480000),
  )
  let ctx = @moondsp.DspContext(sample_rate=rate, block_size=128, samples=store)
  let renderer = @sounds.standard().offline_renderer(ctx)
  let block = ctx.make_stereo_buffer()
  // The first attack is at frame 48000 / 376, rounded up to 128.
  renderer.play(
    @score.sequence([@score.rest(), @score.sample("ping")]).fast(376),
  )
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_true(block.view().left().all(s => s == 0))
  renderer.set_tempo(@transport.Tempo(60))
  renderer.queue(@score.rest())
  try renderer.render(output=block.mut_view()) catch {
    Sample(Missing(sample)) => assert_eq(sample.name(), "ping")
    error => raise error
  } noraise {
    _ => fail("the earlier attack must still be dispatched")
  }
  assert_eq(renderer.sample_counter(), 128L)
  assert_eq(renderer.active_note_count(), 0)
  @sounds.load_generated(store, rate)
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_eq(renderer.active_note_count(), 1)
  assert_true(block.view().left().any(s => s != 0))
}
