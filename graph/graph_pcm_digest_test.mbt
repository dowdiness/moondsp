///|
const PCM_BLOCK : Int32 = 32

///|
const PCM_BLOCKS : Int32 = 40

///|
const PCM_SEEDS : Int32 = 3

///|
const PCM_MAX_DELAY : Double = 0.002

///|
const PCM_SENTINEL : Double = 7.0

///|
#derive(Eq)
priv enum PcmKey {
  ParamKey(String, @graph.GraphParam)
  GateKey(String)
}

///|
priv struct PcmVoice {
  restart : (@graph.ControlBatch[PcmKey]) -> @graph.GraphControlError?
  reset : () -> Unit
  finished : () -> Bool
}

///|
/// One graph role behind one surface: `play` fills one buffer per channel.
priv struct PcmRig {
  play : (DspContext, Array[AudioBuffer]) -> Unit
  set : (PcmKey, Double) -> @graph.GraphControlError?
  slot : (PcmKey) -> @graph.ControlSlot?
  set_all : (@graph.ControlBatch[PcmKey]) -> @graph.GraphControlError?
  sanitized : (() -> Int32)?
  voice : PcmVoice?
}

// Adapter: the only code naming a graph role or its methods.

///|
fn pcm_dsp(
  template : @graph.BoundTemplate[PcmKey],
  ctx : DspContext,
  stereo : Bool,
) -> PcmRig raise {
  if stereo {
    let g = @graph.StereoDsp::compile(template, ctx)
    {
      play: (c, o) => g.process(c, o[0], o[1]),
      set: (k, v) => g.set(k, v),
      slot: k => g.slot(k),
      set_all: b => g.set_all(b),
      sanitized: Some(() => g.last_sanitized_count()),
      voice: None,
    }
  } else {
    let g = @graph.Dsp::compile(template, ctx)
    {
      play: (c, o) => g.process(c, o[0]),
      set: (k, v) => g.set(k, v),
      slot: k => g.slot(k),
      set_all: b => g.set_all(b),
      sanitized: Some(() => g.last_sanitized_count()),
      voice: Some({
        restart: b => g.restart(b),
        reset: () => g.reset_runtime_state(),
        finished: () => g.is_voice_finished(),
      }),
    }
  }
}

///|
fn pcm_swap(
  template : @graph.BoundTemplate[PcmKey],
  ctx : DspContext,
  stereo : Bool,
  crossfade : Int32,
) -> (PcmRig, (@graph.BoundTemplate[PcmKey]) -> Bool raise) raise {
  if stereo {
    let s = @graph.StereoDspHotSwap::from_graph(
      @graph.StereoDsp::compile(template, ctx),
      crossfade_samples=crossfade,
    )
    (
      {
        play: (c, o) => s.process(c, o[0], o[1]),
        set: (k, v) => s.set(k, v),
        slot: k => s.slot(k),
        set_all: b => s.set_all(b),
        sanitized: None,
        voice: None,
      },
      t => s.queue_swap(@graph.StereoDsp::compile(t, ctx)) is Ok(_),
    )
  } else {
    let s = @graph.DspHotSwap::from_graph(
      @graph.Dsp::compile(template, ctx),
      crossfade_samples=crossfade,
    )
    (
      {
        play: (c, o) => s.process(c, o[0]),
        set: (k, v) => s.set(k, v),
        slot: k => s.slot(k),
        set_all: b => s.set_all(b),
        sanitized: None,
        voice: None,
      },
      t => s.queue_swap(@graph.Dsp::compile(t, ctx)) is Ok(_),
    )
  }
}

///|
fn pcm_controller(
  document : @graph.GraphDocument,
  bindings : Array[@graph.ControlBinding[PcmKey]],
  ctx : DspContext,
  stereo : Bool,
  crossfade : Int32,
) -> (PcmRig, (Array[@graph.GraphTopologyEdit]) -> Bool) raise {
  if stereo {
    let c = @graph.StereoDspTopologyController::from_document(
      document,
      bindings,
      ctx,
      crossfade_samples=crossfade,
    )
    (
      {
        play: (x, o) => c.process(x, o[0], o[1]),
        set: (k, v) => c.set(k, v),
        slot: k => c.slot(k),
        set_all: b => c.set_all(b),
        sanitized: None,
        voice: None,
      },
      edits => c.queue_topology_edits(edits) is Ok(_),
    )
  } else {
    let c = @graph.DspTopologyController::from_document(
      document,
      bindings,
      ctx,
      crossfade_samples=crossfade,
    )
    (
      {
        play: (x, o) => c.process(x, o[0]),
        set: (k, v) => c.set(k, v),
        slot: k => c.slot(k),
        set_all: b => c.set_all(b),
        sanitized: None,
        voice: None,
      },
      edits => c.queue_topology_edits(edits) is Ok(_),
    )
  }
}

