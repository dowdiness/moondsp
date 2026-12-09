///|
fn patch(frequency : Double) -> @graph.GraphDocument raise {
  @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Sine, frequency)),
    ("gain", @graph.DspNode::gain("osc", 0.1)),
    ("out", @graph.DspNode::output("gain")),
  ])
}

///|
fn bound(
  document : @graph.GraphDocument,
  bindings~ : Array[@graph.ControlBinding[String]] = [],
) -> @graph.BoundTemplate[String] raise {
  @graph.BoundTemplate::of(@graph.AnalyzedGraph::analyze(document), bindings)
}

///|
fn gain_binding() -> Array[@graph.ControlBinding[String]] {
  [@graph.ControlBinding::graph(key="gain", node="gain", param=Amount)]
}

///|
/// `controls` staged for the slots of `template`.
fn staged(
  template : @graph.BoundTemplate[String],
  controls : Array[(String, Double)],
) -> @graph.ControlBatch[String] {
  let batch = @graph.ControlBatch(controls.length()) catch {
    NegativeCapacity(_) => abort("a length is not negative")
  }
  for control in controls {
    batch.push(template.slot(control.0).unwrap(), control.1)
  }
  batch
}

///|
test "independent MoonBit engines and graph handles preserve paused phase" {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let engine = @engine.GraphEngine::GraphEngine(ctx)
  let other_engine = @engine.GraphEngine::GraphEngine(ctx)
  let sound = engine.mount(bound(patch(437.0)))
  let other = engine.mount(bound(patch(613.0)))
  let independent = other_engine.mount(bound(patch(437.0)))
  let out = ctx.make_buffer()
  let reference = ctx.make_buffer()
  engine.process(out)
  assert_true(out.all(x => x == 0.0))
  sound.play()
  other.play()
  independent.play()
  for block in 0..<4 {
    if block == 1 {
      sound.pause()
    }
    if block == 2 {
      sound.play()
    }
    if block == 3 {
      other.unmount()
    }
    engine.process(out)
    other_engine.process(reference)
    for i in 0..<128 {
      let frame = block * 128 + i
      let sound_frame = if block < 2 { frame } else { frame - 128 }
      let expected = (if block == 1 {
          0.0
        } else {
          0.1 *
          @math.sin(2.0 * @math.PI * 437.0 * sound_frame.to_double() / 48000.0)
        }) +
        (if block == 3 {
          0.0
        } else {
          0.1 * @math.sin(2.0 * @math.PI * 613.0 * frame.to_double() / 48000.0)
        })
      assert_true((out.get(i) - Float::from_double(expected)).abs() < 0.000001)
      assert_true(
        (reference.get(i) -
        0.1 *
        Float::from_double(
          @math.sin(2.0 * @math.PI * 437.0 * frame.to_double() / 48000.0),
        )).abs() <
        0.000001,
      )
    }
  }
  engine.close()
  other_engine.process(reference)
  assert_true(reference.any(x => x != 0.0))
  other_engine.close()
}

///|
test "retired handles cannot affect a reused slot or seal mount admission" {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let engine = @engine.GraphEngine::GraphEngine(ctx, capacity=1)
  let retired = engine.mount(bound(patch(440.0)))
  retired.unmount()
  let replacement = engine.mount(bound(patch(375.0)))
  retired.unmount()
  let stale = try {
    retired.play()
    None
  } catch {
    error => Some(error)
  }
  guard stale is Some(@engine.GraphEngineError::InvalidHandle) else {
    fail("expected invalid handle")
  }
  replacement.play()
  let out = ctx.make_buffer()
  engine.process(out)
  assert_true((out.get(32) - 0.1).abs() < 0.000001)
  replacement.pause()
  replacement.unmount()
  let admission = try {
    let _ = engine.mount(bound(patch(440.0)))
    None
  } catch {
    error => Some(error)
  }
  guard admission is Some(@engine.GraphEngineError::MountClosed) else {
    fail("expected sealed admission")
  }
  engine.close()
}

