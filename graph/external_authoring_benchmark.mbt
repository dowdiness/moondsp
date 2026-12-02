///|
priv enum BenchExternalGraphKind {
  MonoExternalGraph
  StereoExternalGraph
}

///|
/// Generated fixture for external-authoring benchmarks.
///
/// Fields keep the named nodes and declared control keys together so each
/// benchmark isolates one boundary step without rebuilding unrelated
/// authoring metadata in the timed closure.
priv struct BenchExternalAuthoringFixture {
  name : String
  graph_kind : BenchExternalGraphKind
  nodes : Array[(String, DspNode)]
  control_keys : Array[String]
  control_nodes : Array[String]
  control_params : Array[GraphParam]
  shape_rewire_target : String
  shape_rewire_slot : GraphTopologyInputSlot
  shape_rewire_source : String
  shape_rewire_restore : String
}

///|
priv struct BenchExternalFixtureBuilder {
  nodes : Array[(String, DspNode)]
  control_keys : Array[String]
  control_nodes : Array[String]
  control_params : Array[GraphParam]
}

///|
fn BenchExternalFixtureBuilder::BenchExternalFixtureBuilder(
  node_capacity~ : Int32,
  control_capacity~ : Int32,
) -> BenchExternalFixtureBuilder {
  {
    nodes: Array(capacity=node_capacity),
    control_keys: Array(capacity=control_capacity),
    control_nodes: Array(capacity=control_capacity),
    control_params: Array(capacity=control_capacity),
  }
}

///|
/// Add `node`, named after its position; returns its name.
fn BenchExternalFixtureBuilder::push_node(
  self : BenchExternalFixtureBuilder,
  node : DspNode,
) -> String {
  let name = "bench:node:\{self.nodes.length()}"
  self.nodes.push((name, node))
  name
}

///|
fn BenchExternalFixtureBuilder::push_control(
  self : BenchExternalFixtureBuilder,
  key : String,
  node : String,
  param : GraphParam,
) -> Unit {
  self.control_keys.push(key)
  self.control_nodes.push(node)
  self.control_params.push(param)
}

///|
fn BenchExternalFixtureBuilder::finish(
  self : BenchExternalFixtureBuilder,
  name : String,
  graph_kind : BenchExternalGraphKind,
  shape_rewire_target : String,
  shape_rewire_slot : GraphTopologyInputSlot,
  shape_rewire_source : String,
  shape_rewire_restore : String,
) -> BenchExternalAuthoringFixture {
  {
    name,
    graph_kind,
    nodes: self.nodes,
    control_keys: self.control_keys,
    control_nodes: self.control_nodes,
    control_params: self.control_params,
    shape_rewire_target,
    shape_rewire_slot,
    shape_rewire_source,
    shape_rewire_restore,
  }
}

///|
fn build_bench_external_authoring_fixture(
  name : String,
  stage_count : Int32,
) -> BenchExternalAuthoringFixture {
  let builder = BenchExternalFixtureBuilder(
    node_capacity=stage_count + 2,
    control_capacity=stage_count,
  )
  let mut previous = builder.push_node(
    DspNode::oscillator(Waveform::Saw, 220.0),
  )
  for stage in 0..<stage_count {
    let (node, param) = match stage % 3 {
      0 => (DspNode::gain(previous, 0.7), GraphParam::Amount)
      1 =>
        (
          DspNode::biquad(
            input=previous,
            mode=BiquadMode::LowPass,
            cutoff_hz=900.0 + stage.to_double(),
            q=0.707,
          ),
          GraphParam::Cutoff,
        )
      _ => (DspNode::clip(previous, 0.9), GraphParam::Threshold)
    }
    let stage_node = builder.push_node(node)
    builder.push_control("p:\{stage}", stage_node, param)
    previous = stage_node
  }
  let output_index = builder.push_node(DspNode::output(previous))
  builder.finish(
    name,
    BenchExternalGraphKind::MonoExternalGraph,
    output_index,
    GraphTopologyInputSlot::Input0,
    "bench:node:0",
    previous,
  )
}

///|
fn bench_external_authoring_fixtures() -> Array[BenchExternalAuthoringFixture] {
  [
    build_bench_external_authoring_fixture("small_10_nodes", 8),
    build_bench_external_authoring_fixture("medium_34_nodes", 32),
    build_bench_external_authoring_fixture("large_130_nodes", 128),
  ]
}

///|
fn build_bench_external_branch_fanout_fixture() -> BenchExternalAuthoringFixture {
  let builder = BenchExternalFixtureBuilder(
    node_capacity=11,
    control_capacity=6,
  )
  let osc = builder.push_node(DspNode::oscillator(Waveform::Saw, 220.0))
  let pre_gain = builder.push_node(DspNode::gain(osc, 0.72))
  builder.push_control("branch:pre_gain", pre_gain, Amount)
  let branch_filter = builder.push_node(
    DspNode::biquad(
      input=pre_gain,
      mode=BiquadMode::LowPass,
      cutoff_hz=1400.0,
      q=0.707,
    ),
  )
  builder.push_control("branch:filter_cutoff", branch_filter, Cutoff)
  let filter_gain = builder.push_node(DspNode::gain(branch_filter, 0.55))
  builder.push_control("branch:filter_gain", filter_gain, Amount)
  let branch_delay = builder.push_node(
    DspNode::delay(input=pre_gain, max_delay=0.1, delay=0.01875, feedback=0.22),
  )
  builder.push_control("branch:delay_feedback", branch_delay, Feedback)
  let delayed_clip = builder.push_node(DspNode::clip(branch_delay, 0.85))
  builder.push_control("branch:delay_clip", delayed_clip, Threshold)
  let noise = builder.push_node(DspNode::noise(91U))
  let noise_gain = builder.push_node(DspNode::gain(noise, 0.16))
  builder.push_control("branch:noise_gain", noise_gain, Amount)
  let wet_mix = builder.push_node(DspNode::mix(filter_gain, delayed_clip))
  let final_mix = builder.push_node(DspNode::mix(wet_mix, noise_gain))
  ignore(builder.push_node(DspNode::output(final_mix)))
  builder.finish(
    "branch_fanout_11_nodes",
    BenchExternalGraphKind::MonoExternalGraph,
    branch_filter,
    GraphTopologyInputSlot::Input0,
    osc,
    pre_gain,
  )
}

