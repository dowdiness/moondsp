///|
using @dsp {type DspContext, type Waveform}

///|
using @graph {
  type AudioPatch,
  type Patch,
  type Binding,
  type Node,
  type NodeParam,
}

///|
/// `graph` with no control bindings.
fn unbound(graph : Patch[Unit]) -> Patch[@control.Control] raise {
  graph.with_controls([])
}

///|
/// `graph` with `bindings`, and every envelope its output reaches gated by
/// `Gate`.
fn gated(
  graph : Patch[Unit],
  bindings : Array[Binding[@control.Control]],
) -> Patch[@control.Control] raise {
  let all = bindings.copy()
  for node in graph.adsr_nodes() {
    all.push(Binding::gate(key=@control.Control::Gate, node~))
  }
  graph.with_controls(all)
}

///|
/// The voice frame, `Gain`, `Pan` and `Room` on gain, pan and send.
fn frame_bindings() -> Array[Binding[@control.Control]] {
  [
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::ReverbSend.binding(@control.Control::Room),
  ]
}

///|
/// A pool of `graph` whose notes gate every envelope it reaches, with the
/// voice frame bound.
fn unbound_pool(
  graph : Patch[Unit],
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
  let start = @voice.StartedNote()
  match pool.note_on(controls, into=start) {
    Applied => Some(start.handle())
    _ => None
  }
}

///|
test "voice gain is validated as Double and multiplied with pan as Float" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=1)
  let pool = unbound_pool(
    Patch([("one", Node::constant(1.0)), ("out", Node::output("one"))]),
    ctx,
    max_voices=1,
  )
  let handle = start(pool, fixed([(Gain, 0.1)])).unwrap()
  let output = @dsp.StereoBuffer::filled(1)
  let left = output.left()
  let right = output.right()
  pool.process(output=output.mut_view())
  let centre = @dsp.PanPosition(0.0)
  assert_eq(left.get(0), Float::from_double(0.1) * @dsp.pan_left_gain(centre))
  assert_eq(right.get(0), Float::from_double(0.1) * @dsp.pan_right_gain(centre))
  // The two adjacent Double controls straddle Float's overflow midpoint.
  let last_finite = 0x1.fffffefffffffp127
  assert_eq(pool.set(handle, Gain, last_finite), Applied)
  assert_true(pool.set(handle, Gain, 0x1.ffffffp127) is PatchRejected)
  assert_eq(pool.set(handle, Pan, -1.0), Applied)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(output=output.mut_view())
  assert_eq(left.get(0), Float::from_double(last_finite))
  assert_eq(right.get(0), 0.0)
  assert_eq(pool.last_sanitized_count(), 0)
}

///|
test "is_voice_finished returns false during active envelope" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = Patch([
    ("osc", Node::oscillator(Waveform::Sine, 440.0)),
    ("env", Node::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05)),
    ("amp", Node::mul("osc", "env")),
    ("out", Node::output("amp")),
  ])
  let compiled = AudioPatch(gated(nodes, []), ctx)
  ignore(compiled.set_gate(Gate, true))
  compiled.process()
  assert_true(!compiled.has_finished())
}

///|
test "is_voice_finished returns true after envelope completes release" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let nodes = Patch([
    ("osc", Node::oscillator(Waveform::Sine, 100.0)),
    ("env", Node::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001)),
    ("amp", Node::mul("osc", "env")),
    ("out", Node::output("amp")),
  ])
  let compiled = AudioPatch(gated(nodes, []), ctx)
  ignore(compiled.set_gate(Gate, true))
  compiled.process()
  ignore(compiled.set_gate(Gate, false))
  for i = 0; i < 10; i = i + 1 {
    compiled.process()
  }
  assert_true(compiled.has_finished())
}

///|
test "is_voice_finished returns true for graph with no ADSR when output is silent" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let nodes = Patch([
    ("level", Node::constant(0.0)),
    ("out", Node::output("level")),
  ])
  let compiled = AudioPatch(unbound(nodes), ctx)
  compiled.process()
  assert_true(compiled.has_finished())
}

