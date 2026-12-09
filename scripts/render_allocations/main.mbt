///|
fn context(samples? : @dsp.SampleStore) -> @dsp.DspContext {
  @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
    samples?,
  ) catch {
    _ => abort("context")
  }
}

///|
fn document(nodes : Array[(String, @graph.DspNode)]) -> @graph.GraphDocument {
  @graph.GraphDocument::of(nodes) catch {
    _ => abort("document")
  }
}

///|
fn[K] batch(capacity : Int32) -> @graph.ControlUpdate[K] {
  @graph.ControlUpdate(capacity) catch {
    _ => abort("batch")
  }
}

///|
fn unbound(
  nodes : Array[(String, @graph.DspNode)],
) -> @graph.BoundTemplate[Unit] {
  @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document(nodes)),
    ([] : Array[@graph.ControlBinding[Unit]]),
  ) catch {
    _ => abort("bind")
  }
}

///|
fn mono(
  nodes : Array[(String, @graph.DspNode)],
  context : @dsp.DspContext,
) -> @graph.AudioPatch[Unit] {
  @graph.AudioPatch::compile(unbound(nodes), context) catch {
    _ => abort("compile")
  }
}

///|
/// `nodes` compiled with the envelope "env" gated by the unit key.
fn gated_mono(
  nodes : Array[(String, @graph.DspNode)],
  context : @dsp.DspContext,
) -> @graph.AudioPatch[Unit] {
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document(nodes)),
    [@graph.ControlBinding::gate(key=(), node="env")],
  ) catch {
    _ => abort("bind gated")
  }
  @graph.AudioPatch::compile(template, context) catch {
    _ => abort("compile gated")
  }
}

///|
fn stereo(
  nodes : Array[(String, @graph.DspNode)],
  context : @dsp.DspContext,
) -> @graph.AudioPatch[Unit] {
  @graph.AudioPatch::compile(unbound(nodes), context, channels=Stereo) catch {
    _ => abort("compile stereo")
  }
}

