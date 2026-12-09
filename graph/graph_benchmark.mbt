///|
const BENCH_SAMPLE_RATE : Double = 48000.0

///|
/// WHY three sizes: 64 stresses per-block overhead, 128 is the production
/// AudioWorklet quantum, 256 is common for higher-latency backends.
let bench_block_sizes : FixedArray[Int32] = [64, 128, 256]

///|
/// `graph` with no control bindings.
fn bench_unbound(graph : AnalyzedGraph) -> BoundTemplate[Unit] {
  try! BoundTemplate::of(graph, bench_no_bindings())
}

///|
fn bench_no_bindings() -> Array[ControlBinding[Unit]] {
  []
}

///|
/// Passthrough: constant → output (2 nodes).
/// WHY: establishes the absolute floor for process() overhead — any time above
/// this is attributable to actual DSP math, not graph traversal bookkeeping.
fn build_bench_passthrough() -> GraphBuilder {
  let signal : GraphBuilder = @dsp.ArithSym::constant(0.5)
  @dsp.DspSym::output(signal)
}

///|
/// Pre-fix optimized shape for a constant-fed runtime control: the derived
/// scalar was emitted directly through Output.
fn build_bench_folded_control_equivalent_nodes() -> GraphDocument raise {
  GraphDocument::of([
    ("constant", DspNode::constant(5.0)),
    ("out", DspNode::output("constant")),
  ])
}

///|
/// Corrected shape retaining the authored Gain runtime-control identity.
fn build_bench_retained_gain_nodes() -> GraphDocument raise {
  GraphDocument::of([
    ("constant", DspNode::constant(10.0)),
    ("gain", DspNode::gain("constant", 0.5)),
    ("out", DspNode::output("gain")),
  ])
}

///|
/// Corrected shape retaining the authored Clip runtime-control identity.
fn build_bench_retained_clip_nodes() -> GraphDocument raise {
  GraphDocument::of([
    ("constant", DspNode::constant(10.0)),
    ("clip", DspNode::clip("constant", 5.0)),
    ("out", DspNode::output("clip")),
  ])
}

///|
/// Minimal voice: osc → gain → output (~4 nodes).
fn build_bench_minimal_voice() -> GraphBuilder {
  let freq : GraphBuilder = @dsp.ArithSym::constant(440.0)
  let osc = @dsp.DspSym::oscillator(freq, Waveform::Saw)
  let gained = @dsp.DspSym::gain(osc, 0.5)
  @dsp.DspSym::output(gained)
}

///|
/// FM voice: LFO → range → carrier → LPF → gain → output (12 nodes).
fn build_bench_fm_voice() -> GraphBuilder {
  let lfo : GraphBuilder = @dsp.DspSym::oscillator(
    @dsp.ArithSym::constant(2.0),
    Waveform::Sine,
  )
  let freq = @dsp.range(lfo, 200.0, 400.0)
  let carrier = @dsp.DspSym::oscillator(freq, Waveform::Sine)
  let filtered = @dsp.FilterSym::biquad(
    carrier,
    BiquadMode::LowPass,
    800.0,
    1.0,
  )
  let gained = @dsp.DspSym::gain(filtered, 0.3)
  @dsp.DspSym::output(gained)
}

///|
/// Full voice: osc + noise → ADSR → filter → gain → delay → clip → output.
fn build_bench_full_voice() -> GraphBuilder {
  let freq : GraphBuilder = @dsp.ArithSym::constant(220.0)
  let osc = @dsp.DspSym::oscillator(freq, Waveform::Saw)
  let noise : GraphBuilder = @dsp.DspSym::noise(42U)
  let noise_gained = @dsp.DspSym::gain(noise, 0.2)
  let mixed = @dsp.ArithSym::mix(osc, noise_gained)
  let env : GraphBuilder = @dsp.DspSym::adsr(0.005, 0.01, 0.6, 0.05)
  let modulated = @dsp.ArithSym::mul(mixed, env)
  let filtered = @dsp.FilterSym::biquad(
    modulated,
    BiquadMode::LowPass,
    1200.0,
    0.707,
  )
  let gained = @dsp.DspSym::gain(filtered, 0.7)
  let delayed = @dsp.DelaySym::delay(gained, 0.1, 0.05, 0.3)
  let clipped = @dsp.ArithSym::clip(delayed, 0.9)
  @dsp.DspSym::output(clipped)
}