///|
test "invalid compilation and capacity rejection leave the engine usable" {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let engine = @engine.GraphEngine::GraphEngine(ctx, capacity=1)
  let invalid = try {
    let _ = engine.mount(bound(@graph.GraphDocument::of([])))
    None
  } catch {
    error => Some(error)
  }
  guard invalid is Some(@engine.GraphEngineError::InvalidGraph(_)) else {
    fail("expected compile failure")
  }
  let sound = engine.mount(bound(patch(375.0)))
  let full = try {
    let _ = engine.mount(bound(patch(440.0)))
    None
  } catch {
    error => Some(error)
  }
  guard full is Some(@engine.GraphEngineError::CapacityExceeded) else {
    fail("expected capacity rejection")
  }
  sound.play()
  let wrong = @dsp.AudioBuffer::filled(127, init=0.25)
  let rejected = try {
    engine.process(wrong)
    None
  } catch {
    error => Some(error)
  }
  guard rejected
    is Some(
      @engine.GraphEngineError::BufferSizeMismatch(expected=128, actual=127),
    ) else {
    fail("expected buffer mismatch")
  }
  assert_true(wrong.all(x => x == 0.25))
  let out = ctx.make_buffer()
  engine.process(out)
  // Rejected rendering did not advance oscillator phase.
  @debug.assert_eq(out.get(0), 0.0)
  assert_true((out.get(32) - 0.1).abs() < 0.000001)
  engine.close()
}

///|
test "stereo graphs are rejected at mount without consuming capacity" {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=16,
  )
  let engine = @engine.GraphEngine::GraphEngine(ctx, capacity=1)
  let stereo = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(0.25)),
    ("pan", @graph.DspNode::pan("constant", 0.0)),
    ("out", @graph.DspNode::output("pan")),
  ])
  let rejected = try {
    let _ = engine.mount(bound(stereo))
    None
  } catch {
    error => Some(error)
  }
  guard rejected
    is Some(
      @engine.GraphEngineError::InvalidGraph(WrongChannels("out", Mono, Stereo)),
    ) else {
    fail("expected stereo rejection")
  }
  let sound = engine.mount(
    bound(
      @graph.GraphDocument::of([
        ("constant", @graph.DspNode::constant(0.25)),
        ("out", @graph.DspNode::output("constant")),
      ]),
    ),
  )
  sound.play()
  let out = ctx.make_buffer()
  engine.process(out)
  assert_true(out.all(x => x == 0.25))
  engine.close()
}

///|
test "mounted control batches are atomic and lifecycle-aware" {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let engine = @engine.GraphEngine::GraphEngine(ctx)
  let template = bound(patch(440.0), bindings=gain_binding())
  let sound = engine.mount(template)
  let rejected = sound.set_all(
    staged(template, [("gain", 0.2), ("gain", 0.0 / 0.0)]),
  )
  guard rejected is Some(@graph.GraphControlError::InvalidParamValue) &&
    sound.last_rejection()
    is Some(
      @graph.GraphRejection::InvalidParamValue("gain", _, _, _, entry=Some(1)),
    ) else {
    fail("expected atomic control rejection")
  }
  let other = engine.mount(bound(patch(220.0)))
  sound.play()
  let out = ctx.make_buffer()
  engine.process(out)
  assert_true(
    (out.get(32) -
    0.1 * Float::from_double(@math.sin(2.0 * @math.PI * 440.0 * 32.0 / 48000.0))).abs() <
    0.000001,
  )
  sound.unmount()
  let after_unmount = try {
    ignore(sound.set_all(staged(template, [("gain", 0.2)])))
    None
  } catch {
    error => Some(error)
  }
  guard after_unmount is Some(@engine.GraphEngineError::InvalidHandle) else {
    fail("expected unmounted handle rejection")
  }
  engine.close()
  let after_close = try {
    ignore(other.set_all(staged(template, [("gain", 0.2)])))
    None
  } catch {
    error => Some(error)
  }
  guard after_close is Some(@engine.GraphEngineError::EngineClosed) else {
    fail("expected closed engine rejection")
  }
}

///|
test "close is idempotent and invalidates remaining handles with typed errors" {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let engine = @engine.GraphEngine::GraphEngine(ctx)
  let sound = engine.mount(bound(patch(440.0)))
  let retired = engine.mount(bound(patch(220.0)))
  retired.unmount()
  sound.play()
  engine.close()
  engine.close()
  retired.unmount()
  let late = bound(patch(440.0))
  let errors = [
    try {
      sound.play()
      None
    } catch {
      error => Some(error)
    },
    try {
      sound.pause()
      None
    } catch {
      error => Some(error)
    },
    try {
      sound.unmount()
      None
    } catch {
      error => Some(error)
    },
    try {
      let _ = engine.mount(late)
      None
    } catch {
      error => Some(error)
    },
    try {
      engine.process(ctx.make_buffer())
      None
    } catch {
      error => Some(error)
    },
  ]
  for error in errors {
    guard error is Some(@engine.GraphEngineError::EngineClosed) else {
      fail("expected closed engine")
    }
  }
}