///|
#export_name("render_every_node_kind")
pub fn render_every_node_kind(blocks : Int32) -> Double {
  let store = @dsp.SampleStore(entries=1, max_length=4096, capacity=4096)
  let waveform = FixedArray::makei(4096, i => {
    Float::from_double((i % 64).to_double() / 64.0)
  })
  guard store.register(0, waveform, root_pitch=60.0) is None else {
    abort("register")
  }
  let context = context(samples=store)
  let mono_dsp = gated_mono(
    [
      ("saw", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 110.0)),
      ("noise", @graph.DspNode::noise(7U)),
      ("source", @graph.DspNode::mix("saw", "noise")),
      (
        "env",
        @graph.DspNode::adsr(
          attack=0.005,
          decay=0.05,
          sustain=0.5,
          release=0.05,
        ),
      ),
      ("shaped", @graph.DspNode::mul("source", "env")),
      (
        "echo",
        @graph.DspNode::delay(
          input="shaped",
          max_delay=0.01,
          delay=0.005,
          feedback=0.3,
        ),
      ),
      ("amp", @graph.DspNode::gain("echo", 0.8)),
      ("limit", @graph.DspNode::clip("amp", 0.9)),
      ("pitch", @graph.DspNode::constant(330.0)),
      ("tri", @graph.DspNode::oscillator_from("pitch", @dsp.Waveform::Triangle)),
      (
        "voiced",
        @graph.DspNode::envelope_gain(input="tri", envelope="env", amount=0.5),
      ),
      (
        "sample",
        @graph.DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
      ),
      ("both", @graph.DspNode::mix("limit", "voiced")),
      ("all", @graph.DspNode::mix("both", "sample")),
      (
        "pm",
        @graph.DspNode::oscillator_from(
          "pitch",
          @dsp.Waveform::Sine,
          phase="tri",
        ),
      ),
      ("all_pm", @graph.DspNode::mix("all", "pm")),
      (
        "filter",
        @graph.DspNode::biquad(
          input="all_pm",
          mode=LowPass,
          cutoff_hz=1200.0,
          q=0.7,
        ),
      ),
      ("out", @graph.DspNode::output("filter")),
    ],
    context,
  )
  let stereo_dsp = stereo(
    [
      ("square", @graph.DspNode::oscillator(@dsp.Waveform::Square, 220.0)),
      ("pan", @graph.DspNode::pan("square", -0.4)),
      ("amp", @graph.DspNode::gain("pan", 0.7)),
      (
        "filter",
        @graph.DspNode::biquad(
          input="amp",
          mode=HighPass,
          cutoff_hz=300.0,
          q=0.9,
        ),
      ),
      (
        "echo",
        @graph.DspNode::delay(
          input="filter",
          max_delay=0.01,
          delay=100.0 / 48000.0,
          feedback=0.2,
        ),
      ),
      ("limit", @graph.DspNode::clip("echo", 0.8)),
      ("out", @graph.DspNode::output("limit")),
    ],
    context,
  )
  let mixdown_dsp = mono(
    [
      ("sine", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
      ("pan", @graph.DspNode::pan("sine", 0.2)),
      ("mixdown", @graph.DspNode::stereo_mixdown("pan")),
      ("out", @graph.DspNode::output("mixdown")),
    ],
    context,
  )
  guard mono_dsp.set((), 1.0) is Applied else { abort("gate") }
  let out = mono_dsp.left()
  let left = stereo_dsp.left()
  let right = stereo_dsp.right()
  let mixed = mixdown_dsp.left()
  let mut sum = 0.0
  for _ in 0..<blocks {
    mono_dsp.process(context)
    sum = sum + out.get(5).to_double()
    stereo_dsp.process(context)
    sum = sum + left.get(9).to_double() + right.get(99).to_double()
    mixdown_dsp.process(context)
    sum = sum + mixed.get(77).to_double()
  }
  sum
}

///|
#export_name("render_feedback")
pub fn render_feedback(blocks : Int32) -> Double {
  let context = context()
  let dsp = mono(
    [
      ("carrier", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0)),
      ("pitch", @graph.DspNode::mix("carrier", "amp")),
      (
        "fm",
        @graph.DspNode::oscillator_from(
          "pitch",
          @dsp.Waveform::Sine,
          phase="amp",
        ),
      ),
      ("amp", @graph.DspNode::gain("fm", 0.5)),
      ("out", @graph.DspNode::output("amp")),
    ],
    context,
  )
  guard dsp.has_feedback_edges() else { abort("no feedback edge") }
  let out = dsp.left()
  let mut sum = 0.0
  for _ in 0..<blocks {
    dsp.process(context)
    sum = sum + out.get(31).to_double()
  }
  sum
}

///|
#export_name("render_hot_swap")
pub fn render_hot_swap(blocks : Int32) -> Double {
  let context = context()
  let sine = [
    ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0)),
    ("out", @graph.DspNode::output("osc")),
  ]
  let saw = [
    ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 330.0)),
    ("out", @graph.DspNode::output("osc")),
  ]
  let swap = @graph.LivePatch::from_audio(
    mono(sine, context),
    crossfade_samples=blocks * 128,
  ) catch {
    _ => abort("hot swap")
  }
  swap.swap(mono(saw, context)) catch {
    _ => abort("swap")
  }
  let panned = (nodes : Array[(String, @graph.DspNode)], position : Double) => {
    stereo(
      [
        nodes[0],
        ("pan", @graph.DspNode::pan("osc", position)),
        ("out", @graph.DspNode::output("pan")),
      ],
      context,
    )
  }
  let stereo_swap = @graph.LivePatch::from_audio(
    panned(sine, -0.5),
    crossfade_samples=blocks * 128,
  ) catch {
    _ => abort("stereo hot swap")
  }
  stereo_swap.swap(panned(saw, 0.5)) catch {
    _ => abort("stereo swap")
  }
  let out = swap.left()
  let left = stereo_swap.left()
  let right = stereo_swap.right()
  let mut sum = 0.0
  for _ in 0..<blocks {
    swap.process(context)
    sum = sum + out.get(64).to_double()
    stereo_swap.process(context)
    sum = sum + left.get(32).to_double() + right.get(96).to_double()
  }
  sum
}

