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
  guard store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    )
    is None else {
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
test "stereo sampler matches two reference waveforms across partitions" {
  let store = try! @dsp.SampleStore(
    max_entries=3,
    max_frames=FrameCount(512),
    capacity=ScalarCount(2048),
  )
  // Identical nonzero history, a right-only change just after a block edge,
  // then equal input again: the two filter tails must remain independent.
  let left = FixedArray::makei(512, i => {
    Float::from_double((i % 29).to_double() / 32.0)
  })
  let right = FixedArray::makei(512, i => if i == 129 { -0.5F } else { left[i] })
  let pairs = FixedArray::makei(1024, i => {
    if i % 2 == 0 {
      left[i / 2]
    } else {
      right[i / 2]
    }
  })
  assert_eq(
    store.register(
      layout=Stereo,
      id=0,
      pairs,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=1,
      left,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=2,
      right,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  let context = DspContext(
    sample_rate=SampleRate(48000),
    block_size=256,
    samples=store,
  )
  for speed in [1.0, 0.5, 1.5, 2.0, -1.0, -0.5] {
    fn reference(number : Double) -> Array[Double] raise {
      let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
        p.sample_player(number~, speed~).mixdown().lowpass(cutoff_hz=3200.0)
      })
      sample_graph_render(patch, context, 4)
    }
    let l = reference(1)
    let r = reference(2)
    let stereo : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
      p.sample_player(speed~).lowpass(cutoff_hz=3200.0)
    })
    let graph = @graph.PatchRuntime(stereo, context)
    for n in [1, 32, 64, 128, 256] {
      graph.reset()
      let output = graph.output()
      for offset = 0; offset < 1024; offset = offset + n {
        assert_true(graph.process_frames(n))
        assert_true(graph.rendered_channels() is Stereo)
        for i in 0..<n {
          assert_eq(output.left()[i].to_double(), l[offset + i])
          assert_eq(output.right()[i].to_double(), r[offset + i])
        }
      }
    }
  }
}

///|
fn switching_sample_context() -> DspContext raise {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(4),
    capacity=ScalarCount(12),
  )
  assert_eq(
    store.register(
      id=0,
      layout=Mono,
      [1, 0, 0, 0],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(
    store.register(
      id=1,
      layout=Stereo,
      [0, 0, 0, 1, 0, 0, 0, 0],
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  DspContext(sample_rate=SampleRate(48000), block_size=4, samples=store)
}

///|
test "stereo addition uses the active lanes of each sampler" {
  let context = switching_sample_context()
  let patch : @graph.Patch[String] = @graph.Patch::build_stereo(p => {
    p.sample_player().gain(0.5) + p.sample_player(number=p.bind("id"))
  })
  let graph = @graph.PatchRuntime(patch, context)
  graph.process()
  assert_true(graph.rendered_channels() is Mono)
  assert_eq(graph.output().right()[0], 1.5F)
  graph.reset()
  ignore(graph.set("id", 1))
  graph.process()
  assert_true(graph.rendered_channels() is Stereo)
  assert_eq(graph.output().right()[0], 0.5F)
  assert_eq(graph.output().left()[1], 0.0F)
  assert_eq(graph.output().right()[1], 1.0F)
}

///|
test "mono to stereo copies filter history, stereo to mono preserves independent tails until reset" {
  let context = switching_sample_context()
  let cutoffs : Array[(@graph.PatchBuilder[String]) -> &@graph.FreqInput] = [
    _ => 2000.0,
    p => p.constant(2000.0),
  ]
  for cutoff in cutoffs {
    let patch : @graph.Patch[String] = @graph.Patch::build_stereo(p => {
      p
      .sample_player(number=p.bind("id"))
      .gain(0.5)
      .clip(1.0)
      .lowpass(cutoff_hz=cutoff(p))
    })
    let graph = @graph.PatchRuntime(patch, context)
    let out = graph.output()
    graph.process()
    assert_true(graph.channels() is Stereo && graph.rendered_channels() is Mono)
    assert_eq(out.left()[3], out.right()[3])
    ignore(graph.set("id", 1))
    graph.process()
    assert_true(graph.rendered_channels() is Stereo)
    assert_true(out.left()[0] != 0 && out.left()[0] == out.right()[0])
    assert_true(out.left()[3] != out.right()[3])
    ignore(graph.set("id", 0))
    graph.process()
    assert_true(graph.rendered_channels() is Stereo)
    assert_true(out.left()[0] != out.right()[0])
    graph.reset()
    graph.process()
    assert_true(graph.rendered_channels() is Mono)
    assert_eq(out.left()[0], out.right()[0])
  }
}

///|
test "a one-block delay keeps mono history on both lanes and preserves a right-only tail until reset" {
  let context = switching_sample_context()
  let patch : @graph.Patch[String] = @graph.Patch::build_stereo(p => {
    p
    .sample_player(number=p.bind("id"))
    .delay(max_delay_s=0.01, delay_s=4.0 / 48000.0)
  })
  let graph = @graph.PatchRuntime(patch, context)
  let out = graph.output()
  graph.process()
  assert_true(graph.rendered_channels() is Mono)
  ignore(graph.set("id", 1))
  graph.process()
  assert_true(graph.rendered_channels() is Stereo)
  assert_eq(out.left()[0], 1.0)
  assert_eq(out.right()[0], 1.0)
  ignore(graph.set("id", 0))
  graph.process()
  assert_true(graph.rendered_channels() is Stereo)
  assert_eq(out.left()[1], 0.0)
  assert_eq(out.right()[1], 1.0)
  graph.reset()
  graph.process()
  assert_true(graph.rendered_channels() is Mono)
  assert_eq(out.left()[0], 0.0)
  assert_eq(out.right()[0], 0.0)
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