// End of adapter.

///|
priv struct PcmGen {
  mut state : UInt64
}

///|
fn PcmGen::PcmGen(seed : Int32) -> PcmGen {
  {
    state: seed.to_int64().reinterpret_as_uint64() * 0x9E3779B97F4A7C15UL + 1UL,
  }
}

///|
fn PcmGen::next(self : PcmGen, bound : Int32) -> Int32 {
  self.state = self.state * 6364136223846793005UL + 1442695040888963407UL
  ((self.state >> 33) % bound.to_int64().reinterpret_as_uint64()).to_int()
}

///|
fn PcmGen::between(self : PcmGen, low : Double, high : Double) -> Double {
  low + (high - low) * self.next(10001).to_double() / 10000.0
}

///|
fn[T] PcmGen::pick(self : PcmGen, items : Array[T]) -> T {
  items[self.next(items.length())]
}

///|
/// FNV-1a over 64-bit words, least significant byte first.
priv struct PcmDigest {
  mut hash : UInt64
}

///|
fn PcmDigest::word(self : PcmDigest, word : UInt64) -> Unit {
  for i in 0..<8 {
    self.hash = (self.hash ^ ((word >> (i * 8)) & 0xFFUL)) * 0x100000001B3UL
  }
}

///|
fn PcmDigest::int(self : PcmDigest, value : Int32) -> Unit {
  self.word(value.to_int64().reinterpret_as_uint64())
}

///|
fn PcmDigest::flag(self : PcmDigest, value : Bool) -> Unit {
  self.word(if value { 1UL } else { 0UL })
}

///|
priv enum PcmNode {
  PcmLevel(Double)
  PcmTone(Waveform, Double)
  PcmSwept(String, Waveform)
  PcmHiss(UInt32)
  PcmEnvelope(Double, Double, Double, Double)
  PcmScale(String, Double)
  PcmShaped(String, String, Double)
  PcmLimit(String, Double)
  PcmFilter(String, BiquadMode, Double, Double)
  PcmEcho(String, Double, Double)
  PcmSum(String, String)
  PcmProduct(String, String)
  PcmSpread(String, Double)
  PcmFold(String)
  PcmOut(String)
}

///|
fn PcmNode::inputs(self : PcmNode) -> Array[String] {
  match self {
    PcmLevel(_) | PcmTone(_, _) | PcmHiss(_) | PcmEnvelope(_, _, _, _) => []
    PcmSwept(a, _)
    | PcmScale(a, _)
    | PcmLimit(a, _)
    | PcmFilter(a, _, _, _)
    | PcmEcho(a, _, _)
    | PcmSpread(a, _)
    | PcmFold(a)
    | PcmOut(a) => [a]
    PcmShaped(a, b, _) | PcmSum(a, b) | PcmProduct(a, b) => [a, b]
  }
}

///|
fn PcmNode::rewired(self : PcmNode, from : String, to : String) -> PcmNode {
  let r = name => if name == from { to } else { name }
  match self {
    PcmLevel(_) | PcmTone(_, _) | PcmHiss(_) | PcmEnvelope(_, _, _, _) => self
    PcmSwept(a, w) => PcmSwept(r(a), w)
    PcmScale(a, v) => PcmScale(r(a), v)
    PcmShaped(a, e, v) => PcmShaped(r(a), r(e), v)
    PcmLimit(a, v) => PcmLimit(r(a), v)
    PcmFilter(a, m, c, q) => PcmFilter(r(a), m, c, q)
    PcmEcho(a, d, f) => PcmEcho(r(a), d, f)
    PcmSum(a, b) => PcmSum(r(a), r(b))
    PcmProduct(a, b) => PcmProduct(r(a), r(b))
    PcmSpread(a, p) => PcmSpread(r(a), p)
    PcmFold(a) => PcmFold(r(a))
    PcmOut(a) => PcmOut(r(a))
  }
}