///|
/// A stereo graph played directly, through a hot swap, and through a
/// topology controller.
priv struct Outputs {
  dsp : @graph.AudioPatch[Unit]
  swap : @graph.LivePatch[Unit]
  controller : @graph.LivePatch[Unit]
}

///|
fn outputs(context : @dsp.DspContext) -> Outputs {
  let nodes = [
    ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 220.0)),
    ("pan", @graph.DspNode::pan("osc", -0.3)),
    ("out", @graph.DspNode::output("pan")),
  ]
  let controller = @graph.LivePatch::from_document(
    document(nodes),
    ([] : Array[@graph.ControlBinding[Unit]]),
    context,
  ) catch {
    _ => abort("controller")
  }
  let swap = @graph.LivePatch::from_audio(stereo(nodes, context)) catch {
    _ => abort("hot swap")
  }
  { dsp: stereo(nodes, context), swap, controller, }
}

///|
/// Every block reads each output through a view a stored reader gives.
#export_name("read_outputs")
pub fn read_outputs(blocks : Int32) -> Double {
  let context = context()
  let outputs = outputs(context)
  let readers : Array[(@graph.AudioPatch[Unit]) -> @dsp.BufferView] = [
    dsp => dsp.left(),
    dsp => dsp.right(),
  ]
  let mut sum = 0.0
  for i in 0..<blocks {
    outputs.dsp.process(context)
    outputs.swap.process(context)
    outputs.controller.process(context)
    let read = readers[i % 2]
    let swap = outputs.swap.left()
    let controller = outputs.controller.right()
    sum = sum +
      read(outputs.dsp).get(i % 128).to_double() +
      read(outputs.dsp).length().to_double() +
      swap.get(i % 64).to_double() +
      controller.get(127 - i % 128).to_double()
  }
  sum
}

///|
#export_name("tick_demo")
pub fn tick_demo(calls : Int32) -> Double {
  let source = @dsp.DemoSource(try! @dsp.SampleRate(48000.0))
  let mut sum = 0.0
  for i in 0..<calls {
    sum = sum +
      source
      .tick_source(source_id=i % 5, freq_hz=220.0 + (i % 7).to_double())
      .to_double()
  }
  sum + source.tick_source(source_id=0, freq_hz=0.0 / 0.0).to_double()
}

///|
/// A sine through a gain: key 0 sets the gain, key 1 the frequency.
fn keyed(context : @dsp.DspContext) -> @graph.AudioPatch[Int32] {
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(
      document([
        ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0)),
        ("amp", @graph.DspNode::gain("osc", 0.5)),
        ("out", @graph.DspNode::output("amp")),
      ]),
    ),
    [
      @graph.ControlBinding::graph(key=0, node="amp", param=Amount),
      @graph.ControlBinding::graph(key=1, node="osc", param=Frequency),
    ],
  ) catch {
    _ => abort("bind keyed")
  }
  @graph.AudioPatch::compile(template, context) catch {
    _ => abort("compile keyed")
  }
}

///|
/// The slot of `key` in `dsp`.
fn slot(dsp : @graph.AudioPatch[Int32], key : Int32) -> @graph.ControlSlot {
  guard dsp.slot(key) is Some(slot) else { abort("slot") }
  slot
}

///|
#export_name("keyed_set")
pub fn keyed_set(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let gain = slot(dsp, 0)
  let out = dsp.left()
  let mut sum = 0.0
  for i in 0..<blocks {
    guard dsp.set_slot(gain, 0.25 + (i % 4).to_double() * 0.125) is Applied else {
      abort("write")
    }
    dsp.process(context)
    sum = sum + out.get(17).to_double()
  }
  sum
}