///|
fn build_bench_external_mix_bus_fixture() -> BenchExternalAuthoringFixture {
  let builder = BenchExternalFixtureBuilder(
    node_capacity=17,
    control_capacity=8,
  )
  let osc_a = builder.push_node(DspNode::oscillator(Waveform::Saw, 110.0))
  let gain_a = builder.push_node(DspNode::gain(osc_a, 0.45))
  builder.push_control("mix:a_gain", gain_a, Amount)
  let osc_b = builder.push_node(DspNode::oscillator(Waveform::Square, 220.0))
  let gain_b = builder.push_node(DspNode::gain(osc_b, 0.32))
  builder.push_control("mix:b_gain", gain_b, Amount)
  let noise = builder.push_node(DspNode::noise(123U))
  let noise_filter = builder.push_node(
    DspNode::biquad(
      input=noise,
      mode=BiquadMode::HighPass,
      cutoff_hz=1800.0,
      q=0.8,
    ),
  )
  builder.push_control("mix:noise_filter", noise_filter, Cutoff)
  let noise_gain = builder.push_node(DspNode::gain(noise_filter, 0.18))
  builder.push_control("mix:noise_gain", noise_gain, Amount)
  let osc_c = builder.push_node(DspNode::oscillator(Waveform::Triangle, 330.0))
  let clipped_c = builder.push_node(DspNode::clip(osc_c, 0.7))
  builder.push_control("mix:c_clip", clipped_c, Threshold)
  let mix_ab = builder.push_node(DspNode::mix(gain_a, gain_b))
  let mix_noise_c = builder.push_node(DspNode::mix(noise_gain, clipped_c))
  let bus_mix = builder.push_node(DspNode::mix(mix_ab, mix_noise_c))
  let bus_filter = builder.push_node(
    DspNode::biquad(
      input=bus_mix,
      mode=BiquadMode::LowPass,
      cutoff_hz=2400.0,
      q=0.707,
    ),
  )
  builder.push_control("mix:bus_filter", bus_filter, Cutoff)
  let bus_delay = builder.push_node(
    DspNode::delay(
      input=bus_filter,
      max_delay=0.15,
      delay=0.0375,
      feedback=0.18,
    ),
  )
  builder.push_control("mix:bus_delay", bus_delay, Feedback)
  let wet_bus = builder.push_node(DspNode::mix(bus_mix, bus_delay))
  let limited = builder.push_node(DspNode::clip(wet_bus, 0.92))
  builder.push_control("mix:limiter", limited, Threshold)
  ignore(builder.push_node(DspNode::output(limited)))
  builder.finish(
    "mix_bus_17_nodes",
    BenchExternalGraphKind::MonoExternalGraph,
    bus_filter,
    GraphTopologyInputSlot::Input0,
    mix_ab,
    bus_mix,
  )
}

///|
fn build_bench_external_terminal_stereo_fixture() -> BenchExternalAuthoringFixture {
  let builder = BenchExternalFixtureBuilder(
    node_capacity=15,
    control_capacity=9,
  )
  let osc = builder.push_node(DspNode::oscillator(Waveform::Saw, 196.0))
  let filter = builder.push_node(
    DspNode::biquad(
      input=osc,
      mode=BiquadMode::LowPass,
      cutoff_hz=1600.0,
      q=0.707,
    ),
  )
  builder.push_control("stereo:filter", filter, Cutoff)
  let voice_gain = builder.push_node(DspNode::gain(filter, 0.6))
  builder.push_control("stereo:voice_gain", voice_gain, Amount)
  let noise = builder.push_node(DspNode::noise(321U))
  let noise_gain = builder.push_node(DspNode::gain(noise, 0.08))
  builder.push_control("stereo:noise_gain", noise_gain, Amount)
  let dry_mix = builder.push_node(DspNode::mix(voice_gain, noise_gain))
  let mono_delay = builder.push_node(
    DspNode::delay(input=dry_mix, max_delay=0.1, delay=0.025, feedback=0.15),
  )
  builder.push_control("stereo:mono_delay", mono_delay, Feedback)
  let wet_mix = builder.push_node(DspNode::mix(dry_mix, mono_delay))
  let clipped = builder.push_node(DspNode::clip(wet_mix, 0.88))
  builder.push_control("stereo:mono_clip", clipped, Threshold)
  let pan = builder.push_node(DspNode::pan(clipped, -0.2))
  builder.push_control("stereo:pan", pan, Position)
  let stereo_filter = builder.push_node(
    DspNode::biquad(
      input=pan,
      mode=BiquadMode::LowPass,
      cutoff_hz=2600.0,
      q=0.707,
    ),
  )
  builder.push_control("stereo:stereo_filter", stereo_filter, Cutoff)
  let stereo_delay = builder.push_node(
    DspNode::delay(input=stereo_filter, max_delay=0.2, delay=0.05, feedback=0.2),
  )
  builder.push_control("stereo:stereo_delay", stereo_delay, Feedback)
  let stereo_gain = builder.push_node(DspNode::gain(stereo_delay, 0.8))
  builder.push_control("stereo:stereo_gain", stereo_gain, Amount)
  let stereo_clip = builder.push_node(DspNode::clip(stereo_gain, 0.92))
  let stereo_output = builder.push_node(DspNode::output(stereo_clip))
  builder.finish(
    "terminal_stereo_15_nodes",
    BenchExternalGraphKind::StereoExternalGraph,
    stereo_output,
    GraphTopologyInputSlot::Input0,
    stereo_gain,
    stereo_clip,
  )
}

