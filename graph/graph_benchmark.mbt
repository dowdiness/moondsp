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
/// WHY exit_deliverable(): reuses the Phase 2 exit deliverable directly so
/// benchmark results stay comparable to the canonical "does it sound right?" graph.
fn build_bench_fm_voice() -> GraphBuilder {
  exit_deliverable()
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
  let compiled = Dsp::compile(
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
    let compiled = Dsp::compile(
      bench_unbound(AnalyzedGraph::analyze(document)),
      ctx,
    )
    let output = AudioBuffer::filled(128)
    compiled.process(ctx, [output])
    @debug.assert_eq(output.get(0), 5.0)
  }
}

///|
test "bench graph: minimal voice compiles" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let compiled = Dsp::compile(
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
  let compiled = Dsp::compile(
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
  let compiled = Dsp::compile(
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
  let compiled = Dsp::compile(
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
  let compiled = Dsp::compile(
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
  let compiled = Dsp::compile(
    bench_unbound(build_bench_stereo_chain().analyze()),
    ctx,
  )
  let hs = DspHotSwap::from_graph(compiled, crossfade_samples=128)
  hs.process(ctx, [AudioBuffer::filled(128), AudioBuffer::filled(128)])
}

// ---- Process benchmarks ----
// WHY separate compile per block_size: the compiled graph's internal buffer
// capacity is tied to the context's block_size (see compiled_block_size in
// graph.mbt). Reusing a graph compiled at 128 with a 64-sample context would
// hit the capacity check and zero the output.

///|
test "bench/process/runtime_control_fold_barrier_ab" (b : @bench.T) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  let folded = Dsp::compile(
    bench_unbound(
      AnalyzedGraph::analyze(build_bench_folded_control_equivalent_nodes()),
    ),
    ctx,
  )
  let retained_gain = Dsp::compile(
    bench_unbound(AnalyzedGraph::analyze(build_bench_retained_gain_nodes())),
    ctx,
  )
  let retained_clip = Dsp::compile(
    bench_unbound(AnalyzedGraph::analyze(build_bench_retained_clip_nodes())),
    ctx,
  )
  let folded_output = AudioBuffer::filled(128)
  let gain_output = AudioBuffer::filled(128)
  let clip_output = AudioBuffer::filled(128)
  let folded_outputs : FixedArray[AudioBuffer] = [folded_output]
  let gain_outputs : FixedArray[AudioBuffer] = [gain_output]
  let clip_outputs : FixedArray[AudioBuffer] = [clip_output]
  b.bench(name="folded_equivalent/128", fn() {
    folded.process(ctx, folded_outputs)
    b.keep(folded_output)
  })
  b.bench(name="retained_gain/128", fn() {
    retained_gain.process(ctx, gain_outputs)
    b.keep(gain_output)
  })
  b.bench(name="retained_clip/128", fn() {
    retained_clip.process(ctx, clip_outputs)
    b.keep(clip_output)
  })
}

///|
test "bench/process/passthrough" (b : @bench.T) {
  let nodes = build_bench_passthrough().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = Dsp::compile(bench_unbound(nodes), ctx)
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    b.bench(name="passthrough/\{block_size}", fn() {
      compiled.process(ctx, outputs)
      b.keep(output)
    })
  }
}

///|
test "bench/process/minimal_voice" (b : @bench.T) {
  let nodes = build_bench_minimal_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = Dsp::compile(bench_unbound(nodes), ctx)
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    b.bench(name="minimal_voice/\{block_size}", fn() {
      compiled.process(ctx, outputs)
      b.keep(output)
    })
  }
}

///|
test "bench/process/fm_voice" (b : @bench.T) {
  let nodes = build_bench_fm_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = Dsp::compile(bench_unbound(nodes), ctx)
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    b.bench(name="fm_voice/\{block_size}", fn() {
      compiled.process(ctx, outputs)
      b.keep(output)
    })
  }
}

///|
test "bench/process/full_voice" (b : @bench.T) {
  let nodes = build_bench_full_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = Dsp::compile(bench_unbound(nodes), ctx)
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    b.bench(name="full_voice/\{block_size}", fn() {
      compiled.process(ctx, outputs)
      b.keep(output)
    })
  }
}

///|
test "bench/process/feedback_voice" (b : @bench.T) {
  let nodes = build_bench_feedback_voice_nodes()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = Dsp::compile(
      bench_unbound(AnalyzedGraph::analyze(nodes)),
      ctx,
    )
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    b.bench(name="feedback_voice/\{block_size}", fn() {
      compiled.process(ctx, outputs)
      b.keep(output)
    })
  }
}