///|
/// A saw through a low-pass filter: key 0 sets the cutoff.
fn filtered(context : @dsp.DspContext) -> @graph.AudioPatch[Int32] {
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(
      document([
        ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 220.0)),
        (
          "filter",
          @graph.DspNode::biquad(
            input="osc",
            mode=LowPass,
            cutoff_hz=3000.0,
            q=0.9,
          ),
        ),
        ("out", @graph.DspNode::output("filter")),
      ]),
    ),
    [@graph.ControlBinding::graph(key=0, node="filter", param=Cutoff)],
  ) catch {
    _ => abort("bind filtered")
  }
  @graph.AudioPatch::compile(template, context) catch {
    _ => abort("compile filtered")
  }
}

///|
/// Every other block writes a cutoff above Nyquist, which the graph rejects,
/// and sets a key it does not bind.
#export_name("keyed_set_rejected")
pub fn keyed_set_rejected(blocks : Int32) -> Double {
  let context = context()
  let dsp = filtered(context)
  let cutoff = slot(dsp, 0)
  let out = dsp.left()
  let mut sum = 0.0
  for i in 0..<blocks {
    if i % 2 == 0 {
      guard dsp.set_slot(cutoff, 500.0 + (i % 9).to_double() * 100.0) is Applied else {
        abort("write")
      }
    } else {
      guard dsp.set_slot(cutoff, 30000.0)
        is @graph.ControlStatus::InvalidParamValue &&
        dsp.set(9, 1.0) is @graph.ControlStatus::UnknownKey else {
        abort("rejected write")
      }
    }
    dsp.process(context)
    sum = sum + out.get(17).to_double()
  }
  sum
}

///|
#export_name("keyed_set_all")
pub fn keyed_set_all(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let batch = batch(2)
  batch.set(slot(dsp, 0), 0.75)
  batch.set(slot(dsp, 1), 330.0)
  let out = dsp.left()
  let mut sum = 0.0
  for _ in 0..<blocks {
    guard dsp.apply(batch) is Applied else { abort("set_all") }
    dsp.process(context)
    sum = sum + out.get(17).to_double()
  }
  sum
}

///|
/// A batch of two slots staged again every block with changing values.
#export_name("keyed_batch_changing")
pub fn keyed_batch_changing(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let gain = slot(dsp, 0)
  let frequency = slot(dsp, 1)
  let batch = batch(2)
  let out = dsp.left()
  let mut sum = 0.0
  for i in 0..<blocks {
    batch.clear()
    batch.set(gain, 0.25 + (i % 4).to_double() * 0.125)
    batch.set(frequency, 220.0 + (i % 7).to_double() * 10.0)
    guard dsp.apply(batch) is Applied else { abort("set_all") }
    dsp.process(context)
    sum = sum + out.get(17).to_double()
  }
  sum
}

///|
/// A note's pitch and cutoff, read from preallocated storage.
priv struct Onset {
  values : FixedArray[Double]
}

///|
impl @control.ControlSource for Onset with fn value(self, key) {
  match key {
    Note => @control.ControlValue::of(self.values[0])
    Lpf => @control.ControlValue::of(self.values[1])
    _ => @control.ControlValue::absent()
  }
}

///|
impl @control.ControlSource for Onset with fn reader(_, _) {
  None
}

