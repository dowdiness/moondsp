///|
using @dsp {type AudioBuffer, type DspContext, type Waveform}

///|
using @graph {
  type Dsp,
  type AnalyzedGraph,
  type BoundTemplate,
  type ControlBinding,
  type DspNode,
  type GraphDocument,
  type GraphParam,
}

///|
/// `graph` with no control bindings.
fn unbound(graph : AnalyzedGraph) -> BoundTemplate[@control.Control] raise {
  BoundTemplate::of(graph, [])
}

///|
/// `graph` with `bindings`, and every envelope its output reaches gated by
/// `Gate`.
fn gated(
  graph : AnalyzedGraph,
  bindings : Array[ControlBinding[@control.Control]],
) -> BoundTemplate[@control.Control] raise {
  let all = bindings.copy()
  for node in graph.adsr_nodes() {
    all.push(ControlBinding::gate(key=@control.Control::Gate, node~))
  }
  BoundTemplate::of(graph, all)
}

///|
/// The voice frame, `Gain`, `Pan` and `Room` on gain, pan and send.
fn frame_bindings() -> Array[ControlBinding[@control.Control]] {
  [
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::Send.binding(@control.Control::Room),
  ]
}

///|
/// A pool of `graph` whose notes gate every envelope it reaches, with the
/// voice frame bound.
fn unbound_pool(
  graph : AnalyzedGraph,
  ctx : DspContext,
  max_voices~ : Int32 = 32,
) -> @voice.VoicePool raise @voice.VoicePoolError {
  @voice.VoicePool(try! gated(graph, frame_bindings()), ctx, max_voices~)
}

///|
/// Start a note on `pool`: its handle, or `None` when the pool rejects it.
fn[C : @control.ControlSource] start(
  pool : @voice.VoicePool,
  controls : C,
) -> @voice.VoiceHandle? {
  let start = @voice.NoteStart()
  match pool.note_on(controls, start) {
    None => Some(start.handle())
    Some(_) => None
  }
}

///|
test "voice gain is validated as Double and multiplied with pan as Float" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=1)
  let pool = unbound_pool(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("one", DspNode::constant(1.0)),
        ("out", DspNode::output("one")),
      ]),
    ),
    ctx,
    max_voices=1,
  )
  let handle = start(pool, fixed([(Gain, 0.1)])).unwrap()
  let left = AudioBuffer::filled(1)
  let right = AudioBuffer::filled(1)
  pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  let centre = @dsp.PanPosition(0.0)
  assert_eq(left.get(0), Float::from_double(0.1) * @dsp.pan_left_gain(centre))
  assert_eq(right.get(0), Float::from_double(0.1) * @dsp.pan_right_gain(centre))
  // The two adjacent Double controls straddle Float's overflow midpoint.
  let last_finite = 0x1.fffffefffffffp127
  assert_eq(pool.apply_voice_control(handle, Gain, last_finite), None)
  assert_true(pool.apply_voice_control(handle, Gain, 0x1.ffffffp127) is Some(_))
  assert_eq(pool.apply_voice_control(handle, Pan, -1.0), None)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  assert_eq(left.get(0), Float::from_double(last_finite))
  assert_eq(right.get(0), 0.0)
  assert_eq(pool.last_sanitized_count(), 0)
}

///|
test "is_voice_finished returns false during active envelope" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let compiled = Dsp::compile(gated(AnalyzedGraph::analyze(nodes), []), ctx)
  ignore(compiled.set(Gate, 1.0))
  compiled.process(ctx)
  assert_true(!compiled.is_voice_finished())
}

///|
test "is_voice_finished returns true after envelope completes release" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 100.0)),
    ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001)),
    ("amp", DspNode::mul("osc", "env")),
    ("out", DspNode::output("amp")),
  ])
  let compiled = Dsp::compile(gated(AnalyzedGraph::analyze(nodes), []), ctx)
  ignore(compiled.set(Gate, 1.0))
  compiled.process(ctx)
  ignore(compiled.set(Gate, 0.0))
  for i = 0; i < 10; i = i + 1 {
    compiled.process(ctx)
  }
  assert_true(compiled.is_voice_finished())
}