///|
test "voice pools refuse stereo templates and keep their own" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let stereo = unbound(
    Patch([
      ("level", Node::constant(0.25)),
      ("pan", Node::pan("level", 0.0)),
      ("out", Node::output("pan")),
    ]),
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
    Patch([("level", Node::constant(0.25)), ("out", Node::output("level"))]),
  )
  let pool = @voice.VoicePool(mono, ctx, max_voices=1)
  let replaced : Result[Unit, @voice.VoicePoolError] = Ok(
    pool.set_patch(stereo),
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
  let output = @dsp.StereoBuffer::filled(4)
  let left = output.left()
  pool.process(output=output.mut_view())
  let centre = @dsp.pan_left_gain(@dsp.PanPosition(0.0)) * 0.25
  assert_true(left.all(x => (x - centre).abs() < 0.000001))
}

///|
test "is_voice_finished returns false when delay tail is audible" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let nodes = Patch([
    ("osc", Node::oscillator(Waveform::Sine, 440.0)),
    ("env", Node::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)),
    ("amp", Node::mul("osc", "env")),
    (
      "delay",
      Node::delay(
        input="amp",
        max_delay=0.1,
        delay=16.0 / 48000.0,
        feedback=0.9,
      ),
    ),
    ("out", Node::output("delay")),
  ])
  let compiled = AudioPatch(gated(nodes, []), ctx)
  ignore(compiled.set_gate(Gate, true))
  compiled.process()
  ignore(compiled.set_gate(Gate, false))
  compiled.process()
  assert_true(!compiled.has_finished())
}

///|
test "drum template sd: noise envelope decays to silence via envelope_gain" {
  // Exact sd_template from browser_scheduler: noise → biquad → adsr → envelope_gain → output
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let nodes = Patch([
    ("noise", Node::noise(12345U)),
    (
      "filter",
      Node::biquad(
        input="noise",
        mode=@dsp.BiquadMode::BandPass,
        cutoff_hz=800.0,
        q=2.0,
      ),
    ),
    ("env", Node::adsr(attack=0.001, decay=0.08, sustain=0.0, release=0.05)),
    ("amp", Node::envelope_gain(input="filter", envelope="env", level=1.0)),
    ("out", Node::output("amp")),
  ])
  let pool = unbound_pool(nodes, ctx, max_voices=4)
  let handle = start(pool, fixed([])).unwrap()
  // First block: should have non-zero output (attack/decay phase)
  let output1 = @dsp.StereoBuffer::filled(128)
  let left1 = output1.left()
  pool.process(output=output1.mut_view())
  let has_nonzero = for i in 0..<128 {
    if left1.get(i).abs() > 0.001 {
      break true
    }
  } nobreak {
    false
  }
  assert_true(has_nonzero)
  // After note_off + several blocks, output should decay to silence
  assert_true(pool.note_off(handle) is Applied)
  for j = 0; j < 50; j = j + 1 {
    let output = @dsp.StereoBuffer::filled(128)
    pool.process(output=output.mut_view())
  }
  // Voice should be reclaimed (Idle) — envelope finished
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Idle)
}