///|
/// A voice whose notes set the oscillator's pitch and the filter's cutoff
/// and gate the envelope.
fn onset_template() -> @graph.BoundTemplate[@control.Control] {
  let graph = @graph.AnalyzedGraph::analyze(
    document([
      ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 220.0)),
      (
        "filter",
        @graph.DspNode::biquad(
          input="osc",
          mode=LowPass,
          cutoff_hz=3000.0,
          q=0.9,
        ),
      ),
      (
        "env",
        @graph.DspNode::adsr(
          attack=0.0005,
          decay=0.001,
          sustain=0.6,
          release=0.002,
        ),
      ),
      ("shaped", @graph.DspNode::mul("filter", "env")),
      ("out", @graph.DspNode::output("shaped")),
    ]),
  )
  let template = @graph.BoundTemplate::of(graph, [
    @graph.ControlBinding::graph(
      key=@control.Control::Note,
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
    @graph.ControlBinding::graph(key=Lpf, node="filter", param=Cutoff),
    @graph.ControlBinding::gate(key=Gate, node="env"),
  ]) catch {
    _ => abort("bind voice")
  }
  template
}

///|
/// A pool of 4 voices of `onset_template`.
fn onset_pool(context : @dsp.DspContext) -> @voice.VoicePool {
  @voice.VoicePool(onset_template(), context, max_voices=4) catch {
    _ => abort("pool")
  }
}

///|
/// A pool whose notes gate their envelope: every block starts a note with a
/// new pitch and cutoff, renders, releases it and renders again.
#export_name("voice_onsets")
pub fn voice_onsets(notes : Int32) -> Double {
  let context = context()
  let pool = onset_pool(context)
  let onset = Onset::{ values: FixedArray::make(2, 0.0), }
  let handle = @voice.NoteStart()
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<notes {
    onset.values[0] = 48.0 + (i % 12).to_double()
    onset.values[1] = 500.0 + (i % 9).to_double() * 100.0
    guard pool.note_on(onset, handle) is None else { abort("note_on") }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(context, output~)
    sum = sum + left.get(17).to_double()
    guard pool.note_off(handle.handle()) is None else { abort("note_off") }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(context, output~)
    sum = sum + right.get(33).to_double()
  }
  sum
}

///|
/// `voice_onsets`, but every other note's cutoff lies above Nyquist: the
/// pool rejects it, starts nothing, and is asked to release the last note's
/// handle again.
#export_name("voice_onsets_rejected")
pub fn voice_onsets_rejected(notes : Int32) -> Double {
  let context = context()
  let pool = onset_pool(context)
  let onset = Onset::{ values: FixedArray::make(2, 0.0), }
  let handle = @voice.NoteStart()
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<notes {
    onset.values[0] = 48.0 + (i % 12).to_double()
    if i % 2 == 0 {
      onset.values[1] = 500.0 + (i % 9).to_double() * 100.0
      guard pool.note_on(onset, handle) is None else { abort("note_on") }
    } else {
      onset.values[1] = 30000.0
      guard pool.note_on(onset, handle) is Some(@voice.VoiceControlError::Graph) else {
        abort("rejected note_on")
      }
    }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(context, output~)
    sum = sum + left.get(17).to_double()
    ignore(pool.note_off(handle.handle()))
    left.fill(0.0)
    right.fill(0.0)
    pool.process(context, output~)
    sum = sum + right.get(33).to_double()
  }
  sum
}

///|
/// A held note's pitch, attack and hold, read from preallocated storage.
priv struct HeldOnset {
  values : FixedArray[Double]
}

///|
impl @control.ControlSource for HeldOnset with fn value(self, key) {
  match key {
    Note => @control.ControlValue::of(self.values[0])
    Attack => @control.ControlValue::of(self.values[1])
    Hold => @control.ControlValue::of(self.values[2])
    _ => @control.ControlValue::absent()
  }
}

///|
impl @control.ControlSource for HeldOnset with fn reader(_, _) {
  None
}