///|
/// Feedback voice (7 nodes): osc → filter → mix(filter, gain) → delay → gain → output.
/// WHY the explicit document: GraphBuilder cannot express feedback cycles. The
/// mix node references the later-named gain node, creating a z^-1 back-edge
/// that the compiler detects and compiles into a delayed tap lane, so mix,
/// delay and gain render sample by sample and the rest over the block.
/// WHY feedback=0.0 on delay: the recirculating feedback comes from the
/// explicit back-edge in mix(filter, fb), not from the delay's internal feedback tap.
fn build_bench_feedback_voice_nodes() -> GraphDocument raise {
  GraphDocument::of([
    ("freq", DspNode::constant(440.0)),
    ("osc", DspNode::oscillator(Waveform::Saw, 440.0)),
    (
      "filter",
      DspNode::biquad(
        input="osc",
        mode=BiquadMode::LowPass,
        cutoff_hz=1000.0,
        q=0.707,
      ),
    ),
    ("mix", DspNode::mix("filter", "fb")),
    (
      "delay",
      DspNode::delay(input="mix", max_delay=0.1, delay=0.05, feedback=0.0),
    ),
    ("fb", DspNode::gain("delay", 0.5)),
    ("out", DspNode::output("fb")),
  ])
}

///|
/// Stereo chain: full voice → pan → stereo filter → stereo delay →
/// stereo gain → stereo clip → stereo output.
fn build_bench_stereo_chain() -> GraphBuilder {
  let freq : GraphBuilder = @dsp.ArithSym::constant(220.0)
  let osc = @dsp.DspSym::oscillator(freq, Waveform::Saw)
  let noise : GraphBuilder = @dsp.DspSym::noise(42U)
  let noise_gained = @dsp.DspSym::gain(noise, 0.2)
  let mixed = @dsp.ArithSym::mix(osc, noise_gained)
  let env : GraphBuilder = @dsp.DspSym::adsr(0.005, 0.01, 0.6, 0.05)
  let modulated = @dsp.ArithSym::mul(mixed, env)
  let filtered = @dsp.FilterSym::biquad(
    modulated,
    BiquadMode::LowPass,
    1200.0,
    0.707,
  )
  let gained = @dsp.DspSym::gain(filtered, 0.7)
  let panned = @dsp.StereoSym::pan(gained, 0.0)
  let stereo_filtered = @dsp.FilterSym::biquad(
    panned,
    BiquadMode::LowPass,
    2000.0,
    0.707,
  )
  let stereo_delayed = @dsp.DelaySym::delay(stereo_filtered, 0.1, 0.05, 0.3)
  let stereo_gained = @dsp.DspSym::gain(stereo_delayed, 0.8)
  let stereo_clipped = @dsp.ArithSym::clip(stereo_gained, 0.9)
  @dsp.DspSym::output(stereo_clipped)
}

// ---- Validation tests ----
// WHY: a failed .unwrap() inside a benchmark closure gives no diagnostic.
// These guard-rail tests catch broken graph builders before the benchmark
// runner sees them, producing clear assertion failures instead of silent aborts.

///|
test "bench graph: passthrough compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = AudioPatch::compile(
    bench_unbound(build_bench_passthrough().analyze()),
    ctx,
  )
  ignore(compiled)
}

///|
test "bench graph: runtime-control fold-barrier A/B shapes are equivalent" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let shapes = [
    build_bench_folded_control_equivalent_nodes(),
    build_bench_retained_gain_nodes(),
    build_bench_retained_clip_nodes(),
  ]
  for document in shapes {
    let compiled = AudioPatch::compile(
      bench_unbound(AnalyzedGraph::analyze(document)),
      ctx,
    )
    compiled.process(ctx)
    @debug.assert_eq(compiled.left().get(0), 5.0)
  }
}

///|
test "bench graph: minimal voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = AudioPatch::compile(
    bench_unbound(build_bench_minimal_voice().analyze()),
    ctx,
  )
  ignore(compiled)
}

///|
test "bench graph: fm voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = AudioPatch::compile(
    bench_unbound(build_bench_fm_voice().analyze()),
    ctx,
  )
  ignore(compiled)
}

///|
test "bench graph: full voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = AudioPatch::compile(
    bench_unbound(build_bench_full_voice().analyze()),
    ctx,
  )
  ignore(compiled)
}

///|
test "bench graph: feedback voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = AudioPatch::compile(
    bench_unbound(AnalyzedGraph::analyze(build_bench_feedback_voice_nodes())),
    ctx,
  )
  ignore(compiled)
}

///|
test "bench graph: stereo chain compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = AudioPatch::compile(
    bench_unbound(build_bench_stereo_chain().analyze()),
    ctx,
  )
  ignore(compiled)
}

