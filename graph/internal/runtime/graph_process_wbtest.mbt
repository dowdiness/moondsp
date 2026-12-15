///|
test "a frequency signal that is not finite gives 0.0 and keeps the phase" {
  let osc = @dsp.Oscillator()
  let period = Float::from_double(1.0 / 48000.0)
  let zero : Float = 0.0
  for freq_hz in [zero / zero, 1.0 / zero, -1.0 / zero] {
    assert_eq(
      tick_frequency_signal(osc, @dsp.Waveform::Saw, freq_hz, period),
      0.0,
    )
  }
  assert_eq(osc.phase(), 0.0)
  // The next valid sample plays normally: a saw starts at -1, and the phase
  // moves by the step of 440 · period turns, converted in `Float`.
  assert_eq(tick_frequency_signal(osc, @dsp.Waveform::Saw, 440.0, period), -1.0)
  assert_eq(
    osc.phase(),
    @dsp.PhaseStep::from_float_turns(440.0 * period).turns(),
  )
}

///|
fn feedback_channel_width_context() -> @dsp.DspContext raise {
  let store = @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(16),
    capacity=ScalarCount(64),
  )
  // Sample 0: Mono impulse [1.0, 0.0, 0.0, ...]
  let mono = FixedArray::makei(16, i => if i == 0 { 1.0F } else { 0.0F })
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  // Sample 1: Stereo impulse L=[1.0, 0, ...], R=[-0.5, 0, ...]
  let stereo = FixedArray::makei(32, i => {
    if i == 0 {
      1.0F
    } else if i == 1 {
      -0.5F
    } else {
      0.0F
    }
  })
  assert_eq(
    store.register(
      layout=Stereo,
      id=1,
      stereo,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
}

///|
/// Build a stereo-capable graph with an optional 1-sample feedback loop:
///   node 0: SamplePlayer(number=0)
///   node 1: Mix(node 0, node 2)
///   node 2: Gain(node 1, feedback_gain)   <-- closes cycle back to node 1
///   node 3: Output(node 1)
fn compile_stereo_feedback_sampler(
  context : @dsp.DspContext,
  with_feedback~ : Bool,
  feedback_gain~ : Double = 0.5,
) -> CompiledGraph raise {
  let nodes : Array[@model.DspNode[Int32]] = if with_feedback {
    [
      @model.DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
      @model.DspNode::mix(0, 2),
      @model.DspNode::gain(1, feedback_gain),
      @model.DspNode::output(1),
    ]
  } else {
    [
      @model.DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
      @model.DspNode::output(0),
    ]
  }
  let (analyzed, _) = @template.AnalyzedGraph::analyze(nodes)
  CompiledGraph::compile(analyzed, context, channels=Stereo)
}

///|
/// Mirror `VoicePool`'s pan-law selection based on `rendered_channels()`.
fn voice_pan_gains(
  graph : CompiledGraph,
  pan : @dsp.PanPosition,
) -> @dsp.StereoGains {
  match graph.rendered_channels() {
    Mono => pan.gains()
    Stereo => pan.balance()
  }
}

///|
test "mono source through stereo-capable feedback stays Mono, skips tap right-lane writes, and is block-partition invariant" {
  let ctx_full = feedback_channel_width_context()
  let full = compile_stereo_feedback_sampler(ctx_full, with_feedback=true)
  assert_true(full.has_feedback_edges())
  assert_true(full.channels() is Stereo)
  full.process()
  // Mono source must NOT be promoted to Stereo by a stereo-capable feedback tap.
  assert_true(full.rendered_channels() is Mono)
  // Exact recurrence y[n] = x[n] + 0.5 * y[n-1] for impulse [1, 0, 0, 0].
  assert_eq(full.left().get(0), 1.0F)
  assert_eq(full.left().get(1), 0.5F)
  assert_eq(full.left().get(2), 0.25F)
  assert_eq(full.left().get(3), 0.125F)
  // Public `CompiledGraph::output()` contract: right mirrors left for mono.
  let out = full.output()
  for i in 0..<4 {
    assert_eq(out.left()[i], full.left().get(i))
    assert_eq(out.right()[i], full.left().get(i))
  }
  // Redundant right-lane tap writes are skipped while active width is Mono.
  let tap = full.lane_of[full.nodes.length()]
  assert_true(full.tap_history[0] is Shared)
  assert_true(full.active[tap] is Mono)
  for i in 0..<=4 {
    assert_eq(full.lanes[tap + 1].get(i), 0.0F)
  }

  // Block-partition invariance across 1+1+1+1, 2+2, and 1+3 splits.
  for partitions in [[1, 1, 1, 1], [2, 2], [1, 3]] {
    let ctx_part = feedback_channel_width_context()
    let part = compile_stereo_feedback_sampler(ctx_part, with_feedback=true)
    let mut offset = 0
    for frames in partitions {
      assert_true(part.process_frames(frames))
      assert_true(part.rendered_channels() is Mono)
      for j in 0..<frames {
        assert_eq(part.left().get(j), full.left().get(offset + j))
        assert_eq(part.right().get(j), full.right().get(offset + j))
      }
      offset += frames
    }
  }
}

///|
test "feedback tap preserves stereo isolation, mono-after-stereo tails, and resets to Mono" {
  let ctx = feedback_channel_width_context()
  let g = compile_stereo_feedback_sampler(ctx, with_feedback=true)
  // Block 1: Mono sample -> stays Mono
  g.process()
  assert_true(g.rendered_channels() is Mono)
  assert_eq(g.left().get(3), 0.125F)
  assert_eq(g.right().get(3), 0.125F)

  // Block 2: Switch to Stereo sample (L=1.0, R=-0.5 at frame 0)
  // Tap carried 0.125 on both lanes from block 1 -> gain 0.5 gives 0.0625.
  g.nodes[g.compiled_of[0]].assign(
    @vocab.NodeParam::Sample,
    1.0,
    g.compile_sample_rate,
  )
  g.process()
  assert_true(g.rendered_channels() is Stereo)
  assert_eq(g.left().get(0), 1.0625F)
  assert_eq(g.right().get(0), -0.4375F)
  // Channel isolation: L and R decay independently at 0.5x per sample.
  assert_eq(g.left().get(1), 0.53125F)
  assert_eq(g.right().get(1), -0.21875F)

  // Block 3: Switch back to Mono sample -> stereo feedback tail survives until reset.
  g.nodes[g.compiled_of[0]].assign(
    @vocab.NodeParam::Sample,
    0.0,
    g.compile_sample_rate,
  )
  g.process()
  assert_true(g.rendered_channels() is Stereo)
  assert_true(g.left().get(0) != g.right().get(0))

  assert_true(g.tap_history[0] is Independent)

  // Reset restores Shared history / Mono active width and clears feedback tail.
  g.reset_runtime_state()
  assert_true(g.tap_history[0] is Shared)
  g.process()
  assert_true(g.rendered_channels() is Mono)
  assert_eq(g.left().get(0), 1.0F)
  assert_eq(g.right().get(0), 1.0F)
}

///|
test "pan-law gain parity with and without feedback across pan automation and block partitions" {
  let pans = [-1.0, -0.5, 0.0, 0.5, 1.0].map(p => {
    @dsp.PanPosition::assume_valid(p)
  })

  // Zero-gain feedback tap isolates pan-law / channel-width behavior from
  // feedback amplitude so outputs with and without a tap must match 1:1.
  let with_fb = compile_stereo_feedback_sampler(
    feedback_channel_width_context(),
    with_feedback=true,
    feedback_gain=0.0,
  )
  let without_fb = compile_stereo_feedback_sampler(
    feedback_channel_width_context(),
    with_feedback=false,
  )

  // 1. Mono across pan automation steps and 1-sample block partitions:
  // both use constant-power mono pan law (`pan.gains()`).
  for pan in pans {
    assert_true(with_fb.process_frames(1))
    assert_true(without_fb.process_frames(1))
    assert_true(with_fb.rendered_channels() is Mono)
    assert_true(without_fb.rendered_channels() is Mono)
    let g_fb = voice_pan_gains(with_fb, pan)
    let g_no = voice_pan_gains(without_fb, pan)
    assert_eq(g_fb.left, g_no.left)
    assert_eq(g_fb.right, g_no.right)
    assert_eq(
      with_fb.output().left()[0] * g_fb.left,
      without_fb.output().left()[0] * g_no.left,
    )
    assert_eq(
      with_fb.output().right()[0] * g_fb.right,
      without_fb.output().right()[0] * g_no.right,
    )
  }

  // 2. Stereo: both switch to stereo balance law (`pan.balance()`) and
  // preserve exact channel isolation.
  with_fb.nodes[with_fb.compiled_of[0]].assign(
    @vocab.NodeParam::Sample,
    1.0,
    with_fb.compile_sample_rate,
  )
  without_fb.nodes[without_fb.compiled_of[0]].assign(
    @vocab.NodeParam::Sample,
    1.0,
    without_fb.compile_sample_rate,
  )
  with_fb.process()
  without_fb.process()
  assert_true(with_fb.rendered_channels() is Stereo)
  assert_true(without_fb.rendered_channels() is Stereo)
  for pan in pans {
    let g_fb = voice_pan_gains(with_fb, pan)
    let g_no = voice_pan_gains(without_fb, pan)
    assert_eq(g_fb.left, g_no.left)
    assert_eq(g_fb.right, g_no.right)
    assert_eq(
      with_fb.output().left()[0] * g_fb.left,
      without_fb.output().left()[0] * g_no.left,
    )
    assert_eq(
      with_fb.output().right()[0] * g_fb.right,
      without_fb.output().right()[0] * g_no.right,
    )
  }

  // 3. Reset restores both to Mono constant-power pan law.
  with_fb.reset_runtime_state()
  without_fb.reset_runtime_state()
  with_fb.process()
  without_fb.process()
  assert_true(with_fb.rendered_channels() is Mono)
  assert_true(without_fb.rendered_channels() is Mono)
  let center = @dsp.PanPosition::assume_valid(0.0)
  assert_eq(
    voice_pan_gains(with_fb, center).left,
    voice_pan_gains(without_fb, center).left,
  )
  assert_eq(
    voice_pan_gains(with_fb, center).right,
    voice_pan_gains(without_fb, center).right,
  )
}