///|
test "is_voice_finished returns true for graph with no ADSR when output is silent" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(0.0)),
    ("out", DspNode::output("level")),
  ])
  let compiled = Dsp::compile(unbound(AnalyzedGraph::analyze(nodes)), ctx)
  compiled.process(ctx)
  assert_true(compiled.is_voice_finished())
}

///|
test "voice pools refuse stereo templates and keep their own" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let stereo = unbound(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("level", DspNode::constant(0.25)),
        ("pan", DspNode::pan("level", 0.0)),
        ("out", DspNode::output("pan")),
      ]),
    ),
  )
  let refused : Result[@voice.VoicePool, @voice.VoicePoolError] = Ok(
    @voice.VoicePool(stereo, ctx, max_voices=1),
  ) catch {
    error => Err(error)
  }
  guard refused is Err(error) else { fail("expected refusal") }
  @debug.assert_eq(
    error,
    @voice.VoicePoolError::CompileRejected(WrongChannels("out", Mono, Stereo)),
  )
  let mono = unbound(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("level", DspNode::constant(0.25)),
        ("out", DspNode::output("level")),
      ]),
    ),
  )
  let pool = @voice.VoicePool(mono, ctx, max_voices=1)
  let replaced : Result[Unit, @voice.VoicePoolError] = Ok(
    pool.set_template(stereo),
  ) catch {
    error => Err(error)
  }
  @debug.assert_eq(
    replaced,
    Err(
      @voice.VoicePoolError::CompileRejected(WrongChannels("out", Mono, Stereo)),
    ),
  )
  assert_true(start(pool, fixed([])) is Some(_))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  let centre = @dsp.pan_left_gain(@dsp.PanPosition(0.0)) * 0.25
  assert_true(left.all(x => (x - centre).abs() < 0.000001))
}

///|
test "is_voice_finished returns false when delay tail is audible" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)),
    ("amp", DspNode::mul("osc", "env")),
    (
      "delay",
      DspNode::delay(
        input="amp",
        max_delay=0.1,
        delay=16.0 / 48000.0,
        feedback=0.9,
      ),
    ),
    ("out", DspNode::output("delay")),
  ])
  let compiled = Dsp::compile(gated(AnalyzedGraph::analyze(nodes), []), ctx)
  ignore(compiled.set(Gate, 1.0))
  compiled.process(ctx)
  ignore(compiled.set(Gate, 0.0))
  compiled.process(ctx)
  assert_true(!compiled.is_voice_finished())
}