///|
test "bench graph: stereo chain hotswap compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = AudioPatch::compile(
    bench_unbound(build_bench_stereo_chain().analyze()),
    ctx,
  )
  let hs = LivePatch::from_audio(compiled, crossfade_samples=128)
  hs.process(ctx)
}

// ---- Process benchmarks ----
// WHY separate compile per block_size: the compiled graph's buffer capacity
// is the block size of the context it was compiled with. Reusing a graph
// compiled at 64 with a 128-sample context would hit the capacity check and
// zero the output.

///|
test "bench/process/runtime_control_fold_barrier_ab" (b : @bench.T) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let folded = AudioPatch::compile(
    bench_unbound(
      AnalyzedGraph::analyze(build_bench_folded_control_equivalent_nodes()),
    ),
    ctx,
  )
  let retained_gain = AudioPatch::compile(
    bench_unbound(AnalyzedGraph::analyze(build_bench_retained_gain_nodes())),
    ctx,
  )
  let retained_clip = AudioPatch::compile(
    bench_unbound(AnalyzedGraph::analyze(build_bench_retained_clip_nodes())),
    ctx,
  )
  b.bench(name="folded_equivalent/128", fn() {
    folded.process(ctx)
    b.keep(folded.left())
  })
  b.bench(name="retained_gain/128", fn() {
    retained_gain.process(ctx)
    b.keep(retained_gain.left())
  })
  b.bench(name="retained_clip/128", fn() {
    retained_clip.process(ctx)
    b.keep(retained_clip.left())
  })
}

