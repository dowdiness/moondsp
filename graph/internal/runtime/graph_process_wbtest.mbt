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
  // The next valid sample plays normally: a saw starts in the middle of its
  // edge, and the phase moves by the step of 440 · period turns, converted in `Float`.
  assert_eq(tick_frequency_signal(osc, @dsp.Waveform::Saw, 440.0, period), 0.0)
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
      @model.DspNode::SamplePlayer(
        number=0.0,
        pitch=60.0,
        speed=1.0,
        begin=0.0,
        end=1.0,
        loop_samples=0.0,
        pitch_mod=None,
      ),
      @model.DspNode::Mix(left=0, right=2),
      @model.DspNode::Gain(input=1, amount=feedback_gain, envelope=None),
      @model.DspNode::Output(input=1),
    ]
  } else {
    [
      @model.DspNode::SamplePlayer(
        number=0.0,
        pitch=60.0,
        speed=1.0,
        begin=0.0,
        end=1.0,
        loop_samples=0.0,
        pitch_mod=None,
      ),
      @model.DspNode::Output(input=0),
    ]
  }
  let (analyzed, _) = @template.AnalyzedGraph::analyze(nodes)
  CompiledGraph::compile(
    analyzed,
    context,
    is_set=_ => false,
    glides=false,
    channels=Stereo,
  )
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
#derive(Debug)
priv struct FeedbackGainCase(Double)

///|
impl @feat.Enumerable for FeedbackGainCase with fn enumerate() {
  @feat.finite(
    @list.List([
      FeedbackGainCase(0.25),
      FeedbackGainCase(0.5),
      FeedbackGainCase(0.75),
    ]),
  )
}

///|
#derive(Debug)
priv struct MonoFeedbackPartitionCase {
  fb_gain : Double
  partitions : Array[Int32]
}