///|
test "drum template sd: noise envelope decays to silence via envelope_gain" {
  // Exact sd_template from browser_scheduler: noise → biquad → adsr → envelope_gain → output
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = GraphDocument::of([
    ("noise", DspNode::noise(12345U)),
    (
      "filter",
      DspNode::biquad(
        input="noise",
        mode=@dsp.BiquadMode::BandPass,
        cutoff_hz=800.0,
        q=2.0,
      ),
    ),
    ("env", DspNode::adsr(attack=0.001, decay=0.08, sustain=0.0, release=0.05)),
    ("amp", DspNode::envelope_gain(input="filter", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=4)
  let handle = start(pool, fixed([])).unwrap()
  // First block: should have non-zero output (attack/decay phase)
  let left1 = AudioBuffer::filled(128)
  let right1 = AudioBuffer::filled(128)
  pool.process(ctx, output=@dsp.StereoBuffer(left=left1, right=right1))
  let has_nonzero = for i in 0..<128 {
    if left1.get(i).abs() > 0.001 {
      break true
    }
  } nobreak {
    false
  }
  assert_true(has_nonzero)
  // After note_off + several blocks, output should decay to silence
  assert_true(pool.note_off(handle) is None)
  for j = 0; j < 50; j = j + 1 {
    let left = AudioBuffer::filled(128)
    let right = AudioBuffer::filled(128)
    pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  }
  // Voice should be reclaimed (Idle) — envelope finished
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Idle)
}

///|
test "a held note sustains at full level until its gate ends" {
  let template = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("level", DspNode::constant(1.0)),
      ("env", DspNode::adsr(attack=0.01, decay=0.01, sustain=0.5, release=0.1)),
      ("amp", DspNode::envelope_gain(input="level", envelope="env", amount=1.0)),
      ("out", DspNode::output("amp")),
    ]),
  )
  let bindings = BoundTemplate::of(template, [
    ControlBinding::graph(
      key=@control.Control::Attack,
      node="env",
      param=GraphParam::Attack,
    ),
    ControlBinding::graph(key=Decay, node="env", param=GraphParam::Decay),
    ControlBinding::graph(key=Sustain, node="env", param=GraphParam::Sustain),
    ControlBinding::graph(key=Release, node="env", param=GraphParam::Release),
    ControlBinding::gate(key=Gate, node="env"),
  ])
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=100)
  fn level(controls : Map[@control.Control, Double]) -> Double raise {
    let pool = @voice.VoicePool(bindings, ctx, max_voices=1)
    ignore(start(pool, controls).unwrap())
    let left = AudioBuffer::filled(100)
    let right = AudioBuffer::filled(100)
    for _ in 0..<3 {
      left.fill(0.0)
      right.fill(0.0)
      pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
    }
    left.get(99).to_double()
  }
  let event = level(fixed([(Sustain, 0.25)]))
  let held = level(fixed([(Sustain, 0.25), (Hold, 1.0)]))
  // After attack and decay, an event-gated note sits at its sustain level.
  assert_true((held / event - 4.0).abs() < 0.000001)
}

///|
test "followed values reach a releasing voice and end with the voice's slot" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          ("level", DspNode::constant(1.0)),
          (
            "env",
            DspNode::adsr(
              attack=0.00001,
              decay=0.00001,
              sustain=1.0,
              release=1.0,
            ),
          ),
          (
            "amp",
            DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
          ),
          ("out", DspNode::output("amp")),
        ]),
      ),
      [
        @voice.VoiceParam::Gain.binding(@control.Control::Gain),
        ControlBinding::gate(key=Gate, node="env"),
      ],
    ),
    ctx,
    max_voices=1,
  )
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let level = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
    left.get(3)
  }
  // gain follows t = num / den (`GainRamp`).
  let first = start(pool, GainRamp::{ onset: 1.0, }).unwrap()
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  assert_true(pool.note_off(first) is None)
  pool.update_follows(1L, 4L)
  let released = level()
  assert_true(pool.voice_state(first) is Releasing)
  // A quarter of the level, less the first samples of a 1 s release.
  assert_true((released / full - 0.25).abs() < 0.001)
  // Stealing the slot starts a voice without the old follower.
  ignore(start(pool, fixed([(Gain, 1.0)])).unwrap())
  for _ in 0..<100 {
    ignore(level())
  }
  pool.update_follows(1L, 2L)
  assert_true((level() / full - 1.0).abs() < 0.000001)
}

///|
fn fixed(
  pairs : Array[(@control.Control, Double)],
) -> Map[@control.Control, Double] {
  Map(pairs)
}

///|
/// Gain `onset` at the onset, then t = num / den while the note sounds.
struct GainRamp {
  onset : Double
}

///|
impl @control.ControlSource for GainRamp with fn value(self, key) {
  match key {
    Gain => @control.ControlValue::of(self.onset)
    _ => @control.ControlValue::absent()
  }
}

///|
impl @control.ControlSource for GainRamp with fn reader(_, key) {
  match key {
    Gain =>
      Some((num, den) => {
        @control.ControlValue::of(num.to_double() / den.to_double())
      })
    _ => None
  }
}