///|
test "bench/process/passthrough" (b : @bench.T) {
  let nodes = build_bench_passthrough().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = AudioPatch::compile(bench_unbound(nodes), ctx)
    b.bench(name="passthrough/\{block_size}", fn() {
      compiled.process(ctx)
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/minimal_voice" (b : @bench.T) {
  let nodes = build_bench_minimal_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = AudioPatch::compile(bench_unbound(nodes), ctx)
    b.bench(name="minimal_voice/\{block_size}", fn() {
      compiled.process(ctx)
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/fm_voice" (b : @bench.T) {
  let nodes = build_bench_fm_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = AudioPatch::compile(bench_unbound(nodes), ctx)
    b.bench(name="fm_voice/\{block_size}", fn() {
      compiled.process(ctx)
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/full_voice" (b : @bench.T) {
  let nodes = build_bench_full_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = AudioPatch::compile(bench_unbound(nodes), ctx)
    b.bench(name="full_voice/\{block_size}", fn() {
      compiled.process(ctx)
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/feedback_voice" (b : @bench.T) {
  let nodes = build_bench_feedback_voice_nodes()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = AudioPatch::compile(
      bench_unbound(AnalyzedGraph::analyze(nodes)),
      ctx,
    )
    b.bench(name="feedback_voice/\{block_size}", fn() {
      compiled.process(ctx)
      b.keep(compiled)
    })
  }
}

///|
test "bench/process/stereo_chain" (b : @bench.T) {
  let nodes = build_bench_stereo_chain().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = AudioPatch::compile(bench_unbound(nodes), ctx)
    b.bench(name="stereo_chain/\{block_size}", fn() {
      compiled.process(ctx)
      b.keep(compiled)
      b.keep(compiled.right())
    })
  }
}

///|
test "bench/compile/passthrough" (b : @bench.T) {
  let nodes = build_bench_passthrough().analyze()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="passthrough", fn() {
    let compiled = try! AudioPatch::compile(bench_unbound(nodes), ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/minimal_voice" (b : @bench.T) {
  let nodes = build_bench_minimal_voice().analyze()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="minimal_voice", fn() {
    let compiled = try! AudioPatch::compile(bench_unbound(nodes), ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/fm_voice" (b : @bench.T) {
  let nodes = build_bench_fm_voice().analyze()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="fm_voice", fn() {
    let compiled = try! AudioPatch::compile(bench_unbound(nodes), ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/full_voice" (b : @bench.T) {
  let nodes = build_bench_full_voice().analyze()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="full_voice", fn() {
    let compiled = try! AudioPatch::compile(bench_unbound(nodes), ctx)
    b.keep(compiled)
  })
}

///|
test "bench/compile/feedback_voice" (b : @bench.T) {
  let nodes = build_bench_feedback_voice_nodes()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="feedback_voice", fn() {
    let compiled = try! AudioPatch::compile(
      bench_unbound(AnalyzedGraph::analyze(nodes)),
      ctx,
    )
    b.keep(compiled)
  })
}

///|
test "bench/compile/stereo_chain" (b : @bench.T) {
  let nodes = build_bench_stereo_chain().analyze()
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  b.bench(name="stereo_chain", fn() {
    let compiled = try! AudioPatch::compile(bench_unbound(nodes), ctx)
    b.keep(compiled)
  })
}

///|
/// WHY a distinct graph: hot-swap crossfade blends old and new graphs sample
/// by sample. Using a structurally different topology (Sine vs Saw, different
/// freq/gain) ensures the crossfade codepath is exercised with genuinely
/// different sample values rather than blending a graph with itself.
fn build_bench_minimal_voice_alt() -> GraphBuilder {
  let freq : GraphBuilder = @dsp.ArithSym::constant(880.0)
  let osc = @dsp.DspSym::oscillator(freq, Waveform::Sine)
  let gained = @dsp.DspSym::gain(osc, 0.3)
  @dsp.DspSym::output(gained)
}

///|
/// WHY simpler than the main stereo chain: intentionally fewer nodes so the
/// hot-swap crossfade blends graphs of different sizes, which is the common
/// real-world case (user edits simplify or expand the graph).
fn build_bench_stereo_chain_alt() -> GraphBuilder {
  let freq : GraphBuilder = @dsp.ArithSym::constant(330.0)
  let osc = @dsp.DspSym::oscillator(freq, Waveform::Sine)
  let gained = @dsp.DspSym::gain(osc, 0.5)
  let panned = @dsp.StereoSym::pan(gained, 0.3)
  let stereo_gained = @dsp.DspSym::gain(panned, 0.7)
  @dsp.DspSym::output(stereo_gained)
}

// ---- Hot-swap benchmarks ----
// WHY alternating: after process() completes a crossfade, the pending graph
// becomes active. Without alternation, every iteration after the first would
// queue_swap the same graph that is already active — crossfading a graph with
// itself. Alternating ensures each iteration swaps between genuinely different
// compiled graphs, exercising the real crossfade codepath.

///|
test "bench/hotswap/minimal_voice" (b : @bench.T) {
  let nodes_a = build_bench_minimal_voice().analyze()
  let nodes_b = build_bench_minimal_voice_alt().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled_a = AudioPatch::compile(bench_unbound(nodes_a), ctx)
    let compiled_b = AudioPatch::compile(bench_unbound(nodes_b), ctx)
    let hs = LivePatch::from_audio(compiled_a, crossfade_samples=block_size)
    let use_b = Ref(true)
    b.bench(name="minimal_voice/\{block_size}", fn() {
      let next = if use_b.val { compiled_b } else { compiled_a }
      use_b.val = !use_b.val
      try! hs.swap(next)
      hs.process(ctx)
      b.keep(hs)
    })
  }
}

///|
test "bench/hotswap/fm_voice" (b : @bench.T) {
  let nodes_a = build_bench_fm_voice().analyze()
  let nodes_b = build_bench_minimal_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled_a = AudioPatch::compile(bench_unbound(nodes_a), ctx)
    let compiled_b = AudioPatch::compile(bench_unbound(nodes_b), ctx)
    let hs = LivePatch::from_audio(compiled_a, crossfade_samples=block_size)
    let use_b = Ref(true)
    b.bench(name="fm_voice/\{block_size}", fn() {
      let next = if use_b.val { compiled_b } else { compiled_a }
      use_b.val = !use_b.val
      try! hs.swap(next)
      hs.process(ctx)
      b.keep(hs)
    })
  }
}

///|
test "bench/hotswap/full_voice" (b : @bench.T) {
  let nodes_a = build_bench_full_voice().analyze()
  let nodes_b = build_bench_fm_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled_a = AudioPatch::compile(bench_unbound(nodes_a), ctx)
    let compiled_b = AudioPatch::compile(bench_unbound(nodes_b), ctx)
    let hs = LivePatch::from_audio(compiled_a, crossfade_samples=block_size)
    let use_b = Ref(true)
    b.bench(name="full_voice/\{block_size}", fn() {
      let next = if use_b.val { compiled_b } else { compiled_a }
      use_b.val = !use_b.val
      try! hs.swap(next)
      hs.process(ctx)
      b.keep(hs)
    })
  }
}

///|
test "bench/hotswap/stereo_chain" (b : @bench.T) {
  let nodes_a = build_bench_stereo_chain().analyze()
  let nodes_b = build_bench_stereo_chain_alt().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled_a = AudioPatch::compile(bench_unbound(nodes_a), ctx)
    let compiled_b = AudioPatch::compile(bench_unbound(nodes_b), ctx)
    let hs = LivePatch::from_audio(compiled_a, crossfade_samples=block_size)
    let use_b = Ref(true)
    b.bench(name="stereo_chain/\{block_size}", fn() {
      let next = if use_b.val { compiled_b } else { compiled_a }
      use_b.val = !use_b.val
      try! hs.swap(next)
      hs.process(ctx)
      b.keep(hs)
      b.keep(hs.right())
    })
  }
}

// ---- Topology edit benchmarks ----
// WHY topology edits trigger full recompilation internally: the topology
// controller holds the document and a compiled graph. Each edit batch edits
// the document, recompiles, and crossfades to the new graph. This makes
// topology edits much more expensive than hot-swap (which only swaps
// pre-compiled graphs).

///|
/// WHY Replace is stable across iterations: replacing a node preserves
/// node count and topology, so each iteration measures the same graph shape.
test "bench/topology/replace_node" (b : @bench.T) {
  let document = build_bench_fm_voice().document()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let tc = LivePatch::from_document(
      document,
      bench_no_bindings(),
      ctx,
      crossfade_samples=block_size,
    )
    let edit = PatchEdit::Replace("n0", DspNode::constant(3.0))
    b.bench(name="replace_node/\{block_size}", fn() {
      try! tc.edit_one(edit)
      tc.process(ctx)
      b.keep(tc)
    })
  }
}

///|
/// WHY insert+delete roundtrip: a bare insert benchmark would grow the
/// document by one node per iteration, making later iterations measure a
/// larger graph than earlier ones. Following each insert with a delete returns
/// the graph to its original size every two process() calls. A deleted name
/// is retired, so each round inserts under a new name. The cost measured is
/// one insert recompile + one delete recompile per iteration.
test "bench/topology/insert_delete_roundtrip" (b : @bench.T) {
  let document = build_bench_fm_voice().document()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let tc = LivePatch::from_document(
      document,
      bench_no_bindings(),
      ctx,
      crossfade_samples=block_size,
    )
    let mut round = 0
    b.bench(name="insert_delete_roundtrip/\{block_size}", fn() {
      round += 1
      let name = "bench_gain_\{round}"
      try! tc.edit([
        Add(name, DspNode::gain("n10", 0.9)),
        Replace("n11", DspNode::output(name)),
      ])
      tc.process(ctx)
      try! tc.edit_one(Remove(name))
      tc.process(ctx)
      b.keep(tc)
    })
  }
}

///|
/// Two operators whose carrier reads the modulator's scaled output as its
/// phase offset when `modulated`, and ignores it otherwise; the graphs are
/// the same size, so the difference is the phase input's cost.
fn build_bench_two_operator_nodes(modulated : Bool) -> GraphDocument raise {
  GraphDocument::of([
    ("mod_hz", DspNode::constant(660.0)),
    ("mod", DspNode::oscillator_from("mod_hz", Waveform::Sine)),
    ("index", DspNode::gain("mod", 0.3)),
    ("car_hz", DspNode::constant(220.0)),
    (
      "car",
      if modulated {
        DspNode::oscillator_from("car_hz", Waveform::Sine, phase="index")
      } else {
        DspNode::oscillator_from("car_hz", Waveform::Sine)
      },
    ),
    ("sum", DspNode::mix("car", "index")),
    ("out", DspNode::output("sum")),
  ])
}

///|
/// One operator modulating its own phase through a feedback edge, so it
/// renders sample by sample.
fn build_bench_self_modulated_nodes() -> GraphDocument raise {
  GraphDocument::of([
    ("hz", DspNode::constant(220.0)),
    ("op", DspNode::oscillator_from("hz", Waveform::Sine, phase="feedback")),
    ("feedback", DspNode::gain("op", 0.7)),
    ("out", DspNode::output("op")),
  ])
}

///|
test "bench/process/phase_modulation" (b : @bench.T) {
  let shapes = [
    ("two_operators_unmodulated", build_bench_two_operator_nodes(false)),
    ("two_operators_modulated", build_bench_two_operator_nodes(true)),
    ("self_modulated", build_bench_self_modulated_nodes()),
  ]
  for shape in shapes {
    let (name, nodes) = shape
    for block_size in bench_block_sizes {
      let ctx = DspContext(
        sample_rate=SampleRate(BENCH_SAMPLE_RATE),
        block_size~,
      )
      let compiled = AudioPatch::compile(
        bench_unbound(AnalyzedGraph::analyze(nodes)),
        ctx,
      )
      b.bench(name="\{name}/\{block_size}", fn() {
        compiled.process(ctx)
        b.keep(compiled)
      })
    }
  }
}