///|
fn PcmNode::build(self : PcmNode) -> @graph.DspNode {
  match self {
    PcmLevel(v) => @graph.DspNode::constant(v)
    PcmTone(w, f) => @graph.DspNode::oscillator(w, f)
    PcmSwept(a, w) => @graph.DspNode::oscillator_from(a, w)
    PcmHiss(seed) => @graph.DspNode::noise(seed)
    PcmEnvelope(a, d, s, r) =>
      @graph.DspNode::adsr(attack=a, decay=d, sustain=s, release=r)
    PcmScale(a, v) => @graph.DspNode::gain(a, v)
    PcmShaped(a, e, v) =>
      @graph.DspNode::envelope_gain(input=a, envelope=e, amount=v)
    PcmLimit(a, v) => @graph.DspNode::clip(a, v)
    PcmFilter(a, m, c, q) =>
      @graph.DspNode::biquad(input=a, mode=m, cutoff_hz=c, q~)
    PcmEcho(a, d, f) =>
      @graph.DspNode::delay(
        input=a,
        max_delay=PCM_MAX_DELAY,
        delay=d,
        feedback=f,
      )
    PcmSum(a, b) => @graph.DspNode::mix(a, b)
    PcmProduct(a, b) => @graph.DspNode::mul(a, b)
    PcmSpread(a, p) => @graph.DspNode::pan(a, p)
    PcmFold(a) => @graph.DspNode::stereo_mixdown(a)
    PcmOut(a) => @graph.DspNode::output(a)
  }
}

///|
let pcm_params : Array[@graph.GraphParam] = [
  Value,
  Frequency,
  Amount,
  Position,
  Threshold,
  Cutoff,
  Q,
  Feedback,
  DelayTime,
  Attack,
  Decay,
  Sustain,
  Release,
]

///|
/// A value in `param`'s domain at 48 kHz for the nodes `pcm_entries` builds;
/// a level or gain is sometimes so large that it overflows downstream.
fn pcm_value(gen : PcmGen, param : @graph.GraphParam) -> Double {
  match param {
    Value | Amount =>
      if gen.next(6) == 0 {
        gen.pick([1.0e300, -1.0e300, 1.7976931348623157e308])
      } else {
        gen.between(-1.2, 1.2)
      }
    Frequency => gen.between(40.0, 3000.0)
    Position => gen.between(-1.0, 1.0)
    Threshold => gen.between(0.05, 1.2)
    Cutoff => gen.between(80.0, 9000.0)
    Q => gen.between(0.4, 3.0)
    Feedback => gen.between(0.0, 0.8)
    DelayTime => gen.between(0.0, PCM_MAX_DELAY)
    Attack | Decay => gen.between(0.0, 0.003)
    Release => gen.between(0.0, 0.004)
    Sustain => gen.between(0.0, 1.0)
    _ => 0.0
  }
}

///|
/// What a control write sends `key`: mostly in its domain, sometimes not.
fn pcm_write(gen : PcmGen, key : PcmKey) -> Double {
  match key {
    GateKey(_) => gen.pick([1.0, 0.0, 1.0, 0.0, 0.5])
    ParamKey(_, param) =>
      if gen.next(12) == 0 {
        gen.pick([0.0 / 0.0, -1.0, 1.0e9])
      } else {
        pcm_value(gen, param)
      }
  }
}

///|
fn pcm_stage(gen : PcmGen, input : String) -> PcmNode {
  match gen.next(4) {
    0 => PcmScale(input, pcm_value(gen, Amount))
    1 => PcmLimit(input, pcm_value(gen, Threshold))
    2 =>
      PcmFilter(
        input,
        gen.pick([LowPass, HighPass, BandPass]),
        pcm_value(gen, Cutoff),
        pcm_value(gen, Q),
      )
    _ => PcmEcho(input, pcm_value(gen, DelayTime), pcm_value(gen, Feedback))
  }
}

///|
fn pcm_source(gen : PcmGen) -> PcmNode {
  match gen.next(4) {
    0 => PcmLevel(pcm_value(gen, Value))
    1 | 2 =>
      PcmTone(
        gen.pick([Sine, Saw, Square, Triangle]),
        pcm_value(gen, Frequency),
      )
    _ => PcmHiss(gen.next(1 << 20).reinterpret_as_uint())
  }
}

///|
fn pcm_envelope(gen : PcmGen) -> PcmNode {
  PcmEnvelope(
    pcm_value(gen, Attack),
    pcm_value(gen, Decay),
    pcm_value(gen, Sustain),
    pcm_value(gen, Release),
  )
}