///|
/// Feedback fixture with no dead authoring nodes.
///
/// WHY no unused frequency constant: topology-controller benchmarks compile raw
/// authoring arrays to preserve control indices, so dead nodes would be rejected
/// instead of optimized away. The forward `mix(filter, gain)` input still gives
/// the compiler a safe feedback edge to route.
fn build_bench_external_feedback_loop_fixture() -> BenchExternalAuthoringFixture {
  let builder = BenchExternalFixtureBuilder(node_capacity=6, control_capacity=3)
  let osc = builder.push_node(DspNode::oscillator(Waveform::Saw, 440.0))
  let filter = builder.push_node(
    DspNode::biquad(
      input=osc,
      mode=BiquadMode::LowPass,
      cutoff_hz=1000.0,
      q=0.707,
    ),
  )
  builder.push_control("feedback:filter", filter, Cutoff)
  let loop_mix = builder.push_node(DspNode::mix(filter, "bench:node:4"))
  let delay = builder.push_node(
    DspNode::delay(input=loop_mix, max_delay=0.1, delay=0.05, feedback=0.0),
  )
  builder.push_control("feedback:delay_feedback", delay, Feedback)
  let gain = builder.push_node(DspNode::gain(delay, 0.5))
  builder.push_control("feedback:return_gain", gain, Amount)
  let output = builder.push_node(DspNode::output(gain))
  builder.finish(
    "feedback_loop_6_nodes",
    BenchExternalGraphKind::MonoExternalGraph,
    output,
    GraphTopologyInputSlot::Input0,
    delay,
    gain,
  )
}

///|
fn bench_external_realistic_authoring_fixtures() -> Array[
  BenchExternalAuthoringFixture,
] {
  [
    build_bench_external_branch_fanout_fixture(),
    build_bench_external_mix_bus_fixture(),
    build_bench_external_terminal_stereo_fixture(),
    build_bench_external_feedback_loop_fixture(),
  ]
}

///|
fn bench_external_doc(fixture : BenchExternalAuthoringFixture) -> GraphDocument {
  bench_external_document(fixture.nodes)
}

///|
fn bench_external_document(nodes : Array[(String, DspNode)]) -> GraphDocument {
  GraphDocument::of(nodes) catch {
    error => abort("expected generated graph doc, got \{error}")
  }
}

///|
fn bench_external_edit(
  doc : GraphDocument,
  edits : Array[GraphTopologyEdit],
  label : String,
) -> GraphDocument {
  doc.edit(edits) catch {
    error => abort("expected \{label} to apply, got \{error}")
  }
}

///|
fn bench_external_bindings(
  fixture : BenchExternalAuthoringFixture,
) -> Array[ControlBinding[String]] {
  Array::makei(fixture.control_keys.length(), i => {
    ControlBinding::graph(
      key=fixture.control_keys[i],
      node=fixture.control_nodes[i],
      param=fixture.control_params[i],
    )
  })
}

///|
fn bench_external_binding_map(
  fixture : BenchExternalAuthoringFixture,
) -> ControlBindingMap[String] {
  let template = AnalyzedGraph::analyze(bench_external_doc(fixture))
  BoundTemplate::of(template, bench_external_bindings(fixture))
  .unwrap()
  .bindings()
}

///|
fn bench_external_control_values(
  fixture : BenchExternalAuthoringFixture,
  offset : Double,
) -> Map[String, Double] {
  let controls : Map[String, Double] = Map([])
  for i in 0..<fixture.control_keys.length() {
    controls[fixture.control_keys[i]] = 0.5 +
      offset +
      (i % 5).to_double() * 0.01
  }
  controls
}

///|
fn bench_external_control_batch(
  fixture : BenchExternalAuthoringFixture,
  offset : Double,
) -> Array[GraphControl] {
  Array::makei(fixture.control_nodes.length(), i => {
    GraphControl::set_param(
      fixture.control_nodes[i],
      fixture.control_params[i],
      0.5 + offset,
    )
  })
}

///|
fn bench_external_name(
  fixture : BenchExternalAuthoringFixture,
  from_end : Int32,
) -> String {
  fixture.nodes[fixture.nodes.length() - from_end].0
}

///|
fn bench_external_replace_roundtrip(
  doc : GraphDocument,
  fixture : BenchExternalAuthoringFixture,
) -> GraphDocument {
  let (target, original) = fixture.nodes[1]
  let replaced = bench_external_edit(
    doc,
    [
      GraphTopologyEdit::replace_node(
        target,
        DspNode::gain(fixture.nodes[0].0, 0.55),
      ),
    ],
    "replace edit",
  )
  bench_external_edit(
    replaced,
    [GraphTopologyEdit::replace_node(target, original)],
    "replace roundtrip",
  )
}

///|
fn bench_external_add_roundtrip(
  doc : GraphDocument,
  fixture : BenchExternalAuthoringFixture,
) -> GraphDocument {
  let output = bench_external_name(fixture, 1)
  let inserted = "bench:inserted:add"
  let added = bench_external_edit(
    doc,
    [
      GraphTopologyEdit::insert_node(
        inserted,
        DspNode::gain(output, 0.8),
        retarget=output,
        slot=Input0,
      ),
    ],
    "insert edit",
  )
  bench_external_edit(
    added,
    [
      GraphTopologyEdit::delete_node(
        inserted,
        retarget=output,
        slot=Input0,
        replacement=inserted,
      ),
    ],
    "add roundtrip",
  )
}

///|
fn bench_external_remove_roundtrip(
  doc : GraphDocument,
  fixture : BenchExternalAuthoringFixture,
) -> GraphDocument {
  let output = bench_external_name(fixture, 1)
  let (deleted, node) = fixture.nodes[fixture.nodes.length() - 2]
  let removed = bench_external_edit(
    doc,
    [
      GraphTopologyEdit::delete_node(
        deleted,
        retarget=output,
        slot=Input0,
        replacement=deleted,
      ),
    ],
    "delete edit",
  )
  bench_external_edit(
    removed,
    [
      GraphTopologyEdit::insert_node(
        "bench:inserted:restore",
        node,
        retarget=output,
        slot=Input0,
      ),
    ],
    "remove roundtrip",
  )
}

///|
fn bench_external_rewire_roundtrip(
  doc : GraphDocument,
  fixture : BenchExternalAuthoringFixture,
) -> GraphDocument {
  let target = bench_external_name(fixture, 2)
  let rewired = bench_external_edit(
    doc,
    [GraphTopologyEdit::rewire_input(target, Input0, fixture.nodes[0].0)],
    "rewire edit",
  )
  bench_external_edit(
    rewired,
    [
      GraphTopologyEdit::rewire_input(
        target,
        Input0,
        bench_external_name(fixture, 3),
      ),
    ],
    "rewire roundtrip",
  )
}