///|
test "a held note sustains at full level until its gate ends" {
  let template = Patch([
    ("level", Node::constant(1.0)),
    ("env", Node::adsr(attack=0.01, decay=0.01, sustain=0.5, release=0.1)),
    ("amp", Node::envelope_gain(input="level", envelope="env", level=1.0)),
    ("out", Node::output("amp")),
  ])
  let bindings = template.with_controls([
    Binding::param(
      key=@control.Control::Attack,
      node="env",
      param=NodeParam::Attack,
    ),
    Binding::param(key=Decay, node="env", param=NodeParam::Decay),
    Binding::param(key=Sustain, node="env", param=NodeParam::Sustain),
    Binding::param(key=Release, node="env", param=NodeParam::Release),
    Binding::gate(key=Gate, node="env"),
  ])
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=100)
  fn level(controls : Map[@control.Control, Double]) -> Double raise {
    let pool = @voice.VoicePool(bindings, ctx, max_voices=1)
    ignore(start(pool, controls).unwrap())
    let output = @dsp.StereoBuffer::filled(100)
    let left = output.left()
    let right = output.right()
    for _ in 0..<3 {
      left.fill(0.0)
      right.fill(0.0)
      pool.process(output=output.mut_view())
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
    Patch([
      ("level", Node::constant(1.0)),
      (
        "env",
        Node::adsr(attack=0.00001, decay=0.00001, sustain=1.0, release=1.0),
      ),
      ("amp", Node::envelope_gain(input="level", envelope="env", level=1.0)),
      ("out", Node::output("amp")),
    ]).with_controls([
      @voice.VoiceParam::Gain.binding(@control.Control::Gain),
      Binding::gate(key=Gate, node="env"),
    ]),
    ctx,
    max_voices=1,
  )
  let output = @dsp.StereoBuffer::filled(4)
  let left = output.left()
  let right = output.right()
  let level = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    left.get(3)
  }
  // gain follows t = num / den (`GainRamp`).
  let first = start(pool, GainRamp::{ onset: 1.0, }).unwrap()
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  assert_true(pool.note_off(first) is Applied)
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
  let store = @dsp.SampleStore(
    max_entries=1,
    max_samples_per_entry=16,
    total_sample_capacity=32,
  )
  assert_eq(store.register(id=0, first, root_pitch=60.0), None)
  let ctx = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let pool = @voice.VoicePool(
    Patch([
      ("sampleplayer", Node::sample_player(number=0.0, pitch=60.0, speed=1.0)),
      ("out", Node::output("sampleplayer")),
    ]).with_controls([
      Binding::param(
        key=@control.Control::SampleNumber,
        node="sampleplayer",
        param=NodeParam::Sample,
      ),
    ]),
    ctx,
    max_voices=1,
  )
  let play = fixed([(SampleNumber, 0.0)])
  let output = @dsp.StereoBuffer::filled(4)
  let left = output.left()
  let right = output.right()
  // The pool mixes into its outputs, so each block starts from silence.
  let render = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
  }
  let earlier = start(pool, play).unwrap()
  render()
  // The pan law's gain on the left channel, from the first sample, 1.0.
  let gain = left.get(0)
  render()
  assert_eq(store.register(id=0, second, root_pitch=60.0), None)
  if !steal {
    assert_true(pool.silence_voice(earlier) is Applied)
  }
  let later = start(pool, play).unwrap()
  render()
  assert_true(pool.voice_state(later) is @voice.VoiceState::Active)
  let expected = Array::makei(4, index => second[index] * gain)
  // No sounding voice plays `first` now, so a scan frees its memory for a
  // third waveform.
  store.scan(() => pool.mark_samples())
  let third = store.register(id=0, first, root_pitch=60.0)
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
    Patch([
      ("sampleplayer", Node::sample_player(number=0.0, pitch=60.0, speed=1.0)),
      ("out", Node::output("sampleplayer")),
    ]).with_controls([
      Binding::param(
        key=@control.Control::Speed,
        node="sampleplayer",
        param=NodeParam::Speed,
      ),
      Binding::param(
        key=@control.Control::Begin,
        node="sampleplayer",
        param=NodeParam::Begin,
      ),
      Binding::param(
        key=@control.Control::End,
        node="sampleplayer",
        param=NodeParam::End,
      ),
      @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    ]),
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
  let store = @dsp.SampleStore(
    max_entries=1,
    max_samples_per_entry=4800,
    total_sample_capacity=9600,
  )
  assert_eq(store.register(id=0, waveform, root_pitch=60.0), None)
  let ctx = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let pool = @voice.VoicePool(
    Patch([
      ("sampleplayer", Node::sample_player(number=0.0, pitch=60.0, speed=1.0)),
      ("env", Node::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001)),
      (
        "amp",
        Node::envelope_gain(input="sampleplayer", envelope="env", level=1.0),
      ),
      ("out", Node::output("amp")),
    ]).with_controls([
      Binding::param(
        key=@control.Control::SampleNumber,
        node="sampleplayer",
        param=NodeParam::Sample,
      ),
      Binding::gate(key=Gate, node="env"),
    ]),
    ctx,
    max_voices=2,
  )
  let output = @dsp.StereoBuffer::filled(4)
  let voice = start(pool, fixed([(SampleNumber, 0.0)])).unwrap()
  pool.process(output=output.mut_view())
  assert_eq(store.register(id=0, waveform, root_pitch=60.0), None)
  let scan = () => store.scan(() => pool.mark_samples())
  // The sounding voice plays the first waveform, 4,796 samples from its end,
  // and keeps it through its release.
  assert_true(pool.note_off(voice) is Applied)
  pool.process(output=output.mut_view())
  assert_true(pool.voice_state(voice) is @voice.VoiceState::Releasing)
  scan()
  assert_eq(
    store.register(id=0, waveform, root_pitch=60.0),
    Some(@dsp.SampleRegistrationError::Limit(Memory)),
  )
  for _ in 0..<100 {
    pool.process(output=output.mut_view())
  }
  // Idle, with a free slot beside it, the voice plays nothing.
  assert_true(pool.voice_state(voice) is @voice.VoiceState::Idle)
  scan()
  assert_eq(store.register(id=0, waveform, root_pitch=60.0), None)
}