///|
priv struct PcmBuilder {
  gen : PcmGen
  fold : Bool
  feedback : Bool
  entries : Array[(String, PcmNode)]
  mut loops : Int32
  mut folds : Int32
}

///|
fn PcmBuilder::leaf(self : PcmBuilder, node : PcmNode) -> String {
  let name = "n\{self.entries.length()}"
  self.entries.push((name, node))
  name
}

///|
/// A reading of a mono or stereo node among `above`, the nodes this one
/// feeds, closing a cycle through them.
fn PcmBuilder::back(self : PcmBuilder, above : Array[(String, Bool)]) -> String {
  self.loops += 1
  let stereos = above.filter(a => a.1)
  if stereos.length() > 0 && self.gen.next(2) == 0 {
    self.leaf(PcmFold(self.gen.pick(stereos).0))
  } else {
    self.gen.pick(above.filter(a => !a.1)).0
  }
}

///|
/// A node of `stereo` channels reading trees of at most `depth` more levels,
/// declared before them.
fn PcmBuilder::node(
  self : PcmBuilder,
  stereo : Bool,
  depth : Int32,
  ancestors : Array[(String, Bool)],
) -> String {
  let index = self.entries.length()
  let name = self.leaf(PcmLevel(0.0))
  let above = ancestors.copy()
  above.push((name, stereo))
  let gen = self.gen
  let child = (stereo : Bool) => self.node(stereo, depth - 1, above)
  let node : PcmNode = if stereo {
    if depth <= 0 || gen.next(3) == 0 {
      PcmSpread(child(false), pcm_value(gen, Position))
    } else {
      pcm_stage(gen, child(true))
    }
  } else if depth <= 0 {
    pcm_source(gen)
  } else {
    match gen.next(9) {
      0 | 1 => pcm_stage(gen, child(false))
      2 => PcmSum(child(false), child(false))
      3 => PcmProduct(child(false), child(false))
      4 if self.fold => {
        self.folds += 1
        PcmFold(child(true))
      }
      5 => {
        let input = child(false)
        PcmShaped(input, self.leaf(pcm_envelope(gen)), pcm_value(gen, Amount))
      }
      6 => PcmSwept(child(false), gen.pick([Sine, Saw, Square, Triangle]))
      7 if self.feedback => {
        let input = child(false)
        PcmSum(input, self.back(above))
      }
      _ => pcm_source(gen)
    }
  }
  self.entries[index] = (name, node)
  name
}

///|
/// A random graph with a stereo or mono output; `fold` lets mono nodes mix a
/// stereo one down and requires one, and `feedback` requires a cycle.
fn pcm_entries(
  gen : PcmGen,
  stereo : Bool,
  fold : Bool,
  feedback : Bool,
) -> Array[(String, PcmNode)] {
  let builder = { gen, fold, feedback, entries: [], loops: 0, folds: 0, }
  let root = builder.node(stereo, 3, [])
  builder.entries.push(("out", PcmOut(root)))
  if (!feedback || builder.loops > 0) && (!fold || builder.folds > 0) {
    builder.entries
  } else {
    pcm_entries(gen, stereo, fold, feedback)
  }
}

///|
fn pcm_document(
  entries : Array[(String, PcmNode)],
) -> @graph.GraphDocument raise {
  @graph.GraphDocument::of(entries.map(entry => (entry.0, entry.1.build())))
}

///|
/// Bindings of the live parameters `keep` chooses and of every envelope gate.
fn pcm_bindings(
  document : @graph.GraphDocument,
  keep : () -> Bool,
) -> Array[@graph.ControlBinding[PcmKey]] {
  let graph = @graph.AnalyzedGraph::analyze(document)
  let bindings = []
  for entry in document.entries() {
    for param in pcm_params {
      if graph.param_target(entry.0, param) is Some(_) && keep() {
        bindings.push(
          @graph.ControlBinding::graph(
            key=PcmKey::ParamKey(entry.0, param),
            node=entry.0,
            param~,
          ),
        )
      }
    }
  }
  for name in graph.adsr_nodes() {
    bindings.push(
      @graph.ControlBinding::gate(key=PcmKey::GateKey(name), node=name),
    )
  }
  bindings
}

///|
fn pcm_template(
  entries : Array[(String, PcmNode)],
) -> @graph.BoundTemplate[PcmKey] raise {
  let document = pcm_document(entries)
  @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document),
    pcm_bindings(document, () => true),
  )
}