///|
fn bench_external_shape_rewire_doc(
  doc : GraphDocument,
  fixture : BenchExternalAuthoringFixture,
) -> GraphDocument {
  bench_external_edit(
    doc,
    [
      GraphTopologyEdit::rewire_input(
        fixture.shape_rewire_target,
        fixture.shape_rewire_slot,
        fixture.shape_rewire_source,
      ),
    ],
    "realistic shape rewire",
  )
}

///|
fn bench_external_shape_rewire_roundtrip(
  doc : GraphDocument,
  fixture : BenchExternalAuthoringFixture,
) -> GraphDocument {
  bench_external_edit(
    bench_external_shape_rewire_doc(doc, fixture),
    [
      GraphTopologyEdit::rewire_input(
        fixture.shape_rewire_target,
        fixture.shape_rewire_slot,
        fixture.shape_rewire_restore,
      ),
    ],
    "realistic shape rewire roundtrip",
  )
}

///|
fn bench_external_template_analyze_group(
  b : @bench.T,
  fixtures : Array[BenchExternalAuthoringFixture],
) -> Unit {
  for fixture in fixtures {
    let doc = bench_external_doc(fixture)
    b.bench(name=fixture.name, fn() {
      let template = AnalyzedGraph::analyze(doc)
      b.keep(template)
    })
  }
}

///|
fn bench_external_control_binding_generation_group(
  b : @bench.T,
  fixtures : Array[BenchExternalAuthoringFixture],
) -> Unit {
  for fixture in fixtures {
    b.bench(name=fixture.name, fn() {
      let bindings = bench_external_bindings(fixture)
      b.keep(bindings)
    })
  }
}

///|
fn bench_external_control_binding_validation_group(
  b : @bench.T,
  fixtures : Array[BenchExternalAuthoringFixture],
) -> Unit {
  for fixture in fixtures {
    let template = AnalyzedGraph::analyze(bench_external_doc(fixture))
    let bindings = bench_external_bindings(fixture)
    b.bench(name=fixture.name, fn() {
      let bound = BoundTemplate::of(template, bindings)
      b.keep(bound)
    })
  }
}

///|
fn bench_external_string_control_resolution_group(
  b : @bench.T,
  fixtures : Array[BenchExternalAuthoringFixture],
) -> Unit {
  for fixture in fixtures {
    let bindings = bench_external_binding_map(fixture)
    let controls_a = bench_external_control_values(fixture, 0.01)
    let controls_b = bench_external_control_values(fixture, 0.02)
    let use_b = Ref(false)
    b.bench(name=fixture.name, fn() {
      let controls = if use_b.val { controls_b } else { controls_a }
      use_b.val = !use_b.val
      let batch = bindings.resolve_controls(key => controls.get(key))
      b.keep(batch)
    })
  }
}

///|
fn[T, E] bench_expect_err(result : Result[T, E], label : String) -> E {
  match result {
    Err(error) => error
    Ok(_) => abort("expected \{label} to reject")
  }
}

///|
fn bench_external_control_binding_rejection(
  b : @bench.T,
  make_bindings : (BenchExternalAuthoringFixture) -> Array[
    ControlBinding[String],
  ],
  label : String,
) -> Unit {
  for fixture in bench_external_authoring_fixtures() {
    let template = AnalyzedGraph::analyze(bench_external_doc(fixture))
    let bindings = make_bindings(fixture)
    b.bench(name=fixture.name, fn() {
      let error = bench_expect_err(BoundTemplate::of(template, bindings), label)
      b.keep(error)
    })
  }
}

///|
fn bench_external_compile_result_rejection(
  b : @bench.T,
  make_template : (BenchExternalAuthoringFixture) -> AnalyzedGraph,
  label : String,
) -> Unit raise {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let template = make_template(fixture)
    b.bench(name=fixture.name, fn() {
      let error = bench_expect_err(Dsp::compile_result(template, ctx), label)
      b.keep(error)
    })
  }
}

///|
fn bench_external_bindings_with(
  fixture : BenchExternalAuthoringFixture,
  binding : ControlBinding[String],
) -> Array[ControlBinding[String]] {
  let bindings = bench_external_bindings(fixture)
  bindings.push(binding)
  bindings
}

///|
fn bench_external_unknown_node_bindings(
  fixture : BenchExternalAuthoringFixture,
) -> Array[ControlBinding[String]] {
  bench_external_bindings_with(
    fixture,
    ControlBinding::graph(
      key="diagnostic:unknown-node",
      node="bench:missing",
      param=GraphParam::Amount,
    ),
  )
}

///|
fn bench_external_invalid_param_bindings(
  fixture : BenchExternalAuthoringFixture,
) -> Array[ControlBinding[String]] {
  bench_external_bindings_with(
    fixture,
    ControlBinding::graph(
      key="diagnostic:invalid-param",
      node=fixture.nodes[1].0,
      param=GraphParam::Cutoff,
    ),
  )
}

///|
fn bench_external_duplicate_key_bindings(
  fixture : BenchExternalAuthoringFixture,
) -> Array[ControlBinding[String]] {
  bench_external_bindings_with(
    fixture,
    ControlBinding::graph(
      key=fixture.control_keys[0],
      node=fixture.nodes[1].0,
      param=GraphParam::Amount,
    ),
  )
}

///|
fn bench_external_invalid_param_batch(
  fixture : BenchExternalAuthoringFixture,
  offset : Double,
) -> Array[GraphControl] {
  let controls = bench_external_control_batch(fixture, offset)
  // Node 3 is the first generated Clip stage in all benchmark fixtures.
  controls.push(
    GraphControl::set_param(fixture.nodes[3].0, GraphParam::Threshold, -1.0),
  )
  controls
}

///|
/// An oscillator has no input to rewire.
fn bench_external_invalid_topology_edit() -> GraphTopologyEdit {
  GraphTopologyEdit::rewire_input("bench:node:0", Input0, "bench:node:1")
}