///|
test "one follower sets every target its key binds, each at its scale" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  // Two gains in series, both following Lpf: the second at twice the value.
  let pool = @voice.VoicePool(
    Patch([
      ("level", Node::constant(1.0)),
      (
        "env",
        Node::adsr(attack=0.00001, decay=0.00001, sustain=1.0, release=1.0),
      ),
      ("amp", Node::envelope_gain(input="level", envelope="env", level=1.0)),
      ("gain", Node::gain("amp", 1.0)),
      ("gain2", Node::gain("gain", 1.0)),
      ("out", Node::output("gain2")),
    ]).with_controls([
      Binding::param(
        key=@control.Control::Lpf,
        node="gain",
        param=NodeParam::Gain,
      ),
      Binding::param(
        key=@control.Control::Lpf,
        node="gain2",
        param=NodeParam::Gain,
        scale=2.0,
      ),
      Binding::gate(key=Gate, node="env"),
    ]),
    ctx,
    max_voices=1,
  )
  assert_eq(pool.bindings(Lpf).map(b => b.length()), Some(2))
  let output = @dsp.StereoBuffer::filled(4)
  let left = output.left()
  let right = output.right()
  let level = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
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
  assert_true(pool.silence_voice(handle) is Applied)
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
) -> (@voice.VoicePool, Patch[@control.Control]) raise {
  let template = gated(
    Patch([
      ("level", Node::constant(1.0)),
      ("env", Node::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001)),
      ("amp", Node::mul("level", "env")),
      ("out", Node::output("amp")),
    ]),
    [Binding::param(key=@control.Control::Gain, node="level", param=Value)],
  )
  (@voice.VoicePool(template, ctx, max_voices=1), template)
}

///|
test "staged voice controls that write the template's gate slot are refused and the voice holds" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let output = @dsp.StereoBuffer::filled(8)
  let left = output.left()
  let right = output.right()
  for closing in [0.0, 1.0] {
    let (pool, template) = held_level_pool(ctx)
    let handle = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
    pool.process(output=output.mut_view())
    let batch = @graph.ControlUpdate(capacity=2)
    ignore(batch.set(template.control(Gain).unwrap(), 0.5))
    ignore(batch.set_gate(template.gate_control(Gate).unwrap(), closing == 1.0))
    assert_true(pool.apply(handle, batch) is PatchRejected)
    @debug.assert_eq(
      pool.last_rejection(),
      Some(Patch(UnknownKey(@control.Control::Gate, entry=Some(1)))),
    )
    ignore(pool.note_off(@voice.StartedNote().handle()))
    let selection = @voice.VoiceSelection(pool)
    assert_true(selection.push(handle) is Applied)
    assert_true(selection.apply(batch) is PatchRejected)
    @debug.assert_eq(
      pool.last_rejection(),
      Some(Patch(UnknownKey(@control.Control::Gate, entry=Some(1)))),
    )
    for _ in 0..<4 {
      left.fill(0.0)
      right.fill(0.0)
      pool.process(output=output.mut_view())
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
    Patch([
      ("level", Node::constant(1.0)),
      ("env", Node::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.001)),
      ("amp", Node::mul("level", "env")),
      ("out", Node::output("amp")),
    ]),
    [Binding::param(key=@control.Control::Gain, node="level", param=Value)],
  )
  let pool = @voice.VoicePool(template, ctx, max_voices=2)
  let kept = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
  let killed = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
  let selection = @voice.VoiceSelection(pool)
  assert_true(selection.push(kept) is Applied)
  assert_true(selection.push(killed) is Applied)
  assert_true(selection.push(kept) is Applied)
  @debug.assert_eq(selection.length(), 2)
  assert_true(pool.silence_voice(killed) is Applied)
  let batch = @graph.ControlUpdate(capacity=1)
  ignore(batch.set(pool.control(Gain).unwrap(), 0.5))
  assert_true(selection.apply(batch) is InvalidVoiceHandle)
  @debug.assert_eq(pool.last_rejection(), Some(InvalidVoiceHandle(killed)))
  let output = @dsp.StereoBuffer::filled(8)
  let left = output.left()
  pool.process(output=output.mut_view())
  let centre = @dsp.pan_left_gain(@dsp.PanPosition(0.0))
  assert_true(left.all(x => (x - centre).abs() < 0.000001))
  selection.clear()
  @debug.assert_eq(selection.length(), 0)
  assert_true(selection.push(killed) is InvalidVoiceHandle)
  assert_true(selection.push(kept) is Applied)
  assert_true(selection.apply(batch) is Applied)
  left.fill(0.0)
  pool.process(output=output.mut_view())
  assert_true(left.all(x => (x - 0.5 * centre).abs() < 0.000001))
}