///|
priv enum PcmEdit {
  AddEdit(String, PcmNode)
  SwapEdit(String, PcmNode)
  DropEdit(String)
}

///|
fn PcmEdit::build(self : PcmEdit) -> @graph.GraphTopologyEdit {
  match self {
    AddEdit(name, node) => Insert(name, node.build())
    SwapEdit(name, node) => Replace(name, node.build())
    DropEdit(name) => Delete(name)
  }
}

///|
/// A random edit batch of the graph `entries` describe: a node retuned or
/// replaced, a stage inserted before an input, a node deleted, or two of
/// these.
fn pcm_edits(
  gen : PcmGen,
  entries : Array[(String, PcmNode)],
  fresh : Ref[Int32],
  kinds~ : Int32 = 4,
) -> Array[PcmEdit] {
  let inner = entries.filter(entry => !(entry.1 is PcmOut(_)))
  match gen.next(kinds) {
    0 => {
      let (name, node) = gen.pick(inner)
      let next = match node {
        PcmScale(a, _)
        | PcmLimit(a, _)
        | PcmFilter(a, _, _, _)
        | PcmEcho(a, _, _) => pcm_stage(gen, a)
        PcmLevel(_) | PcmTone(_, _) | PcmHiss(_) => pcm_source(gen)
        PcmEnvelope(_, _, _, _) => pcm_envelope(gen)
        PcmSpread(a, _) => PcmSpread(a, pcm_value(gen, Position))
        PcmShaped(a, e, _) => PcmShaped(a, e, pcm_value(gen, Amount))
        _ => node
      }
      [SwapEdit(name, next)]
    }
    1 => {
      let (reader, node) = gen.pick(
        entries.filter(entry => entry.1.inputs().length() > 0),
      )
      let input = gen.pick(node.inputs())
      let name = "e\{fresh.val}"
      fresh.val += 1
      [
        AddEdit(name, pcm_stage(gen, input)),
        SwapEdit(reader, node.rewired(input, name)),
      ]
    }
    2 => [DropEdit(gen.pick(inner).0)]
    _ => {
      let first = pcm_edits(gen, entries, fresh, kinds=3)
      first + pcm_edits(gen, entries, fresh, kinds=3)
    }
  }
}

///|
/// `entries` after an accepted batch of `edits`.
fn pcm_apply(
  entries : Array[(String, PcmNode)],
  edits : Array[PcmEdit],
) -> Unit {
  for edit in edits {
    match edit {
      AddEdit(name, node) => entries.push((name, node))
      SwapEdit(name, node) =>
        if entries.search_by(entry => entry.0 == name) is Some(at) {
          entries[at] = (name, node)
        }
      DropEdit(name) =>
        if entries.search_by(entry => entry.0 == name) is Some(at) {
          if entries.remove(at).1.inputs() is [into, ..] && into != name {
            for i, entry in entries {
              entries[i] = (entry.0, entry.1.rewired(name, into))
            }
          }
        }
    }
  }
}

///|
fn pcm_batch(
  gen : PcmGen,
  rig : PcmRig,
  keys : Array[PcmKey],
) -> @graph.ControlBatch[PcmKey] {
  let count = gen.next(3)
  let batch = @graph.ControlBatch(count)
  for _ in 0..<count {
    let key = gen.pick(keys)
    if (rig.slot)(key) is Some(slot) {
      batch.push(slot, pcm_write(gen, key))
    }
  }
  batch
}