///|
fn bench_external_valid_replace_edit(amount : Double) -> GraphTopologyEdit {
  GraphTopologyEdit::replace_node(
    "bench:node:1",
    DspNode::gain("bench:node:0", amount),
  )
}

///|
fn bench_external_invalid_topology_edit_batch() -> Array[GraphTopologyEdit] {
  [
    bench_external_valid_replace_edit(0.55),
    bench_external_invalid_topology_edit(),
  ]
}

///|
/// Replaces the output, so the graph has none.
fn bench_external_recompile_rejected_topology_edit(
  fixture : BenchExternalAuthoringFixture,
) -> GraphTopologyEdit {
  GraphTopologyEdit::replace_node(
    bench_external_name(fixture, 1),
    DspNode::gain(bench_external_name(fixture, 2), 0.5),
  )
}

///|
fn bench_external_invalid_doc_rewire(
  doc : GraphDocument,
  fixture : BenchExternalAuthoringFixture,
) -> GraphDocumentError {
  try
    doc.edit([
      GraphTopologyEdit::rewire_input(
        fixture.nodes[0].0,
        Input0,
        fixture.nodes[1].0,
      ),
    ])
  catch {
    error => error
  } noraise {
    _ => abort("expected invalid topology document rewire")
  }
}

///|
fn bench_external_missing_output_template(
  fixture : BenchExternalAuthoringFixture,
) -> AnalyzedGraph {
  let nodes = fixture.nodes.copy()
  ignore(nodes.pop())
  AnalyzedGraph::analyze(bench_external_document(nodes))
}

///|
fn bench_external_multiple_outputs_template(
  fixture : BenchExternalAuthoringFixture,
) -> AnalyzedGraph {
  let nodes = fixture.nodes.copy()
  nodes.push(
    ("bench:extra_out", DspNode::output(bench_external_name(fixture, 2))),
  )
  AnalyzedGraph::analyze(bench_external_document(nodes))
}

///|
fn bench_external_invalid_param_template(
  fixture : BenchExternalAuthoringFixture,
) -> AnalyzedGraph {
  let nodes = fixture.nodes.copy()
  nodes[1] = (nodes[1].0, DspNode::gain(nodes[0].0, 0.0 / 0.0))
  AnalyzedGraph::analyze(bench_external_document(nodes))
}

///|
test "bench graph: external authoring fixtures compile, bind, and edit" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    assert_true(doc.length() == fixture.nodes.length())
    let template = AnalyzedGraph::analyze(doc)
    let bindings = BoundTemplate::of(template, bench_external_bindings(fixture))
      .unwrap()
      .bindings()
    assert_true(bindings.length() == fixture.control_keys.length())
    let compiled = Dsp::compile(AnalyzedGraph::analyze(doc), ctx).unwrap()
    compiled
    .apply_controls(bench_external_control_batch(fixture, 0.01))
    .unwrap()
    assert_true(
      bench_external_replace_roundtrip(doc, fixture).length() ==
      fixture.nodes.length(),
    )
    assert_true(
      bench_external_add_roundtrip(doc, fixture).length() ==
      fixture.nodes.length(),
    )
    assert_true(
      bench_external_remove_roundtrip(doc, fixture).length() ==
      fixture.nodes.length(),
    )
    assert_true(
      bench_external_rewire_roundtrip(doc, fixture).length() ==
      fixture.nodes.length(),
    )
  }
}

///|
test "bench graph: external authoring diagnostic fixtures reject safely" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    let template = AnalyzedGraph::analyze(doc)
    assert_true(
      BoundTemplate::of(template, bench_external_unknown_node_bindings(fixture))
      is Err(_),
    )
    assert_true(
      BoundTemplate::of(
        template,
        bench_external_invalid_param_bindings(fixture),
      )
      is Err(_),
    )
    assert_true(
      BoundTemplate::of(
        template,
        bench_external_duplicate_key_bindings(fixture),
      )
      is Err(_),
    )
    ignore(bench_external_invalid_doc_rewire(doc, fixture))
    assert_true(doc.length() == fixture.nodes.length())
    assert_true(
      Dsp::compile_result(bench_external_missing_output_template(fixture), ctx)
      is Err(_),
    )
    assert_true(
      Dsp::compile_result(
        bench_external_multiple_outputs_template(fixture),
        ctx,
      )
      is Err(_),
    )
    assert_true(
      Dsp::compile_result(bench_external_invalid_param_template(fixture), ctx)
      is Err(_),
    )
    let compiled = Dsp::compile(template, ctx).unwrap()
    assert_true(
      compiled.apply_controls(bench_external_invalid_param_batch(fixture, 0.01))
      is Err(_),
    )
    assert_true(
      compiled.apply_controls(bench_external_control_batch(fixture, 0.02))
      is Ok(_),
    )
    let controller = DspTopologyController::from_document(
      bench_external_doc(fixture),
      ctx,
      crossfade_samples=128,
    ).unwrap()
    assert_true(
      controller.apply_controls(
        bench_external_invalid_param_batch(fixture, 0.03),
      )
      is Err(_),
    )
    assert_true(
      controller.apply_controls(bench_external_control_batch(fixture, 0.04))
      is Ok(_),
    )
    assert_true(
      controller.queue_topology_edit(bench_external_invalid_topology_edit())
      is Err(_),
    )
    assert_true(
      controller.queue_topology_edit(bench_external_valid_replace_edit(0.55))
      is Ok(_),
    )
    let recompile_controller = DspTopologyController::from_document(
      bench_external_doc(fixture),
      ctx,
      crossfade_samples=128,
    ).unwrap()
    assert_true(
      recompile_controller.queue_topology_edit(
        bench_external_recompile_rejected_topology_edit(fixture),
      )
      is Err(_),
    )
    assert_true(
      recompile_controller.queue_topology_edit(
        bench_external_valid_replace_edit(0.56),
      )
      is Ok(_),
    )
  }
}