///|
/// The first block a voice plays after replaying sample 0 of `store`, which
/// held `first` while an earlier voice played two blocks and now holds
/// `second`. `steal` starts the new note on the sounding slot; otherwise the
/// earlier voice is killed first, so its idle graph is reset and reused.
fn sample_voice_restart(
  steal~ : Bool,
) -> (Array[Double], Double, @dsp.SampleRegistrationError?) raise {
  let first = FixedArray::makei(16, index => {
    Float::from_double(1.0 - index.to_double() / 16.0)
  })
  let second = FixedArray::makei(16, index => {
    Float::from_double(-(index + 1).to_double() / 16.0)
  })
  let store = @dsp.SampleStore(entries=1, max_length=16, capacity=32)
  assert_eq(store.register(0, first, root_pitch=60.0), None)
  let ctx = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          (
            "sampleplayer",
            DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
          ),
          ("out", DspNode::output("sampleplayer")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::SampleNumber,
          node="sampleplayer",
          param=GraphParam::Number,
        ),
      ],
    ),
    ctx,
    max_voices=1,
  )
  let play = fixed([(SampleNumber, 0.0)])
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  // The pool mixes into its outputs, so each block starts from silence.
  let render = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  }
  let earlier = start(pool, play).unwrap()
  render()
  // The pan law's gain on the left channel, from the first sample, 1.0.
  let gain = left.get(0)
  render()
  assert_eq(store.register(0, second, root_pitch=60.0), None)
  if !steal {
    assert_true(pool.kill(earlier) is None)
  }
  let later = start(pool, play).unwrap()
  render()
  assert_true(pool.voice_state(later) is @voice.VoiceState::Active)
  let expected = Array::makei(4, index => second[index] * gain)
  // No sounding voice plays `first` now, so a scan frees its memory for a
  // third waveform.
  store.begin_scan()
  pool.mark_samples()
  store.end_scan()
  let third = store.register(0, first, root_pitch=60.0)
  (
    Array::makei(4, index => (left.get(index) - expected[index]).to_double()),
    gain.to_double(),
    third,
  )
}

///|
test "a reused voice plays its sample from the start of the current waveform" {
  for steal in [false, true] {
    let (errors, gain, third) = sample_voice_restart(steal~)
    assert_true(gain > 0.5)
    assert_eq(third, None, msg="steal=\{steal}")
    for error in errors {
      assert_eq(error, 0.0)
    }
  }
}

///|
/// Begin, end, speed and gain all vary while the note sounds.
struct SliceRamp {}

///|
impl @control.ControlSource for SliceRamp with fn value(_, key) {
  match key {
    Begin => @control.ControlValue::of(0.25)
    End => @control.ControlValue::of(0.75)
    Speed | Gain => @control.ControlValue::of(1.0)
    _ => @control.ControlValue::absent()
  }
}

///|
impl @control.ControlSource for SliceRamp with fn reader(_, key) {
  match key {
    Begin | End | Speed | Gain =>
      Some((num, den) => {
        @control.ControlValue::of(num.to_double() / den.to_double())
      })
    _ => None
  }
}

///|
test "controls fixed at onset get no follower; speed and gain follow" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          (
            "sampleplayer",
            DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
          ),
          ("out", DspNode::output("sampleplayer")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::Speed,
          node="sampleplayer",
          param=GraphParam::Speed,
        ),
        ControlBinding::graph(
          key=@control.Control::Begin,
          node="sampleplayer",
          param=GraphParam::Begin,
        ),
        ControlBinding::graph(
          key=@control.Control::End,
          node="sampleplayer",
          param=GraphParam::End,
        ),
        @voice.VoiceParam::Gain.binding(@control.Control::Gain),
      ],
    ),
    ctx,
    max_voices=1,
  )
  let handle = start(pool, SliceRamp::{ }).unwrap()
  let followed = []
  while pool.followed_key(handle, followed.length()) is Some(key) {
    assert_true(pool.followed_reader(handle, followed.length()) is Some(_))
    followed.push(key)
  }
  assert_eq(followed, [@control.Control::Speed, Gain])
}

