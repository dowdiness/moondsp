///|
fn[T] random_order(gen : ChannelsGen, items : Array[T]) -> Array[T] {
  let result = items.copy()
  for i = result.length() - 1; i > 0; i = i - 1 {
    let j = gen.next(i + 1)
    let item = result[i]
    result[i] = result[j]
    result[j] = item
  }
  result
}

///|
/// Named entries in topological order, but for delays and products that may
/// read a later entry: constants feeding products and sums, envelopes,
/// oscillators, and nodes no output reads. Names are ranked at random against
/// that order.
fn order_entries(
  gen : ChannelsGen,
  label~ : (Int32) -> String = i => "n\{i}",
) -> Array[(String, @graph.DspNode)] {
  let count = 3 + gen.next(9)
  let names = random_order(gen, Array::makei(count + 1, label))
  let envelopes : Array[String] = []
  let entries : Array[(String, @graph.DspNode)] = []
  for i in 0..<count {
    let earlier = () => names[gen.next(i)]
    let any = () => names[gen.next(count)]
    let node = match (if i == 0 { gen.next(4) } else { gen.next(12) }) {
      0 | 1 => @graph.DspNode::constant(gen.between(-2.0, 2.0))
      2 => @graph.DspNode::oscillator(Sine, gen.between(50.0, 800.0))
      3 => {
        envelopes.push(names[i])
        @graph.DspNode::adsr(
          attack=0.001,
          decay=0.01,
          sustain=0.5,
          release=0.01,
        )
      }
      4 | 5 | 6 => @graph.DspNode::mul(earlier(), earlier())
      7 => @graph.DspNode::mix(earlier(), earlier())
      8 if envelopes.length() > 0 =>
        @graph.DspNode::envelope_gain(
          input=earlier(),
          envelope=envelopes[gen.next(envelopes.length())],
          amount=gen.between(0.1, 1.5),
        )
      8 => @graph.DspNode::gain(earlier(), gen.between(0.1, 1.5))
      9 =>
        @graph.DspNode::delay(
          input=any(),
          max_delay=0.004,
          delay=gen.between(0.0, 0.004),
          feedback=0.4,
        )
      10 => @graph.DspNode::mul(earlier(), any())
      _ => @graph.DspNode::clip(earlier(), gen.between(0.2, 2.0))
    }
    entries.push((names[i], node))
  }
  let read = if gen.next(2) == 0 { count - 1 } else { gen.next(count) }
  entries.push((names[count], @graph.DspNode::output(names[read])))
  entries
}

///|
/// `entries` reached by an edit history: each inserted as a constant in one
/// order, then replaced by its node in another.
fn order_history(
  gen : ChannelsGen,
  entries : Array[(String, @graph.DspNode)],
) -> @graph.GraphDocument raise {
  let inserts : Array[@graph.GraphTopologyEdit] = random_order(gen, entries).map(entry => {
      Insert(entry.0, @graph.DspNode::constant(0.0))
    },
  )
  let replaces : Array[@graph.GraphTopologyEdit] = random_order(gen, entries).map(entry => {
      Replace(entry.0, entry.1)
    },
  )
  @graph.GraphDocument::of([]).edit(inserts).edit(replaces)
}

///|
/// What a document's analysis tells: the analysis, every parameter target,
/// whether a binding of each constant binds, the live envelopes, and the bits
/// four blocks of its compile render or its compile error.
priv struct OrderView {
  analysis : @graph.AnalyzedGraph
  targets : Array[@graph.ParamTarget?]
  constants : Array[Result[Unit, String]]
  envelopes : ReadOnlyArray[String]
  render : Result[Array[UInt64], String]
}

///|
fn binds_constant(
  analysis : @graph.AnalyzedGraph,
  name : String,
) -> Result[Unit, String] {
  let binding = @graph.ControlBinding::graph(key=(), node=name, param=Value)
  ignore(@graph.BoundTemplate::of(analysis, [binding])) catch {
    error => return Err(error.to_string())
  }
  Ok(())
}

///|
fn order_render(
  analysis : @graph.AnalyzedGraph,
) -> Result[Array[UInt64], String] raise {
  let ctx = channels_context()
  let template = unbound(analysis)
  let dsp = @graph.Dsp::compile(template, ctx) catch {
    error => return Err(error.to_string())
  }
  let bits = []
  for _ in 0..<4 {
    dsp.process(ctx)
    for i in 0..<dsp.left().length() {
      bits.push(dsp.left().get(i).reinterpret_as_uint64())
    }
  }
  Ok(bits)
}

///|
fn OrderView::of(
  document : @graph.GraphDocument,
  names : Array[String],
) -> OrderView raise {
  let analysis = @graph.AnalyzedGraph::analyze(document)
  let targets = []
  let constants = []
  for name in names {
    for param in every_graph_param {
      targets.push(resolved_param(analysis, name, param))
    }
    if document.node(name) is Some(node) && node.kind() is Constant {
      constants.push(binds_constant(analysis, name))
    }
  }
  {
    analysis,
    targets,
    constants,
    envelopes: analysis.adsr_nodes(),
    render: order_render(analysis),
  }
}

///|
fn OrderView::agrees(self : OrderView, other : OrderView) -> Bool {
  self.analysis == other.analysis &&
  self.targets == other.targets &&
  self.constants == other.constants &&
  self.envelopes == other.envelopes &&
  self.render == other.render
}

///|
fn same_nodes_analyze_alike(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let entries = order_entries(gen)
  let names = entries.map(entry => entry.0)
  let declared = OrderView::of(@graph.GraphDocument::of(entries), names)
  let reordered = OrderView::of(
    @graph.GraphDocument::of(random_order(gen, entries)),
    names,
  )
  let edited = OrderView::of(order_history(gen, entries), names)
  declared.agrees(reordered) && declared.agrees(edited)
}

///|
test "prop: the same named nodes analyze alike in any declaration order or edit history" {
  @qc.quick_check_fn(
    seed => same_nodes_analyze_alike(seed) catch { _ => false },
    max_success=500,
  )
}

///|
/// The same random graph, feedback included, built twice under names that
/// rank differently: both compile or neither does, the compiled ones render
/// the same bits, and corresponding constants bind alike.
fn renamed_nodes_play_alike(seed : Int32) -> Bool raise {
  let ranks = random_order(ChannelsGen(seed + 1), Array::makei(13, i => i))
  let first = order_entries(ChannelsGen(seed))
  let second = order_entries(ChannelsGen(seed), label=i => "r\{ranks[i]}")
  let view = (entries : Array[(String, @graph.DspNode)]) => {
    let document = @graph.GraphDocument::of(entries)
    let analysis = @graph.AnalyzedGraph::analyze(document)
    let binds = entries.map(entry => {
      entry.1.kind() is Constant && binds_constant(analysis, entry.0) is Ok(_)
    })
    let rendered = match order_render(analysis) {
      Ok(bits) => Some(bits)
      Err(_) => None
    }
    (binds, analysis.adsr_nodes().length(), rendered)
  }
  view(first) == view(second)
}

///|
test "prop: renaming every node consistently changes nothing it plays" {
  @qc.quick_check_fn(
    seed => renamed_nodes_play_alike(seed) catch { _ => false },
    max_success=500,
  )
}