///|
test "bench graph: realistic external authoring fixtures compile, bind, and edit" {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_realistic_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    assert_true(doc.length() == fixture.nodes.length())
    let template = AnalyzedGraph::analyze(doc)
    let bindings = BoundTemplate::of(template, bench_external_bindings(fixture))
      .unwrap()
      .bindings()
    assert_true(bindings.length() == fixture.control_keys.length())
    let controls = bench_external_control_batch(fixture, 0.01)
    let edited_doc = bench_external_shape_rewire_doc(doc, fixture)
    let edited_template = AnalyzedGraph::analyze(edited_doc)
    let edited_bindings = BoundTemplate::of(
        edited_template,
        bench_external_bindings(fixture),
      )
      .unwrap()
      .bindings()
    assert_true(edited_bindings.length() == fixture.control_keys.length())
    match fixture.graph_kind {
      MonoExternalGraph => {
        let compiled = Dsp::compile(AnalyzedGraph::analyze(doc), ctx).unwrap()
        compiled.apply_controls(controls).unwrap()
        let edited_compiled = Dsp::compile(
          AnalyzedGraph::analyze(edited_doc),
          ctx,
        ).unwrap()
        edited_compiled.apply_controls(controls).unwrap()
      }
      StereoExternalGraph => {
        let compiled = StereoDsp::compile(AnalyzedGraph::analyze(doc), ctx).unwrap()
        compiled.apply_controls(controls).unwrap()
        let edited_compiled = StereoDsp::compile(
          AnalyzedGraph::analyze(edited_doc),
          ctx,
        ).unwrap()
        edited_compiled.apply_controls(controls).unwrap()
      }
    }
    assert_true(
      bench_external_shape_rewire_roundtrip(doc, fixture).length() ==
      fixture.nodes.length(),
    )
  }
}

// ---- External authoring/control benchmarks ----
// WHY separate from process(): these measure editor/control-thread work from
// the Mini/graph authoring boundary, not audio block processing. Parser,
// lowering, template analysis, binding validation, compile, and hot-swap setup
// may allocate; only precompiled process/apply at block boundaries belongs on
// the audio callback.

///|
test "bench/external_authoring/template_analyze" (b : @bench.T) {
  bench_external_template_analyze_group(b, bench_external_authoring_fixtures())
}

///|
test "bench/external_authoring/control_binding_generation" (b : @bench.T) {
  bench_external_control_binding_generation_group(
    b,
    bench_external_authoring_fixtures(),
  )
}

///|
test "bench/external_authoring/control_binding_validation" (b : @bench.T) {
  bench_external_control_binding_validation_group(
    b,
    bench_external_authoring_fixtures(),
  )
}

///|
test "bench/external_authoring/string_control_resolution" (b : @bench.T) {
  bench_external_string_control_resolution_group(
    b,
    bench_external_authoring_fixtures(),
  )
}

///|
test "bench/external_control/apply_param_batch_compiled" (b : @bench.T) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let compiled = Dsp::compile(
      AnalyzedGraph::analyze(bench_external_doc(fixture)),
      ctx,
    ).unwrap()
    let controls_a = bench_external_control_batch(fixture, 0.01)
    let controls_b = bench_external_control_batch(fixture, 0.02)
    let use_b = Ref(false)
    b.bench(name=fixture.name, fn() {
      let controls = if use_b.val { controls_b } else { controls_a }
      use_b.val = !use_b.val
      compiled.apply_controls(controls).unwrap()
      b.keep(compiled)
    })
  }
}

///|
test "bench/external_control/apply_param_batch_topology_controller" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let controller = DspTopologyController::from_document(
      bench_external_doc(fixture),
      ctx,
      crossfade_samples=128,
    ).unwrap()
    let controls_a = bench_external_control_batch(fixture, 0.01)
    let controls_b = bench_external_control_batch(fixture, 0.02)
    let use_b = Ref(false)
    b.bench(name=fixture.name, fn() {
      let controls = if use_b.val { controls_b } else { controls_a }
      use_b.val = !use_b.val
      controller.apply_controls(controls).unwrap()
      b.keep(controller)
    })
  }
}

///|
test "bench/external_authoring/topology_doc_roundtrips" (b : @bench.T) {
  for fixture in bench_external_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    let fixture_name = fixture.name
    b.bench(name="replace_node/\{fixture_name}", fn() {
      let edited = bench_external_replace_roundtrip(doc, fixture)
      b.keep(edited)
    })
    b.bench(name="add_node/\{fixture_name}", fn() {
      let edited = bench_external_add_roundtrip(doc, fixture)
      b.keep(edited)
    })
    b.bench(name="remove_node/\{fixture_name}", fn() {
      let edited = bench_external_remove_roundtrip(doc, fixture)
      b.keep(edited)
    })
    b.bench(name="reconnect_edge/\{fixture_name}", fn() {
      let edited = bench_external_rewire_roundtrip(doc, fixture)
      b.keep(edited)
    })
  }
}

///|
test "bench/external_authoring/compile_prepared_template_change" (b : @bench.T) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    let edited_doc = bench_external_edit(
      doc,
      [bench_external_valid_replace_edit(0.55)],
      "prepared template edit",
    )
    let template_a = AnalyzedGraph::analyze(doc)
    let template_b = AnalyzedGraph::analyze(edited_doc)
    let use_b = Ref(false)
    b.bench(name=fixture.name, fn() {
      let template = if use_b.val { template_b } else { template_a }
      use_b.val = !use_b.val
      let compiled = Dsp::compile_result(template, ctx)
      b.keep(compiled)
    })
  }
}

///|
test "bench/external_authoring/queue_prepared_hotswap_setup" (b : @bench.T) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    let edited_doc = bench_external_edit(
      doc,
      [bench_external_valid_replace_edit(0.55)],
      "prepared hotswap edit",
    )
    let compiled_a = Dsp::compile(AnalyzedGraph::analyze(doc), ctx).unwrap()
    let compiled_b = Dsp::compile(AnalyzedGraph::analyze(edited_doc), ctx).unwrap()
    let use_b = Ref(false)
    b.bench(name=fixture.name, fn() {
      let active = if use_b.val { compiled_b } else { compiled_a }
      let next = if use_b.val { compiled_a } else { compiled_b }
      use_b.val = !use_b.val
      let hs = DspHotSwap::from_graph(active, crossfade_samples=128)
      hs.queue_swap(next).unwrap()
      b.keep(hs)
    })
  }
}

