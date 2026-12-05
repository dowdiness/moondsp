///|
priv struct OrderGen {
  mut state : UInt32
}

///|
fn OrderGen::OrderGen(seed : Int32) -> OrderGen {
  { state: seed.reinterpret_as_uint() * 2654435761U + 1U, }
}

///|
fn OrderGen::next(self : OrderGen, bound : Int32) -> Int32 {
  self.state = self.state * 1664525U + 1013904223U
  ((self.state >> 8) % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn[T] OrderGen::random_order(self : OrderGen, items : Array[T]) -> Array[T] {
  let result = items.copy()
  for i = result.length() - 1; i > 0; i = i - 1 {
    let j = self.next(i + 1)
    let item = result[i]
    result[i] = result[j]
    result[j] = item
  }
  result
}

///|
/// An acyclic document of constants, oscillators, products, sums and gains,
/// with names ranked at random against its topology, declared at random.
fn OrderGen::acyclic_entries(
  self : OrderGen,
) -> Array[(String, @model.DspNode[String])] {
  let count = 2 + self.next(12)
  let names = self.random_order(Array::makei(count, i => "n\{i}"))
  let entries : Array[(String, @model.DspNode[String])] = []
  for i in 0..<count {
    let earlier = () => names[self.next(i)]
    let node : @model.DspNode[String] = match
      (if i == 0 { self.next(2) } else { self.next(7) }) {
      0 => @model.DspNode::constant(1.5)
      1 => @model.DspNode::oscillator(@dsp.Waveform::Sine, 220.0)
      2 | 3 => @model.DspNode::mul(earlier(), earlier())
      4 => @model.DspNode::mix(earlier(), earlier())
      5 => @model.DspNode::gain(earlier(), 0.5)
      _ => @model.DspNode::output(earlier())
    }
    entries.push((names[i], node))
  }
  self.random_order(entries)
}

///|
/// Analysis names each node it was given and places every input of an
/// acyclic document before the node reading it.
fn analysis_places_inputs_first(seed : Int32) -> Bool {
  let entries = OrderGen(seed).acyclic_entries()
  let analyzed = AnalyzedGraph::analyze(Map(entries))
  let names = analyzed.names()
  guard names.length() == entries.length() else { return false }
  for position, node in analyzed.template_nodes() {
    guard entries.search_by(entry => entry.0 == names[position]) is Some(index) else {
      return false
    }
    guard @model.map_node_inputs(node, input => names[input]) ==
      entries[index].1 else {
      return false
    }
    guard node.inputs().iter().all(input => input < position) else {
      return false
    }
  }
  true
}

///|
test "prop: analysis places every input of an acyclic document before its reader" {
  @qc.quick_check_fn(analysis_places_inputs_first, max_success=1000)
}

///|
/// An oscillator through a gain to the output, and an envelope nothing reads,
/// which `optimize_graph` eliminates.
fn gain_with_dead_envelope() -> AnalyzedGraph {
  AnalyzedGraph::analyze({
    "osc": @model.DspNode::oscillator(@dsp.Waveform::Sine, 440.0),
    "gain": @model.DspNode::gain("osc", 0.5),
    "env": @model.DspNode::adsr(
      attack=0.01,
      decay=0.1,
      sustain=0.5,
      release=0.2,
    ),
    "out": @model.DspNode::output("gain"),
  })
}

///|
test "position is the analysis position of a name, and None for a missing one" {
  let analyzed = gain_with_dead_envelope()
  for index, name in analyzed.names() {
    @debug.assert_eq(analyzed.position(name), Some(index))
  }
  @debug.assert_eq(analyzed.position("missing"), None)
}

///|
test "param_target resolves only a settable param of a live node" {
  let analyzed = gain_with_dead_envelope()
  let live = analyzed
    .optimized_nodes()
    .search_by(node => node.kind() is @vocab.DspNodeKind::Gain)
    .unwrap()
  @debug.assert_eq(
    analyzed.param_target("gain", Amount),
    Some({ live, name: "gain", param: Amount, domain: Finite, }),
  )
  @debug.assert_eq(analyzed.param_target("missing", Amount), None)
  @debug.assert_eq(analyzed.param_target("gain", Frequency), None)
  @debug.assert_eq(analyzed.param_target("env", Attack), None)
}

///|
test "live_position is the optimized position of a live node, None for an eliminated one" {
  let analyzed = gain_with_dead_envelope()
  let optimized = analyzed.optimized_nodes()
  for name in ["osc", "gain", "out"] {
    let position = analyzed.position(name).unwrap()
    let live = analyzed.live_position(position).unwrap()
    assert_true(optimized[live].kind() == analyzed.node_at(position).kind())
  }
  @debug.assert_eq(
    analyzed.live_position(analyzed.position("env").unwrap()),
    None,
  )
}