///|
test "a note start no note has written names no voice of any pool" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let pool = held_level_pool(ctx).0
  let unstarted = @voice.StartedNote().handle()
  assert_true(
    start(pool, Map::from_array([(@control.Control::Gain, 1.0)])) is Some(_),
  )
  assert_true(pool.voice_state(unstarted) is Idle)
  assert_true(pool.note_off(unstarted) is InvalidVoiceHandle)
  assert_true(pool.silence_voice(unstarted) is InvalidVoiceHandle)
  assert_true(@voice.VoiceSelection(pool).push(unstarted) is InvalidVoiceHandle)
  assert_true(pool.followed_key(unstarted, 0) is None)
  @debug.assert_eq(pool.active_voice_count(), 1)
}

///|
test "VoicePool::process guards oversized block sizes with and without sends" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=8)
  let nodes = Patch([
    ("level", Node::constant(0.5)),
    ("out", Node::output("level")),
  ])
  let pool = unbound_pool(nodes, ctx, max_voices=2)
  let handle = start(pool, fixed([])).unwrap()
  let output = @dsp.StereoBuffer::filled(32)
  let left = output.left()
  let right = output.right()
  let reverb_send = @dsp.StereoBuffer::filled(32)
  let send_left = reverb_send.left()
  let send_right = reverb_send.right()
  pool.process(output=output.mut_view())
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  @debug.assert_eq(pool.last_sanitized_count(), 0)
  assert_true(left.all(x => x == 0.0))
  assert_true(right.all(x => x == 0.0))
  pool.process(output=output.mut_view(), reverb_send=reverb_send.mut_view())
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  @debug.assert_eq(pool.last_sanitized_count(), 0)
  assert_true(left.all(x => x == 0.0))
  assert_true(right.all(x => x == 0.0))
  assert_true(send_left.all(x => x == 0.0))
  assert_true(send_right.all(x => x == 0.0))
  // Subsequent normal-sized block still renders the active voice.
  let normal_output = @dsp.StereoBuffer::filled(8)
  let normal_left = normal_output.left()
  pool.process(output=normal_output.mut_view())
  let expected = @dsp.pan_left_gain(@dsp.PanPosition(0.0)) * 0.5
  assert_true(normal_left.all(x => (x - expected).abs() < 0.000001))
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
}