///|
test "invalid engine configuration is rejected before allocation" {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let invalid = try {
    let _ : @engine.GraphEngine[String] = @engine.GraphEngine::GraphEngine(
      ctx,
      capacity=0,
    )
    None
  } catch {
    error => Some(error)
  }
  guard invalid is Some(@engine.GraphEngineError::InvalidConfiguration) else {
    fail("expected invalid capacity")
  }
  @debug.assert_eq(ctx.block_size(), 128)
}

///|
test "public controls reject orphan targets atomically without changing defaults" {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let engine = @engine.GraphEngine::GraphEngine(ctx, capacity=1)
  let document = @graph.GraphDocument::of([
    ("osc1", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0)),
    ("osc2", @graph.DspNode::oscillator(@dsp.Waveform::Square, 375.0)),
    (
      "env",
      @graph.DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0),
    ),
    ("mix", @graph.DspNode::mul("osc2", "env")),
    ("gain", @graph.DspNode::gain("mix", 0.1)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let graph = @graph.AnalyzedGraph::analyze(document)
  try
    @graph.BoundTemplate::of(graph, [
      @graph.ControlBinding::graph(key="osc1", node="osc1", param=Frequency),
    ])
  catch {
    OrphanBinding(0, "osc1") => ()
    _ => fail("expected optimized-away target rejection")
  } noraise {
    _ => fail("expected optimized-away target rejection")
  }
  let template = bound(
    document,
    bindings=[
      @graph.ControlBinding::gate(key="gate", node="env"),
      ..gain_binding(),
    ],
  )
  let sound = engine.mount(template)
  let rejected = sound.set_all(
    staged(template, [("gate", 1.0), ("gain", 0.0), ("gate", 0.5)]),
  )
  guard rejected is Some(@graph.GraphControlError::InvalidGateValue) &&
    sound.last_rejection()
    is Some(@graph.GraphRejection::InvalidGateValue("gate", _, entry=Some(2))) else {
    fail("expected atomic gate rejection")
  }
  sound.play()
  let output = ctx.make_buffer()
  engine.process(output)
  assert_true(output.all(x => x == 0.0))
  assert_true(sound.set_all(staged(template, [("gate", 1.0)])) is None)
  engine.process(output)
  // Validation changed neither the gate nor the compile-time gain of 0.1.
  for i in 8..<128 {
    let expected = if i < 64 { 0.1 } else { -0.1 }
    assert_true((output.get(i) - Float::from_double(expected)).abs() < 0.000001)
  }
  engine.close()
}

///|
/// Mounted constant graphs at levels whose sums overflow: each output sample
/// is the mounts' sum in mount order, or 0 where that sum is not finite.
fn engine_mix_replaces_overflow(seed : Int32) -> Bool raise {
  let ctx = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let engine = @engine.GraphEngine::GraphEngine(ctx, capacity=4)
  let mut state = seed.reinterpret_as_uint() * 2654435761U + 1U
  let next = (bound : Int32) => {
    state = state * 1664525U + 1013904223U
    ((state >> 8) % bound.reinterpret_as_uint()).reinterpret_as_int()
  }
  let levels = [0.5, -0.5, 2.5e38, -2.5e38, 3.4028234663852886e38]
  let mut sum : Float = 0.0
  let mounts = []
  for _ in 0..<(1 + next(4)) {
    let level = levels[next(levels.length())]
    let mount = engine.mount(
      bound(
        @graph.GraphDocument::of([
          ("level", @graph.DspNode::constant(level)),
          ("out", @graph.DspNode::output("level")),
        ]),
      ),
    )
    mounts.push(mount)
    sum = sum + Float::from_double(level)
  }
  for mount in mounts {
    mount.play()
  }
  let wanted = if sum.is_finite() { sum } else { 0.0 }
  let out = ctx.make_buffer()
  engine.process(out)
  let mut same = true
  for i in 0..<out.length() {
    same = same && out.get(i) == wanted
  }
  engine.close()
  same
}

///|
test "prop: an engine plays its mounts' sum, 0 where the sum overflows" {
  @qc.quick_check_fn(
    seed => engine_mix_replaces_overflow(seed) catch { _ => false },
    max_success=200,
  )
}