///|
/// A pool of 4 voices whose template binds all four envelope keys, so a note
/// that carries a hold gates for its attack and hold.
fn held_pool(context : @dsp.DspContext) -> @voice.VoicePool {
  let graph = @graph.AnalyzedGraph::analyze(
    document([
      ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 220.0)),
      (
        "env",
        @graph.DspNode::adsr(
          attack=0.0005,
          decay=0.001,
          sustain=0.6,
          release=0.002,
        ),
      ),
      ("shaped", @graph.DspNode::mul("osc", "env")),
      ("out", @graph.DspNode::output("shaped")),
    ]),
  )
  let template = @graph.BoundTemplate::of(graph, [
    @graph.ControlBinding::graph(
      key=@control.Control::Note,
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
    @graph.ControlBinding::graph(key=Attack, node="env", param=Attack),
    @graph.ControlBinding::graph(key=Decay, node="env", param=Decay),
    @graph.ControlBinding::graph(key=Sustain, node="env", param=Sustain),
    @graph.ControlBinding::graph(key=Release, node="env", param=Release),
    @graph.ControlBinding::gate(key=Gate, node="env"),
  ]) catch {
    _ => abort("bind held voice")
  }
  @voice.VoicePool(template, context, max_voices=4) catch {
    _ => abort("held pool")
  }
}

///|
/// Every block a note with a new pitch, attack and hold starts and resolves
/// its gate in one call, as the scheduler does, renders, releases and renders
/// again.
#export_name("voice_held_onsets")
pub fn voice_held_onsets(notes : Int32) -> Double {
  let context = context()
  let pool = held_pool(context)
  let onset = HeldOnset::{ values: FixedArray::make(3, 0.0), }
  let handle = @voice.NoteStart()
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<notes {
    onset.values[0] = 48.0 + (i % 12).to_double()
    onset.values[1] = 0.0005 + (i % 5).to_double() * 0.0005
    onset.values[2] = 0.001 + (i % 7).to_double() * 0.001
    guard pool.note_on(onset, handle) is None && handle.gate() is AfterSeconds else {
      abort("held note_on")
    }
    sum = sum + handle.seconds()
    left.fill(0.0)
    right.fill(0.0)
    pool.process(context, output~)
    sum = sum + left.get(17).to_double()
    guard pool.note_off(handle.handle()) is None else { abort("note_off") }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(context, output~)
    sum = sum + right.get(33).to_double()
  }
  sum
}

///|
/// Three sounding voices of `onset_template`, the onset values of the last
/// note staying in `onset`.
fn sounding_voices(
  pool : @voice.VoicePool,
  onset : Onset,
) -> FixedArray[@voice.VoiceHandle] {
  let start = @voice.NoteStart()
  FixedArray::makei(3, i => {
    onset.values[0] = 48.0 + i.to_double()
    onset.values[1] = 800.0
    guard pool.note_on(onset, start) is None else { abort("note_on") }
    start.handle()
  })
}

///|
/// Three sounding voices take a batch of pitch and cutoff staged again every
/// block with changing values: one voice alone, then all three through a
/// selection chosen again every block.
#export_name("voice_controls")
pub fn voice_controls(blocks : Int32) -> Double {
  let context = context()
  let pool = onset_pool(context)
  let handles = sounding_voices(pool, Onset::{
    values: FixedArray::make(2, 0.0),
  })
  let note = pool.slot(Note).unwrap()
  let cutoff = pool.slot(Lpf).unwrap()
  let batch = batch(2)
  let selection = @voice.VoiceSelection(pool)
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<blocks {
    batch.clear()
    batch.set(note, 50.0 + (i % 12).to_double())
    batch.set(cutoff, 600.0 + (i % 9).to_double() * 100.0)
    guard pool.apply_voice_controls(handles[i % 3], batch) is None else {
      abort("apply_voice_controls")
    }
    selection.clear()
    for handle in handles {
      guard selection.push(handle) is None else { abort("push") }
    }
    guard selection.apply(batch) is None else { abort("apply") }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(context, output~)
    sum = sum + left.get(17).to_double()
  }
  sum
}

