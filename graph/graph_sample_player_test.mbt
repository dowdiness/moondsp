///|
/// A store whose sample 0 is `length` samples of `at(index)`, root pitch 60.
fn sample_graph_store(
  length : Int32,
  at : (Int32) -> Double,
) -> @dsp.SampleStore {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(length),
    capacity=ScalarCount(length),
  )
  let waveform = FixedArray::makei(length, index => {
    Float::from_double(at(index))
  })
  guard store.register(layout=Mono, id=0, waveform, root_pitch=60.0) is None else {
    abort("sample graph store rejected its waveform")
  }
  store
}

///|
fn sample_graph_render(
  patch : @graph.Patch[Unit],
  context : DspContext,
  blocks : Int32,
) -> Array[Double] raise {
  let graph = @graph.PatchRuntime(patch, context)
  let block = graph.output().left()
  let rendered = []
  for _ in 0..<blocks {
    graph.process()
    for index in 0..<block.length() {
      rendered.push(block[index].to_double())
    }
  }
  rendered
}

///|
test "a compiled sample player reads the waveform from its context's store" {
  let store = sample_graph_store(6, index => (index + 1).to_double() / 8.0)
  let context = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let player : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    p.sample_player(number=0.0, pitch=60.0, speed=1.0)
  })
  assert_eq(sample_graph_render(player, context, 2), [
    0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.0, 0.0,
  ])
  let unregistered : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    p.sample_player(number=1.0, pitch=60.0, speed=1.0)
  })
  assert_eq(sample_graph_render(unregistered, context, 1), [0.0, 0.0, 0.0, 0.0])
  let no_store = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  assert_eq(sample_graph_render(player, no_store, 1), [0.0, 0.0, 0.0, 0.0])
}

///|
test "a live swap keeps the context's sample store" {
  let store = sample_graph_store(64, _ => 0.5)
  let context = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let patch_a : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    p.sample_player(number=0.0, pitch=60.0, speed=1.0).gain(1.0)
  })
  let patch_b : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    p.sample_player(number=0.0, pitch=60.0, speed=1.0).gain(2.0)
  })
  let live = @graph.PatchRuntime(patch_a, context)
  live.process()
  assert_true(live.output().left().all(sample => sample == 0.5))
  live.swap(patch_b, crossfade_samples=8)
  // Two blocks cross-fade; the third is the swapped graph alone.
  for _ in 0..<3 {
    live.process()
  }
  assert_true(live.output().left().all(sample => sample == 1.0))
}