// ---- External diagnostic/failure benchmarks ----
// These isolate editor/control-thread rejection paths. Invalid candidates are
// prepared outside audio processing; rejected work must leave the current
// compiled/template state usable.

///|
test "bench/external_authoring_diagnostics/control_binding_unknown_node" (
  b : @bench.T,
) {
  bench_external_control_binding_rejection(
    b, bench_external_unknown_node_bindings, "invalid-index control binding",
  )
}

///|
test "bench/external_authoring_diagnostics/control_binding_invalid_param" (
  b : @bench.T,
) {
  bench_external_control_binding_rejection(
    b, bench_external_invalid_param_bindings, "invalid-param control binding",
  )
}

///|
test "bench/external_authoring_diagnostics/control_binding_duplicate_key" (
  b : @bench.T,
) {
  bench_external_control_binding_rejection(
    b, bench_external_duplicate_key_bindings, "duplicate-key control binding",
  )
}

///|
test "bench/external_control_diagnostics/apply_invalid_param_batch_compiled" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let compiled = Dsp::compile(
      AnalyzedGraph::analyze(bench_external_doc(fixture)),
      ctx,
    ).unwrap()
    let controls_a = bench_external_invalid_param_batch(fixture, 0.01)
    let controls_b = bench_external_invalid_param_batch(fixture, 0.02)
    let use_b = Ref(false)
    b.bench(name=fixture.name, fn() {
      let controls = if use_b.val { controls_b } else { controls_a }
      use_b.val = !use_b.val
      let error = bench_expect_err(
        compiled.apply_controls(controls),
        "compiled invalid param batch",
      )
      b.keep(error)
    })
  }
}

///|
test "bench/external_control_diagnostics/apply_invalid_param_batch_topology_controller" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let controller = DspTopologyController::from_document(
      bench_external_doc(fixture),
      ctx,
      crossfade_samples=128,
    ).unwrap()
    let controls_a = bench_external_invalid_param_batch(fixture, 0.01)
    let controls_b = bench_external_invalid_param_batch(fixture, 0.02)
    let use_b = Ref(false)
    b.bench(name=fixture.name, fn() {
      let controls = if use_b.val { controls_b } else { controls_a }
      use_b.val = !use_b.val
      let error = bench_expect_err(
        controller.apply_controls(controls),
        "topology-controller invalid param batch",
      )
      b.keep(error)
    })
  }
}

///|
test "bench/external_authoring_diagnostics/topology_doc_invalid_rewire" (
  b : @bench.T,
) {
  for fixture in bench_external_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    b.bench(name=fixture.name, fn() {
      let error = bench_external_invalid_doc_rewire(doc, fixture)
      b.keep(error)
    })
  }
}

///|
test "bench/external_authoring_diagnostics/queue_invalid_topology_edit" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let controller = DspTopologyController::from_document(
      bench_external_doc(fixture),
      ctx,
      crossfade_samples=128,
    ).unwrap()
    let edit = bench_external_invalid_topology_edit()
    b.bench(name=fixture.name, fn() {
      let error = bench_expect_err(
        controller.queue_topology_edit(edit),
        "invalid topology edit",
      )
      b.keep(error)
    })
  }
}

///|
test "bench/external_authoring_diagnostics/queue_invalid_topology_edit_batch" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let controller = DspTopologyController::from_document(
      bench_external_doc(fixture),
      ctx,
      crossfade_samples=128,
    ).unwrap()
    let edits = bench_external_invalid_topology_edit_batch()
    b.bench(name=fixture.name, fn() {
      let error = bench_expect_err(
        controller.queue_topology_edits(edits),
        "invalid topology edit batch",
      )
      b.keep(error)
    })
  }
}

///|
test "bench/external_authoring_diagnostics/queue_topology_recompile_rejected" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let controller = DspTopologyController::from_document(
      bench_external_doc(fixture),
      ctx,
      crossfade_samples=128,
    ).unwrap()
    let edit = bench_external_recompile_rejected_topology_edit(fixture)
    b.bench(name=fixture.name, fn() {
      let error = bench_expect_err(
        controller.queue_topology_edit(edit),
        "topology recompile rejection",
      )
      b.keep(error)
    })
  }
}

///|
test "bench/external_authoring_diagnostics/queue_topology_pending_rejection" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_authoring_fixtures() {
    let controller = DspTopologyController::from_document(
      bench_external_doc(fixture),
      ctx,
      crossfade_samples=128,
    ).unwrap()
    controller
    .queue_topology_edit(bench_external_valid_replace_edit(0.55))
    .unwrap()
    b.bench(name=fixture.name, fn() {
      let error = bench_expect_err(
        controller.queue_topology_edit(bench_external_valid_replace_edit(0.56)),
        "pending topology queue",
      )
      b.keep(error)
    })
  }
}

///|
test "bench/external_authoring_diagnostics/compile_result_missing_output" (
  b : @bench.T,
) {
  bench_external_compile_result_rejection(
    b, bench_external_missing_output_template, "compile missing output",
  )
}

///|
test "bench/external_authoring_diagnostics/compile_result_multiple_outputs" (
  b : @bench.T,
) {
  bench_external_compile_result_rejection(
    b, bench_external_multiple_outputs_template, "compile multiple outputs",
  )
}

///|
test "bench/external_authoring_diagnostics/compile_result_invalid_param" (
  b : @bench.T,
) {
  bench_external_compile_result_rejection(
    b, bench_external_invalid_param_template, "compile invalid param",
  )
}

// ---- Realistic external authoring/control shape benchmarks ----
// WHY separate from the linear fixtures: these keep the same boundary
// decomposition while exercising fan-out, mix-heavy fan-in, terminal stereo,
// and feedback-capable authoring snapshots.

///|
test "bench/external_authoring/realistic_template_analyze" (b : @bench.T) {
  bench_external_template_analyze_group(
    b,
    bench_external_realistic_authoring_fixtures(),
  )
}

///|
test "bench/external_authoring/realistic_control_binding_generation" (
  b : @bench.T,
) {
  bench_external_control_binding_generation_group(
    b,
    bench_external_realistic_authoring_fixtures(),
  )
}

///|
test "bench/external_authoring/realistic_control_binding_validation" (
  b : @bench.T,
) {
  bench_external_control_binding_validation_group(
    b,
    bench_external_realistic_authoring_fixtures(),
  )
}