///|
/// `voice_controls`, but every batch is refused: every other one writes the
/// gate, the rest a cutoff above Nyquist, and a stale handle is chosen.
#export_name("voice_controls_rejected")
pub fn voice_controls_rejected(blocks : Int32) -> Double {
  let context = context()
  let template = onset_template()
  let pool = @voice.VoicePool(template, context, max_voices=4) catch {
    _ => abort("pool")
  }
  let handles = sounding_voices(pool, Onset::{
    values: FixedArray::make(2, 0.0),
  })
  let note = pool.slot(Note).unwrap()
  let cutoff = pool.slot(Lpf).unwrap()
  let gate = template.slot(Gate).unwrap()
  let unstarted = @voice.NoteStart().handle()
  let batch = batch(2)
  let selection = @voice.VoiceSelection(pool)
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<blocks {
    batch.clear()
    batch.set(note, 50.0 + (i % 12).to_double())
    if i % 2 == 0 {
      batch.set(gate, (i % 4 / 2).to_double())
    } else {
      batch.set(cutoff, 30000.0)
    }
    guard pool.apply_voice_controls(handles[i % 3], batch) is Some(Graph) else {
      abort("rejected apply_voice_controls")
    }
    selection.clear()
    for handle in handles {
      guard selection.push(handle) is None else { abort("push") }
    }
    guard selection.apply(batch) is Some(Graph) &&
      selection.push(unstarted) is Some(InvalidVoiceHandle) else {
      abort("rejected apply")
    }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(context, output~)
    sum = sum + left.get(17).to_double()
  }
  sum
}

///|
/// A started 64-step sequencer at 1000 BPM: a step every 180 samples, every
/// third step a rest.
fn[T] sequencer(payload : (Int32) -> T) -> @transport.Sequencer[T] {
  playing(
    steps(
      [
        for i in 0..<64 => if i % 3 == 2 { None } else { Some(payload(i)) }
      ],
    ),
  )
}

///|
fn[T] steps(table : Array[T?], cycles~ : Int32 = 1) -> @transport.Steps[T] {
  @transport.Steps(table[:], cycles~) catch {
    _ => abort("steps")
  }
}

///|
fn[T] playing(steps : @transport.Steps[T]) -> @transport.Sequencer[T] {
  let tempo = @transport.Tempo(1000.0) catch { _ => abort("tempo") }
  let sample_rate = @transport.SampleRate(48000.0) catch { _ => abort("rate") }
  let sequencer = @transport.Sequencer(steps, tempo, sample_rate~)
  sequencer.start()
  sequencer
}

///|
fn frames() -> @transport.BlockFrames {
  @transport.BlockFrames(128) catch {
    _ => abort("frames")
  }
}

///|
/// Sequencing alone, with a `Double` payload: no voice, no control.
#export_name("transport_steps")
pub fn transport_steps(blocks : Int32) -> Double {
  let sequencer = sequencer(i => i.to_double() + 0.5)
  let frames = frames()
  let mut sum = 0.0
  for _ in 0..<blocks {
    guard sequencer.begin_block(frames) is None else { abort("block") }
    while sequencer.next_onset() is Some(payload) {
      sum = sum + payload * (sequencer.onset_offset() + 1).to_double()
    }
  }
  sum
}

///|
/// `transport_steps` with a step edited every block, between blocks and while
/// onsets are unread, alternating between one- and two-cycle tables made
/// before playing.
#export_name("transport_edits")
pub fn transport_edits(blocks : Int32) -> Double {
  let edited = steps(
    [
      for i in 0..<64 => {
        if i % 3 == 2 {
          None
        } else {
          Some(i.to_double() + 0.5)
        }
      }
    ],
  )
  let sequencer = playing(edited)
  let frames = frames()
  let hits : Array[Double?] = [Some(2.5), None, Some(7.5)]
  let grooves = [
    steps(
      [
        for i in 0..<64 => if i % 2 == 0 { Some(i.to_double()) } else { None }
      ],
      cycles=2,
    ),
    edited,
  ]
  let mut sum = 0.0
  for block in 0..<blocks {
    edited[block % 64] = hits[block % 3]
    if block % 32 == 31 {
      sequencer.play(grooves[block / 32 % 2])
    }
    guard sequencer.begin_block(frames) is None else { abort("block") }
    while sequencer.next_onset() is Some(payload) {
      sum = sum + payload * (sequencer.onset_offset() + 1).to_double()
      edited[0] = hits[block % 3]
    }
  }
  sum
}