///|
test "zero-length block does not reclaim active non-ADSR or delay-tail voices" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  // 1. Non-ADSR voice stays Active across a zero-length block.
  let const_nodes = Patch([
    ("level", Node::constant(0.5)),
    ("out", Node::output("level")),
  ])
  let const_pool = unbound_pool(const_nodes, ctx, max_voices=1)
  let const_handle = start(const_pool, fixed([])).unwrap()
  let output = @dsp.StereoBuffer::filled(16)
  let left = output.left()
  let right = output.right()
  let reverb_send = @dsp.StereoBuffer::filled(16)
  const_pool.process(output=output.mut_view(end=0))
  assert_true(const_pool.voice_state(const_handle) is @voice.VoiceState::Active)
  const_pool.process(
    output=output.mut_view(end=0),
    reverb_send=reverb_send.mut_view(end=0),
  )
  assert_true(const_pool.voice_state(const_handle) is @voice.VoiceState::Active)
  // 2. Delay-tail voice whose ADSR is already Idle stays Releasing across a zero-length block.
  let delay_nodes = Patch([
    ("osc", Node::oscillator(Waveform::Sine, 440.0)),
    ("env", Node::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)),
    ("amp", Node::mul("osc", "env")),
    (
      "delay",
      Node::delay(
        input="amp",
        max_delay=0.1,
        delay=16.0 / 48000.0,
        feedback=0.9,
      ),
    ),
    ("out", Node::output("delay")),
  ])
  let delay_pool = unbound_pool(delay_nodes, ctx, max_voices=1)
  let delay_handle = start(delay_pool, fixed([])).unwrap()
  delay_pool.process(output=output.mut_view())
  assert_true(delay_pool.note_off(delay_handle) is Applied)
  left.fill(0.0)
  right.fill(0.0)
  delay_pool.process(output=output.mut_view())
  assert_true(
    delay_pool.voice_state(delay_handle) is @voice.VoiceState::Releasing,
  )
  // Zero-length block must not falsely reclaim the ringing delay tail.
  delay_pool.process(output=output.mut_view(end=0))
  assert_true(
    delay_pool.voice_state(delay_handle) is @voice.VoiceState::Releasing,
  )
  // 3. Direct Dsp::is_voice_finished returns false after a zero-length block.
  let compiled = AudioPatch(gated(delay_nodes, []), ctx)
  ignore(compiled.set_gate(Gate, true))
  compiled.process()
  ignore(compiled.set_gate(Gate, false))
  compiled.process()
  assert_true(!compiled.has_finished())
  compiled.process(frames=0)
  assert_true(!compiled.has_finished())
}