///|
/// Play a random graph of one shape through role `role` (0: compiled graph,
/// 1: hot swap, 2: topology controller) under random controls, block
/// lengths, restarts, resets, swaps and edits, folding what it plays into
/// `digest`.
fn pcm_scenario(
  digest : PcmDigest,
  role : Int32,
  seed : Int32,
  stereo~ : Bool,
  fold~ : Bool,
  feedback~ : Bool,
) -> Unit raise {
  let gen = PcmGen(seed)
  let ctx = DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=PCM_BLOCK,
  )
  let entries = pcm_entries(gen, stereo, fold, feedback)
  let document = pcm_document(entries)
  let bindings = pcm_bindings(document, () => role != 2 || gen.next(2) == 0)
  let crossfade = if gen.next(3) == 0 { 0 } else { 1 + gen.next(3 * PCM_BLOCK) }
  let fresh = Ref(0)
  let (rig, extra) : (PcmRig, () -> Unit raise) = match role {
    0 => {
      let template = @graph.BoundTemplate::of(
        @graph.AnalyzedGraph::analyze(document),
        bindings,
      )
      (pcm_dsp(template, ctx, stereo), () => ())
    }
    1 => {
      let (rig, queue) = pcm_swap(pcm_template(entries), ctx, stereo, crossfade)
      (
        rig,
        () => {
          digest.flag(
            queue(pcm_template(pcm_entries(gen, stereo, fold, feedback))),
          )
        },
      )
    }
    _ => {
      let (rig, edit) = pcm_controller(
        document, bindings, ctx, stereo, crossfade,
      )
      (
        rig,
        () => {
          let edits = pcm_edits(gen, entries, fresh)
          let accepted = edit(edits.map(PcmEdit::build))
          if accepted {
            pcm_apply(entries, edits)
          }
          digest.flag(accepted)
        },
      )
    }
  }
  let keys = bindings.map(binding => binding.key)
  let gates = keys.filter(key => key is GateKey(_))
  keys.push(ParamKey("absent", Value))
  let shorter = ctx.shorter_blocks()
  let channels = if stereo { 2 } else { 1 }
  let sets = [
    [PCM_BLOCK, PCM_BLOCK],
    [PCM_BLOCK / 2 + 1, PCM_BLOCK / 2 + 1],
    [PCM_BLOCK + 5, PCM_BLOCK + 5],
    [PCM_BLOCK, PCM_BLOCK - 7],
  ].map(lengths => Array::makei(channels, c => AudioBuffer::filled(lengths[c])))
  for _ in 0..<PCM_BLOCKS {
    match gen.next(10) {
      0 | 1 | 2 => {
        let key = gen.pick(keys)
        digest.flag((rig.set)(key, pcm_write(gen, key)) is None)
      }
      3 => digest.flag((rig.set_all)(pcm_batch(gen, rig, keys)) is None)
      4 =>
        if rig.voice is Some(voice) {
          digest.flag((voice.restart)(pcm_batch(gen, rig, keys)) is None)
        }
      5 => if rig.voice is Some(voice) { (voice.reset)() }
      6 | 7 => extra()
      8 =>
        if gates.length() > 0 {
          let key = gen.pick(gates)
          digest.flag((rig.set)(key, pcm_write(gen, key)) is None)
        }
      _ => ()
    }
    let (context, outputs) = match gen.next(4) {
      0 => (shorter[gen.next(PCM_BLOCK + 1)], sets[0])
      1 => (ctx, sets[1 + gen.next(3)])
      _ => (ctx, sets[0])
    }
    for output in outputs {
      output.fill(PCM_SENTINEL)
    }
    (rig.play)(context, outputs)
    for output in outputs {
      digest.int(output.length())
      for i in 0..<output.length() {
        digest.word(output.get(i).reinterpret_as_uint64())
      }
    }
    if rig.sanitized is Some(sanitized) {
      digest.int(sanitized())
    }
    if rig.voice is Some(voice) {
      digest.flag((voice.finished)())
    }
  }
}

///|
/// The digest of every graph shape played through `role`: mono, stereo,
/// mono and stereo outputs mixing stereo down, each acyclic and with cycles.
fn pcm_role_digest(role : Int32) -> UInt64 raise {
  let digest = { hash: 0xCBF29CE484222325UL, }
  for shape in 0..<4 {
    for cyclic in 0..<2 {
      for s in 0..<PCM_SEEDS {
        pcm_scenario(
          digest,
          role,
          role * 1000 + shape * 100 + cyclic * 10 + s,
          stereo=shape % 2 == 1,
          fold=shape >= 2,
          feedback=cyclic == 1,
        )
      }
    }
  }
  digest.hash
}

///|
/// The digests on the base, per role. Native code plays other bits than
/// JavaScript and wasm-gc, which agree.
#cfg(target="native")
let pcm_expected : Array[UInt64] = [
  17209293179732190140UL, 5091102399115058790UL, 17308240843499591164UL,
]

///|
#cfg(not(target="native"))
let pcm_expected : Array[UInt64] = [
  18339381276922590230UL, 3063214178832834991UL, 11914623104422186389UL,
]

///|
test "pcm digest: compiled graphs" {
  assert_eq(pcm_role_digest(0), pcm_expected[0])
}

///|
test "pcm digest: hot swaps" {
  assert_eq(pcm_role_digest(1), pcm_expected[1])
}

///|
test "pcm digest: topology controllers" {
  assert_eq(pcm_role_digest(2), pcm_expected[2])
}