///|
test "bench/external_authoring/realistic_string_control_resolution" (
  b : @bench.T,
) {
  bench_external_string_control_resolution_group(
    b,
    bench_external_realistic_authoring_fixtures(),
  )
}

///|
test "bench/external_control/realistic_apply_param_batch_compiled" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_realistic_authoring_fixtures() {
    let controls_a = bench_external_control_batch(fixture, 0.01)
    let controls_b = bench_external_control_batch(fixture, 0.02)
    let use_b = Ref(false)
    match fixture.graph_kind {
      MonoExternalGraph => {
        let compiled = Dsp::compile(
          AnalyzedGraph::analyze(bench_external_doc(fixture)),
          ctx,
        ).unwrap()
        b.bench(name=fixture.name, fn() {
          let controls = if use_b.val { controls_b } else { controls_a }
          use_b.val = !use_b.val
          compiled.apply_controls(controls).unwrap()
          b.keep(compiled)
        })
      }
      StereoExternalGraph => {
        let compiled = StereoDsp::compile(
          AnalyzedGraph::analyze(bench_external_doc(fixture)),
          ctx,
        ).unwrap()
        b.bench(name=fixture.name, fn() {
          let controls = if use_b.val { controls_b } else { controls_a }
          use_b.val = !use_b.val
          compiled.apply_controls(controls).unwrap()
          b.keep(compiled)
        })
      }
    }
  }
}

///|
test "bench/external_control/realistic_apply_param_batch_topology_controller" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_realistic_authoring_fixtures() {
    let controls_a = bench_external_control_batch(fixture, 0.01)
    let controls_b = bench_external_control_batch(fixture, 0.02)
    let use_b = Ref(false)
    match fixture.graph_kind {
      MonoExternalGraph => {
        let controller = match
          DspTopologyController::from_document(
            bench_external_doc(fixture),
            ctx,
            crossfade_samples=128,
          ) {
          Some(controller) => controller
          None => abort("expected mono topology controller for \{fixture.name}")
        }
        b.bench(name=fixture.name, fn() {
          let controls = if use_b.val { controls_b } else { controls_a }
          use_b.val = !use_b.val
          match controller.apply_controls(controls) {
            Ok(_) => ()
            Err(error) =>
              abort(
                "expected mono topology controls for \{fixture.name}, got \{error}",
              )
          }
          b.keep(controller)
        })
      }
      StereoExternalGraph => {
        let controller = match
          StereoDspTopologyController::from_document(
            bench_external_doc(fixture),
            ctx,
            crossfade_samples=128,
          ) {
          Some(controller) => controller
          None =>
            abort("expected stereo topology controller for \{fixture.name}")
        }
        b.bench(name=fixture.name, fn() {
          let controls = if use_b.val { controls_b } else { controls_a }
          use_b.val = !use_b.val
          match controller.apply_controls(controls) {
            Ok(_) => ()
            Err(error) =>
              abort(
                "expected stereo topology controls for \{fixture.name}, got \{error}",
              )
          }
          b.keep(controller)
        })
      }
    }
  }
}

///|
test "bench/external_authoring/realistic_shape_rewire_roundtrip" (b : @bench.T) {
  for fixture in bench_external_realistic_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    b.bench(name=fixture.name, fn() {
      let edited = bench_external_shape_rewire_roundtrip(doc, fixture)
      b.keep(edited)
    })
  }
}

///|
test "bench/external_authoring/realistic_compile_prepared_shape_change" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_realistic_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    let edited_doc = bench_external_shape_rewire_doc(doc, fixture)
    let template_a = AnalyzedGraph::analyze(doc)
    let template_b = AnalyzedGraph::analyze(edited_doc)
    let use_b = Ref(false)
    match fixture.graph_kind {
      MonoExternalGraph =>
        b.bench(name=fixture.name, fn() {
          let template = if use_b.val { template_b } else { template_a }
          use_b.val = !use_b.val
          let compiled = Dsp::compile_result(template, ctx)
          b.keep(compiled)
        })
      StereoExternalGraph =>
        b.bench(name=fixture.name, fn() {
          let template = if use_b.val { template_b } else { template_a }
          use_b.val = !use_b.val
          let compiled = StereoDsp::compile_result(template, ctx)
          b.keep(compiled)
        })
    }
  }
}

///|
test "bench/external_authoring/realistic_queue_prepared_hotswap_setup" (
  b : @bench.T,
) {
  let ctx = DspContext(
    sample_rate=SampleRate(BENCH_SAMPLE_RATE),
    block_size=128,
  )
  for fixture in bench_external_realistic_authoring_fixtures() {
    let doc = bench_external_doc(fixture)
    let edited_doc = bench_external_shape_rewire_doc(doc, fixture)
    let use_b = Ref(false)
    match fixture.graph_kind {
      MonoExternalGraph => {
        let compiled_a = Dsp::compile(AnalyzedGraph::analyze(doc), ctx).unwrap()
        let compiled_b = Dsp::compile(AnalyzedGraph::analyze(edited_doc), ctx).unwrap()
        b.bench(name=fixture.name, fn() {
          let active = if use_b.val { compiled_b } else { compiled_a }
          let next = if use_b.val { compiled_a } else { compiled_b }
          use_b.val = !use_b.val
          let hs = DspHotSwap::from_graph(active, crossfade_samples=128)
          hs.queue_swap(next).unwrap()
          b.keep(hs)
        })
      }
      StereoExternalGraph => {
        let compiled_a = StereoDsp::compile(AnalyzedGraph::analyze(doc), ctx).unwrap()
        let compiled_b = StereoDsp::compile(
          AnalyzedGraph::analyze(edited_doc),
          ctx,
        ).unwrap()
        b.bench(name=fixture.name, fn() {
          let active = if use_b.val { compiled_b } else { compiled_a }
          let next = if use_b.val { compiled_a } else { compiled_b }
          use_b.val = !use_b.val
          let hs = StereoDspHotSwap::from_graph(active, crossfade_samples=128)
          hs.queue_swap(next).unwrap()
          b.keep(hs)
        })
      }
    }
  }
}