///|
test "a scan finds the sample of a releasing voice, and not of a finished one" {
  let waveform = FixedArray::make(4800, Float::from_double(0.5))
  let store = @dsp.SampleStore(entries=1, max_length=4800, capacity=9600)
  assert_eq(store.register(0, waveform, root_pitch=60.0), None)
  let ctx = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          (
            "sampleplayer",
            DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
          ),
          (
            "env",
            DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001),
          ),
          (
            "amp",
            DspNode::envelope_gain(
              input="sampleplayer",
              envelope="env",
              amount=1.0,
            ),
          ),
          ("out", DspNode::output("amp")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::SampleNumber,
          node="sampleplayer",
          param=GraphParam::Number,
        ),
        ControlBinding::gate(key=Gate, node="env"),
      ],
    ),
    ctx,
    max_voices=2,
  )
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let voice = start(pool, fixed([(SampleNumber, 0.0)])).unwrap()
  pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  assert_eq(store.register(0, waveform, root_pitch=60.0), None)
  let scan = () => {
    store.begin_scan()
    pool.mark_samples()
    store.end_scan()
  }
  // The sounding voice plays the first waveform, 4,796 samples from its end,
  // and keeps it through its release.
  assert_true(pool.note_off(voice) is None)
  pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  assert_true(pool.voice_state(voice) is @voice.VoiceState::Releasing)
  scan()
  assert_eq(
    store.register(0, waveform, root_pitch=60.0),
    Some(@dsp.SampleRegistrationError::Limit(Memory)),
  )
  for _ in 0..<100 {
    pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  }
  // Idle, with a free slot beside it, the voice plays nothing.
  assert_true(pool.voice_state(voice) is @voice.VoiceState::Idle)
  scan()
  assert_eq(store.register(0, waveform, root_pitch=60.0), None)
}

///|
test "one follower sets every target its key binds, each at its scale" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  // Two gains in series, both following Lpf: the second at twice the value.
  let pool = @voice.VoicePool(
    BoundTemplate::of(
      AnalyzedGraph::analyze(
        GraphDocument::of([
          ("level", DspNode::constant(1.0)),
          (
            "env",
            DspNode::adsr(
              attack=0.00001,
              decay=0.00001,
              sustain=1.0,
              release=1.0,
            ),
          ),
          (
            "amp",
            DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
          ),
          ("gain", DspNode::gain("amp", 1.0)),
          ("gain2", DspNode::gain("gain", 1.0)),
          ("out", DspNode::output("gain2")),
        ]),
      ),
      [
        ControlBinding::graph(
          key=@control.Control::Lpf,
          node="gain",
          param=GraphParam::Amount,
        ),
        ControlBinding::graph(
          key=@control.Control::Lpf,
          node="gain2",
          param=GraphParam::Amount,
          scale=2.0,
        ),
        ControlBinding::gate(key=Gate, node="env"),
      ],
    ),
    ctx,
    max_voices=1,
  )
  assert_eq(pool.bindings(Lpf).map(b => b.length()), Some(2))
  let left = AudioBuffer::filled(4)
  let right = AudioBuffer::filled(4)
  let level = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
    left.get(3)
  }
  let handle = start(pool, LpfBus::{ }).unwrap()
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  // One follower for the key, however many targets it binds.
  assert_eq(pool.followed_key(handle, 0), Some(@control.Control::Lpf))
  assert_true(pool.followed_key(handle, 1) is None)
  assert_true(pool.followed_key(handle, -1) is None)
  assert_true(pool.followed_reader(handle, 0) is Some(_))
  assert_true(pool.followed_reader(handle, 1) is None)
  assert_true(pool.followed_reader(handle, -1) is None)
  pool.update_follows(0L, 1L)
  // 0.25 × 0.5: only the first target would give 0.25, only the second 0.5.
  assert_true((level() / full - 0.125).abs() < 0.000001)
  // A killed voice follows nothing.
  assert_true(pool.kill(handle) is None)
  assert_true(pool.followed_key(handle, 0) is None)
  assert_true(pool.followed_reader(handle, 0) is None)
}

///|
/// No value at the onset, then Lpf 0.25 while the note sounds.
struct LpfBus {}

///|
impl @control.ControlSource for LpfBus with fn value(_, _) {
  @control.ControlValue::absent()
}

///|
impl @control.ControlSource for LpfBus with fn reader(_, key) {
  match key {
    Lpf => Some((_, _) => @control.ControlValue::of(0.25))
    _ => None
  }
}