///|
priv struct Accent {
  level : Double
  pitch : Double
}

///|
/// `transport_steps` with a struct payload.
#export_name("transport_struct_steps")
pub fn transport_struct_steps(blocks : Int32) -> Double {
  let sequencer = sequencer(i => { level: i.to_double() / 64.0, pitch: 220.0, })
  let frames = frames()
  let mut sum = 0.0
  for _ in 0..<blocks {
    guard sequencer.begin_block(frames) is None else { abort("block") }
    while sequencer.next_onset() is Some(accent) {
      sum = sum +
        (accent.level + accent.pitch) *
        (sequencer.onset_offset() + 1).to_double()
    }
  }
  sum
}

///|
/// The step-hits demo's hits, low and high, and its sixteen steps.
fn demo_hits(
  sample_rate : @dsp.SampleRate,
) -> (@step_hits.Hit, @step_hits.Hit, Array[@step_hits.Hit?]) {
  let (low, high) = (
    @step_hits.Hit(110.0, decay_seconds=0.2, sample_rate~),
    @step_hits.Hit(880.0, decay_seconds=0.02, sample_rate~),
  ) catch {
    _ => abort("hits")
  }
  let steps = [
    for i in 0..<16 => {
      if i % 4 == 0 {
        Some(low)
      } else if i % 4 == 2 {
        Some(high)
      } else {
        None
      }
    }
  ]
  (low, high, steps)
}

///|
fn demo(
  context : @dsp.DspContext,
  steps : @transport.Steps[@step_hits.Hit],
) -> @step_hits.StepHits {
  @step_hits.StepHits(steps, @transport.Tempo(1000.0), context~) catch {
    _ => abort("demo")
  }
}

///|
/// The graph-free step-hits demo: a sequencer restarting one voice.
#export_name("transport_hits")
pub fn transport_hits(blocks : Int32) -> Double {
  let context = context()
  let (_, _, table) = demo_hits(context.sample_rate())
  let hits = demo(context, steps(table))
  hits.start()
  let output = context.make_buffer()
  let mut sum = 0.0
  for i in 0..<blocks {
    guard hits.render_block(output) is None else { abort("block") }
    sum = sum + output.get(i % 128).to_double()
  }
  sum
}

///|
/// `transport_hits` with a step edited every block, other steps played every
/// 32 blocks and the tempo changed every 50, from values made before playing.
#export_name("transport_hits_edited")
pub fn transport_hits_edited(blocks : Int32) -> Double {
  let context = context()
  let (low, high, table) = demo_hits(context.sample_rate())
  let edited = steps(table)
  let hits = demo(context, edited)
  let options = [Some(low), None, Some(high)]
  let grooves = [
    steps([ for i in 0..<16 => if i % 3 == 0 { Some(high) } else { None } ]),
    edited,
  ]
  let tempos = [@transport.Tempo(1000.0), @transport.Tempo(600.0)] catch {
    _ => abort("tempo")
  }
  hits.start()
  let output = context.make_buffer()
  let mut sum = 0.0
  for i in 0..<blocks {
    edited[i % 16] = options[i % 3]
    if i % 32 == 31 {
      hits.play(grooves[i / 32 % 2])
    }
    if i % 50 == 49 {
      hits.set_tempo(tempos[i / 50 % 2])
    }
    guard hits.render_block(output) is None else { abort("block") }
    sum = sum + output.get(i % 128).to_double()
  }
  sum
}