///|
test "VoicePool::process scales reverb_send and delay_send independently" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let nodes = Patch([("c", Node::constant(0.5)), ("out", Node::output("c"))])
  let template = nodes.with_controls([
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::ReverbSend.binding(@control.Control::Room),
    @voice.VoiceParam::DelaySend.binding(@control.Control::Delay),
  ])
  let pool = @voice.VoicePool(template, ctx, max_voices=2)
  ignore(start(pool, fixed([(Room, 0.25), (Delay, 0.6)])).unwrap())
  let output = @dsp.StereoBuffer::filled(16)
  let left = output.left()
  let right = output.right()
  let reverb_send = @dsp.StereoBuffer::filled(16)
  let send_left = reverb_send.left()
  let send_right = reverb_send.right()
  let delay_send = @dsp.StereoBuffer::filled(16)
  let delay_left = delay_send.left()
  let delay_right = delay_send.right()
  pool.process(
    output=output.mut_view(),
    reverb_send=reverb_send.mut_view(),
    delay_send=delay_send.mut_view(),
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
  let nodes = Patch([("c", Node::constant(0.5)), ("out", Node::output("c"))])
  let template = nodes.with_controls([
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::DelaySend.binding(@control.Control::Delay),
  ])
  let pool = @voice.VoicePool(template, ctx, max_voices=2)
  ignore(start(pool, fixed([(Delay, 0.6)])).unwrap())
  let output = ctx.make_stereo_buffer()
  let delay_send = ctx.make_stereo_buffer()
  pool.process(output=output.mut_view(), delay_send=delay_send.mut_view())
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

///|
test "VoicePool::process scales voice output and sends by sidechain duck_envelope" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let nodes = Patch([("c", Node::constant(0.5)), ("out", Node::output("c"))])
  let template = nodes.with_controls([
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::ReverbSend.binding(@control.Control::Room),
    @voice.VoiceParam::Duck.binding(@control.Control::Duck),
  ])
  let dry_pool = @voice.VoicePool(template, ctx, max_voices=2)
  let ducked_pool = @voice.VoicePool(template, ctx, max_voices=2)
  let zero_duck_pool = @voice.VoicePool(template, ctx, max_voices=2)
  ignore(start(dry_pool, fixed([(Room, 0.5)])).unwrap())
  ignore(start(ducked_pool, fixed([(Room, 0.5), (Duck, 0.75)])).unwrap())
  ignore(start(zero_duck_pool, fixed([(Room, 0.5), (Duck, 0.0)])).unwrap())

  let envelope = ctx.make_buffer()
  envelope.fill(0.8)

  let dry_out = ctx.make_stereo_buffer()
  let dry_send = ctx.make_stereo_buffer()
  dry_pool.process(output=dry_out.mut_view(), reverb_send=dry_send.mut_view())

  let ducked_out = ctx.make_stereo_buffer()
  let ducked_send = ctx.make_stereo_buffer()
  ducked_pool.process(
    output=ducked_out.mut_view(),
    reverb_send=ducked_send.mut_view(),
    duck_envelope=envelope,
  )

  let zero_out = ctx.make_stereo_buffer()
  let zero_send = ctx.make_stereo_buffer()
  zero_duck_pool.process(
    output=zero_out.mut_view(),
    reverb_send=zero_send.mut_view(),
    duck_envelope=envelope,
  )

  // Expected gain = 1.0 - 0.75 * 0.8 = 0.4
  for sample_index in 0..<16 {
    let dry_left = dry_out.left().get(sample_index)
    let dry_right = dry_out.right().get(sample_index)
    // Duck depth 0.0 is bit-identical to omitting duck_envelope.
    assert_eq(zero_out.left().get(sample_index), dry_left)
    assert_eq(zero_out.right().get(sample_index), dry_right)
    assert_eq(
      zero_send.left().get(sample_index),
      dry_send.left().get(sample_index),
    )
    // Duck depth 0.75 with envelope 0.8 scales both dry output and send by 0.4.
    assert_true(
      (ducked_out.left().get(sample_index).to_double() -
      dry_left.to_double() * 0.4).abs() <
      1.0e-5,
    )
    assert_true(
      (ducked_out.right().get(sample_index).to_double() -
      dry_right.to_double() * 0.4).abs() <
      1.0e-5,
    )
    assert_true(
      (ducked_send.left().get(sample_index).to_double() -
      dry_send.left().get(sample_index).to_double() * 0.4).abs() <
      1.0e-5,
    )
  }
}

///|
test "VoicePool::process clamps out-of-range duck_envelope samples to [0, 1]" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let nodes = Patch([("c", Node::constant(0.5)), ("out", Node::output("c"))])
  let template = nodes.with_controls([
    @voice.VoiceParam::Gain.binding(@control.Control::Gain),
    @voice.VoiceParam::Pan.binding(@control.Control::Pan),
    @voice.VoiceParam::Duck.binding(@control.Control::Duck),
  ])
  let dry_pool = @voice.VoicePool(template, ctx, max_voices=2)
  let ducked_pool = @voice.VoicePool(template, ctx, max_voices=2)
  ignore(start(dry_pool, fixed([])).unwrap())
  ignore(start(ducked_pool, fixed([(Duck, 0.8)])).unwrap())

  let envelope = ctx.make_buffer()
  for sample_index in 0..<8 {
    envelope.set(sample_index, -2.0)
  }
  for sample_index in 8..<16 {
    envelope.set(sample_index, 3.0)
  }
  let dry_out = ctx.make_stereo_buffer()
  let ducked_out = ctx.make_stereo_buffer()
  dry_pool.process(output=dry_out.mut_view())
  ducked_pool.process(output=ducked_out.mut_view(), duck_envelope=envelope)

  for sample_index in 0..<8 {
    // Negative envelope clamps to 0.0 -> gain 1.0 (no boost).
    assert_eq(
      ducked_out.left().get(sample_index),
      dry_out.left().get(sample_index),
    )
  }
  for sample_index in 8..<16 {
    // Envelope > 1.0 clamps to 1.0 -> gain 1.0 - 0.8 = 0.2.
    assert_true(
      (ducked_out.left().get(sample_index).to_double() -
      dry_out.left().get(sample_index).to_double() * 0.2).abs() <
      1.0e-5,
    )
  }
}