///|
/// A pool of one voice whose note holds a level of 1 until its gate closes,
/// then falls silent within one block.
fn held_level_pool(
  ctx : DspContext,
) -> (@voice.VoicePool, BoundTemplate[@control.Control]) raise {
  let template = gated(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("level", DspNode::constant(1.0)),
        (
          "env",
          DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001),
        ),
        ("amp", DspNode::mul("level", "env")),
        ("out", DspNode::output("amp")),
      ]),
    ),
    [
      ControlBinding::graph(
        key=@control.Control::Gain,
        node="level",
        param=Value,
      ),
    ],
  )
  (@voice.VoicePool(template, ctx, max_voices=1), template)
}

///|
test "staged voice controls that write the template's gate slot are refused and the voice holds" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let left = AudioBuffer::filled(8)
  let right = AudioBuffer::filled(8)
  for closing in [0.0, 1.0] {
    let (pool, template) = held_level_pool(ctx)
    let handle = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
    pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
    let batch = @graph.ControlBatch(2)
    batch.push(template.slot(Gain).unwrap(), 0.5)
    batch.push(template.slot(Gate).unwrap(), closing)
    assert_true(pool.apply_voice_controls(handle, batch) is Some(Graph))
    @debug.assert_eq(
      pool.last_rejection(),
      Some(Graph(UnknownKey(@control.Control::Gate, entry=Some(1)))),
    )
    ignore(pool.note_off(@voice.NoteStart().handle()))
    let selection = @voice.VoiceSelection(pool)
    assert_true(selection.push(handle) is None)
    assert_true(selection.apply(batch) is Some(Graph))
    @debug.assert_eq(
      pool.last_rejection(),
      Some(Graph(UnknownKey(@control.Control::Gate, entry=Some(1)))),
    )
    for _ in 0..<4 {
      left.fill(0.0)
      right.fill(0.0)
      pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
    }
    assert_true(pool.voice_state(handle) is Active)
    let centre = @dsp.pan_left_gain(@dsp.PanPosition(0.0))
    assert_true(left.all(x => (x - centre).abs() < 0.000001))
  }
}

///|
test "a chosen voice that stops sounding before its selection applies is refused, and no chosen voice changes" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let template = gated(
    AnalyzedGraph::analyze(
      GraphDocument::of([
        ("level", DspNode::constant(1.0)),
        (
          "env",
          DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001),
        ),
        ("amp", DspNode::mul("level", "env")),
        ("out", DspNode::output("amp")),
      ]),
    ),
    [
      ControlBinding::graph(
        key=@control.Control::Gain,
        node="level",
        param=Value,
      ),
    ],
  )
  let pool = @voice.VoicePool(template, ctx, max_voices=2)
  let kept = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
  let killed = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
  let selection = @voice.VoiceSelection(pool)
  assert_true(selection.push(kept) is None)
  assert_true(selection.push(killed) is None)
  assert_true(selection.push(kept) is None)
  @debug.assert_eq(selection.length(), 2)
  assert_true(pool.kill(killed) is None)
  let batch = @graph.ControlBatch(1)
  batch.push(pool.slot(Gain).unwrap(), 0.5)
  assert_true(selection.apply(batch) is Some(InvalidVoiceHandle))
  @debug.assert_eq(pool.last_rejection(), Some(InvalidVoiceHandle(killed)))
  let left = AudioBuffer::filled(8)
  let right = AudioBuffer::filled(8)
  pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  let centre = @dsp.pan_left_gain(@dsp.PanPosition(0.0))
  assert_true(left.all(x => (x - centre).abs() < 0.000001))
  selection.clear()
  @debug.assert_eq(selection.length(), 0)
  assert_true(selection.push(killed) is Some(InvalidVoiceHandle))
  assert_true(selection.push(kept) is None)
  assert_true(selection.apply(batch) is None)
  left.fill(0.0)
  pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  assert_true(left.all(x => (x - 0.5 * centre).abs() < 0.000001))
}