///|
impl @feat.Enumerable for MonoFeedbackPartitionCase with fn enumerate() {
  let all_parts = [
    [4],
    [3, 1],
    [2, 2],
    [2, 1, 1],
    [1, 3],
    [1, 2, 1],
    [1, 1, 2],
    [1, 1, 1, 1],
  ]
  let cases : Array[MonoFeedbackPartitionCase] = []
  for fb_gain in [0.25, 0.5, 0.75] {
    for partitions in all_parts {
      cases.push(MonoFeedbackPartitionCase::{ fb_gain, partitions, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "mono source through stereo-capable feedback stays Mono, skips tap right-lane writes, and is block-partition invariant" {
  @feat.small_check_error(
    (c : MonoFeedbackPartitionCase) => {
      let ctx_full = feedback_channel_width_context()
      let full = compile_stereo_feedback_sampler(
        ctx_full,
        with_feedback=true,
        feedback_gain=c.fb_gain,
      )
      assert_true(full.has_feedback_edges())
      assert_true(full.channels() is Stereo)
      full.process()
      assert_true(full.rendered_channels() is Mono)
      let out = full.output()
      for i in 0..<4 {
        assert_eq(out.left[i], full.left().get(i))
        assert_eq(out.right[i], full.left().get(i))
      }
      let tap = full.lane_of[full.nodes.length()]
      assert_true(full.tap_history[0] is Shared)
      assert_true(full.active[tap] is Mono)
      for i in 0..<=4 {
        assert_eq(full.lanes[tap + 1].get(i), 0.0F)
      }
      let ctx_part = feedback_channel_width_context()
      let part = compile_stereo_feedback_sampler(
        ctx_part,
        with_feedback=true,
        feedback_gain=c.fb_gain,
      )
      let mut offset = 0
      for frames in c.partitions {
        assert_true(part.process_frames(frames))
        assert_true(part.rendered_channels() is Mono)
        for j in 0..<frames {
          assert_eq(part.left().get(j), full.left().get(offset + j))
          assert_eq(part.right().get(j), full.right().get(offset + j))
        }
        offset += frames
      }
    },
    max_size=24,
  )
}

///|
test "feedback tap preserves stereo isolation, mono-after-stereo tails, and resets to Mono" {
  @feat.small_check_error(
    (gain : FeedbackGainCase) => {
      let fb_gain = gain.0
      let g = compile_stereo_feedback_sampler(
        feedback_channel_width_context(),
        with_feedback=true,
        feedback_gain=fb_gain,
      )
      g.process()
      assert_true(g.rendered_channels() is Mono)
      assert_eq(g.left().get(3), g.right().get(3))

      g.nodes[g.compiled_of[0]].assign(
        @vocab.NodeParam::Sample,
        1.0,
        g.compile_sample_rate,
      )
      g.process()
      assert_true(g.rendered_channels() is Stereo)
      assert_true(g.left().get(0) != g.right().get(0))
      assert_eq(g.left().get(1), g.left().get(0) * Float::from_double(fb_gain))
      assert_eq(
        g.right().get(1),
        g.right().get(0) * Float::from_double(fb_gain),
      )

      g.nodes[g.compiled_of[0]].assign(
        @vocab.NodeParam::Sample,
        0.0,
        g.compile_sample_rate,
      )
      g.process()
      assert_true(g.rendered_channels() is Stereo)
      assert_true(g.left().get(0) != g.right().get(0))
      assert_true(g.tap_history[0] is Independent)

      g.reset_runtime_state()
      assert_true(g.tap_history[0] is Shared)
      g.process()
      assert_true(g.rendered_channels() is Mono)
      assert_eq(g.left().get(0), 1.0F)
      assert_eq(g.right().get(0), 1.0F)
    },
    max_size=3,
  )
}

///|
#derive(Debug)
priv struct UnitPan(Double)

///|
impl @cqc.Arbitrary for UnitPan with fn arbitrary(size, rs) {
  UnitPan(
    @cqc.frequency([
      (1, @cqc.pure(-1.0)),
      (1, @cqc.pure(0.0)),
      (1, @cqc.pure(1.0)),
      (
        5,
        @cqc.int_range(-99, 99, inclusive=true).map(p => p.to_double() / 100.0),
      ),
    ]).run(size, rs),
  )
}

///|
impl @cqc.Shrink for UnitPan with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(v => v >= -1.0 && v <= 1.0)
  .map(v => UnitPan(v))
}

///|
#derive(Debug)
priv struct SmallFrameCount(Int32)

///|
impl @cqc.Arbitrary for SmallFrameCount with fn arbitrary(size, rs) {
  SmallFrameCount(@cqc.int_range(1, 4, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for SmallFrameCount with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 1).map(v => SmallFrameCount(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct PanParityCase {
  pan_val : UnitPan
  frames : SmallFrameCount
}

///|
test "pan-law gain parity with and without feedback across pan automation and block partitions" {
  @cqc.check(
    (c : PanParityCase) => {
      let pan = @dsp.PanPosition::assume_valid(c.pan_val.0)
      let frames = c.frames.0
      let with_fb = compile_stereo_feedback_sampler(
        feedback_channel_width_context(),
        with_feedback=true,
        feedback_gain=0.0,
      )
      let without_fb = compile_stereo_feedback_sampler(
        feedback_channel_width_context(),
        with_feedback=false,
      )
      assert_true(with_fb.process_frames(frames))
      assert_true(without_fb.process_frames(frames))
      assert_true(with_fb.rendered_channels() is Mono)
      assert_true(without_fb.rendered_channels() is Mono)
      let g_fb = voice_pan_gains(with_fb, pan)
      let g_no = voice_pan_gains(without_fb, pan)
      assert_eq(g_fb.left, g_no.left)
      assert_eq(g_fb.right, g_no.right)
      assert_eq(
        with_fb.output().left[0] * g_fb.left,
        without_fb.output().left[0] * g_no.left,
      )
      assert_eq(
        with_fb.output().right[0] * g_fb.right,
        without_fb.output().right[0] * g_no.right,
      )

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
      let s_fb = voice_pan_gains(with_fb, pan)
      let s_no = voice_pan_gains(without_fb, pan)
      assert_eq(s_fb.left, s_no.left)
      assert_eq(s_fb.right, s_no.right)

      with_fb.reset_runtime_state()
      without_fb.reset_runtime_state()
      with_fb.process()
      without_fb.process()
      assert_true(with_fb.rendered_channels() is Mono)
      assert_true(without_fb.rendered_channels() is Mono)
      true
    },
    count=40,
  )
}