///|
test "bench/process/stereo_chain" (b : @bench.T) {
  let nodes = build_bench_stereo_chain().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled = Dsp::compile(bench_unbound(nodes), ctx)
    let left = AudioBuffer::filled(block_size)
    let right = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [left, right]
    b.bench(name="stereo_chain/\{block_size}", fn() {
      compiled.process(ctx, outputs)
      b.keep(left)
      b.keep(right)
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
    let compiled = try! Dsp::compile(bench_unbound(nodes), ctx)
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
    let compiled = try! Dsp::compile(bench_unbound(nodes), ctx)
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
    let compiled = try! Dsp::compile(bench_unbound(nodes), ctx)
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
    let compiled = try! Dsp::compile(bench_unbound(nodes), ctx)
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
    let compiled = try! Dsp::compile(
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
    let compiled = try! Dsp::compile(bench_unbound(nodes), ctx)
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
    let compiled_a = Dsp::compile(bench_unbound(nodes_a), ctx)
    let compiled_b = Dsp::compile(bench_unbound(nodes_b), ctx)
    let hs = DspHotSwap::from_graph(compiled_a, crossfade_samples=block_size)
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    let use_b = Ref(true)
    b.bench(name="minimal_voice/\{block_size}", fn() {
      let next = if use_b.val { compiled_b } else { compiled_a }
      use_b.val = !use_b.val
      hs.queue_swap(next).unwrap()
      hs.process(ctx, outputs)
      b.keep(output)
    })
  }
}

///|
test "bench/hotswap/fm_voice" (b : @bench.T) {
  let nodes_a = build_bench_fm_voice().analyze()
  let nodes_b = build_bench_minimal_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled_a = Dsp::compile(bench_unbound(nodes_a), ctx)
    let compiled_b = Dsp::compile(bench_unbound(nodes_b), ctx)
    let hs = DspHotSwap::from_graph(compiled_a, crossfade_samples=block_size)
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    let use_b = Ref(true)
    b.bench(name="fm_voice/\{block_size}", fn() {
      let next = if use_b.val { compiled_b } else { compiled_a }
      use_b.val = !use_b.val
      hs.queue_swap(next).unwrap()
      hs.process(ctx, outputs)
      b.keep(output)
    })
  }
}

///|
test "bench/hotswap/full_voice" (b : @bench.T) {
  let nodes_a = build_bench_full_voice().analyze()
  let nodes_b = build_bench_fm_voice().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled_a = Dsp::compile(bench_unbound(nodes_a), ctx)
    let compiled_b = Dsp::compile(bench_unbound(nodes_b), ctx)
    let hs = DspHotSwap::from_graph(compiled_a, crossfade_samples=block_size)
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    let use_b = Ref(true)
    b.bench(name="full_voice/\{block_size}", fn() {
      let next = if use_b.val { compiled_b } else { compiled_a }
      use_b.val = !use_b.val
      hs.queue_swap(next).unwrap()
      hs.process(ctx, outputs)
      b.keep(output)
    })
  }
}

///|
test "bench/hotswap/stereo_chain" (b : @bench.T) {
  let nodes_a = build_bench_stereo_chain().analyze()
  let nodes_b = build_bench_stereo_chain_alt().analyze()
  for block_size in bench_block_sizes {
    let ctx = DspContext(sample_rate=SampleRate(BENCH_SAMPLE_RATE), block_size~)
    let compiled_a = Dsp::compile(bench_unbound(nodes_a), ctx)
    let compiled_b = Dsp::compile(bench_unbound(nodes_b), ctx)
    let hs = DspHotSwap::from_graph(compiled_a, crossfade_samples=block_size)
    let left = AudioBuffer::filled(block_size)
    let right = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [left, right]
    let use_b = Ref(true)
    b.bench(name="stereo_chain/\{block_size}", fn() {
      let next = if use_b.val { compiled_b } else { compiled_a }
      use_b.val = !use_b.val
      hs.queue_swap(next).unwrap()
      hs.process(ctx, outputs)
      b.keep(left)
      b.keep(right)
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
    let tc = DspTopologyController::from_document(
      document,
      bench_no_bindings(),
      ctx,
      crossfade_samples=block_size,
    )
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    let edit = GraphTopologyEdit::Replace("n0", DspNode::constant(3.0))
    b.bench(name="replace_node/\{block_size}", fn() {
      tc.queue_topology_edit(edit).unwrap()
      tc.process(ctx, outputs)
      b.keep(output)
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
    let tc = DspTopologyController::from_document(
      document,
      bench_no_bindings(),
      ctx,
      crossfade_samples=block_size,
    )
    let output = AudioBuffer::filled(block_size)
    let outputs : FixedArray[AudioBuffer] = [output]
    let mut round = 0
    b.bench(name="insert_delete_roundtrip/\{block_size}", fn() {
      round += 1
      let name = "bench_gain_\{round}"
      tc
      .queue_topology_edits([
        Insert(name, DspNode::gain("n10", 0.9)),
        Replace("n11", DspNode::output(name)),
      ])
      .unwrap()
      tc.process(ctx, outputs)
      tc.queue_topology_edit(Delete(name)).unwrap()
      tc.process(ctx, outputs)
      b.keep(output)
    })
  }
}