///|
test "a note start no note has written names no voice of any pool" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let pool = held_level_pool(ctx).0
  let unstarted = @voice.NoteStart().handle()
  assert_true(
    start(pool, Map::from_array([(@control.Control::Gain, 1.0)])) is Some(_),
  )
  assert_true(pool.voice_state(unstarted) is Idle)
  assert_true(pool.note_off(unstarted) is Some(InvalidVoiceHandle))
  assert_true(pool.kill(unstarted) is Some(InvalidVoiceHandle))
  assert_true(
    @voice.VoiceSelection(pool).push(unstarted) is Some(InvalidVoiceHandle),
  )
  assert_true(pool.followed_key(unstarted, 0) is None)
  @debug.assert_eq(pool.active_voice_count(), 1)
}

///|
test "VoicePool::process and process_with_send guard oversized block sizes without panicking" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=8)
  let oversized = DspContext(sample_rate=SampleRate(48000.0), block_size=32)
  let nodes = GraphDocument::of([
    ("level", DspNode::constant(0.5)),
    ("out", DspNode::output("level")),
  ])
  let pool = unbound_pool(AnalyzedGraph::analyze(nodes), ctx, max_voices=2)
  let handle = start(pool, fixed([])).unwrap()
  let left = AudioBuffer::filled(32)
  let right = AudioBuffer::filled(32)
  let send_left = AudioBuffer::filled(32)
  let send_right = AudioBuffer::filled(32)
  pool.process(oversized, output=@dsp.StereoBuffer(left~, right~))
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  @debug.assert_eq(pool.last_sanitized_count(), 0)
  assert_true(left.all(x => x == 0.0))
  assert_true(right.all(x => x == 0.0))
  pool.process(
    oversized,
    output=@dsp.StereoBuffer(left~, right~),
    reverb_send=@dsp.StereoBuffer(left=send_left, right=send_right),
  )
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  @debug.assert_eq(pool.last_sanitized_count(), 0)
  assert_true(left.all(x => x == 0.0))
  assert_true(right.all(x => x == 0.0))
  assert_true(send_left.all(x => x == 0.0))
  assert_true(send_right.all(x => x == 0.0))
  // Subsequent normal-sized block still renders the active voice.
  let normal_left = AudioBuffer::filled(8)
  let normal_right = AudioBuffer::filled(8)
  pool.process(
    ctx,
    output=@dsp.StereoBuffer(left=normal_left, right=normal_right),
  )
  let expected = @dsp.pan_left_gain(@dsp.PanPosition(0.0)) * 0.5
  assert_true(normal_left.all(x => (x - expected).abs() < 0.000001))
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
}

///|
test "zero-length block does not reclaim active non-ADSR or delay-tail voices" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let zero_ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=0)
  // 1. Non-ADSR voice stays Active across a zero-length block.
  let const_nodes = GraphDocument::of([
    ("level", DspNode::constant(0.5)),
    ("out", DspNode::output("level")),
  ])
  let const_pool = unbound_pool(
    AnalyzedGraph::analyze(const_nodes),
    ctx,
    max_voices=1,
  )
  let const_handle = start(const_pool, fixed([])).unwrap()
  let left = AudioBuffer::filled(16)
  let right = AudioBuffer::filled(16)
  let send_left = AudioBuffer::filled(16)
  let send_right = AudioBuffer::filled(16)
  const_pool.process(zero_ctx, output=@dsp.StereoBuffer(left~, right~))
  assert_true(const_pool.voice_state(const_handle) is @voice.VoiceState::Active)
  const_pool.process(
    zero_ctx,
    output=@dsp.StereoBuffer(left~, right~),
    reverb_send=@dsp.StereoBuffer(left=send_left, right=send_right),
  )
  assert_true(const_pool.voice_state(const_handle) is @voice.VoiceState::Active)
  // 2. Delay-tail voice whose ADSR is already Idle stays Releasing across a zero-length block.
  let delay_nodes = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)),
    ("amp", DspNode::mul("osc", "env")),
    (
      "delay",
      DspNode::delay(
        input="amp",
        max_delay=0.1,
        delay=16.0 / 48000.0,
        feedback=0.9,
      ),
    ),
    ("out", DspNode::output("delay")),
  ])
  let delay_pool = unbound_pool(
    AnalyzedGraph::analyze(delay_nodes),
    ctx,
    max_voices=1,
  )
  let delay_handle = start(delay_pool, fixed([])).unwrap()
  delay_pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  assert_true(delay_pool.note_off(delay_handle) is None)
  left.fill(0.0)
  right.fill(0.0)
  delay_pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
  assert_true(
    delay_pool.voice_state(delay_handle) is @voice.VoiceState::Releasing,
  )
  // Zero-length block must not falsely reclaim the ringing delay tail.
  delay_pool.process(zero_ctx, output=@dsp.StereoBuffer(left~, right~))
  assert_true(
    delay_pool.voice_state(delay_handle) is @voice.VoiceState::Releasing,
  )
  // 3. Direct Dsp::is_voice_finished returns false after a zero-length block.
  let compiled = Dsp::compile(
    gated(AnalyzedGraph::analyze(delay_nodes), []),
    ctx,
  )
  ignore(compiled.set(Gate, 1.0))
  compiled.process(ctx)
  ignore(compiled.set(Gate, 0.0))
  compiled.process(ctx)
  assert_true(!compiled.is_voice_finished())
  compiled.process(zero_ctx)
  assert_true(!compiled.is_voice_finished())
}

///|
test "VoicePool::process_with_sends scales reverb and delay sends independently" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("c", DspNode::constant(0.5)),
    ("out", DspNode::output("c")),
  ])
  let template = BoundTemplate::of(AnalyzedGraph::analyze(nodes), [
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::Send.binding(@control.Control::Room),
    @voice.VoiceParam::DelaySend.binding(@control.Control::Delay),
  ])
  let pool = @voice.VoicePool(template, ctx, max_voices=2)
  ignore(start(pool, fixed([(Room, 0.25), (Delay, 0.6)])).unwrap())
  let left = AudioBuffer::filled(16)
  let right = AudioBuffer::filled(16)
  let send_left = AudioBuffer::filled(16)
  let send_right = AudioBuffer::filled(16)
  let delay_left = AudioBuffer::filled(16)
  let delay_right = AudioBuffer::filled(16)
  pool.process(
    ctx,
    output=@dsp.StereoBuffer(left~, right~),
    reverb_send=@dsp.StereoBuffer(left=send_left, right=send_right),
    delay_send=@dsp.StereoBuffer(left=delay_left, right=delay_right),
  )
  for i in 0..<16 {
    let l = left.get(i).to_double()
    let r = right.get(i).to_double()
    assert_true(l > 0.1)
    assert_true((send_left.get(i).to_double() - l * 0.25).abs() < 1.0e-5)
    assert_true((send_right.get(i).to_double() - r * 0.25).abs() < 1.0e-5)
    assert_true((delay_left.get(i).to_double() - l * 0.6).abs() < 1.0e-5)
    assert_true((delay_right.get(i).to_double() - r * 0.6).abs() < 1.0e-5)
  }
}

///|
test "VoicePool::process writes delay_send even when reverb_send is omitted" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let nodes = GraphDocument::of([
    ("c", DspNode::constant(0.5)),
    ("out", DspNode::output("c")),
  ])
  let template = BoundTemplate::of(AnalyzedGraph::analyze(nodes), [
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::DelaySend.binding(@control.Control::Delay),
  ])
  let pool = @voice.VoicePool(template, ctx, max_voices=2)
  ignore(start(pool, fixed([(Delay, 0.6)])).unwrap())
  let output = ctx.make_stereo_buffer()
  let delay_send = ctx.make_stereo_buffer()
  pool.process(ctx, output~, delay_send~)
  for i in 0..<16 {
    let l = output.left().get(i).to_double()
    let r = output.right().get(i).to_double()
    assert_true(l > 0.1)
    assert_true((delay_send.left().get(i).to_double() - l * 0.6).abs() < 1.0e-5)
    assert_true(
      (delay_send.right().get(i).to_double() - r * 0.6).abs() < 1.0e-5,
    )
  }
}
