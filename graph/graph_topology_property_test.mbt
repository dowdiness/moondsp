///|
/// A mono node described by its inputs, so a model can rewire it.
priv enum EditNode {
  Osc(Double)
  Noise
  Amp(String, Double)
  Limit(String, Double)
  Filter(String, Double)
  Echo(String, Double)
  Sum(String, String)
  Product(String, String)
  Out(String)
}

///|
fn EditNode::inputs(self : EditNode) -> Array[String] {
  match self {
    Osc(_) | Noise => []
    Amp(a, _) | Limit(a, _) | Filter(a, _) | Echo(a, _) | Out(a) => [a]
    Sum(a, b) | Product(a, b) => [a, b]
  }
}

///|
fn EditNode::rewired(self : EditNode, from : String, to : String) -> EditNode {
  let swap = name => if name == from { to } else { name }
  match self {
    Osc(_) | Noise => self
    Amp(a, v) => Amp(swap(a), v)
    Limit(a, v) => Limit(swap(a), v)
    Filter(a, v) => Filter(swap(a), v)
    Echo(a, v) => Echo(swap(a), v)
    Sum(a, b) => Sum(swap(a), swap(b))
    Product(a, b) => Product(swap(a), swap(b))
    Out(a) => Out(swap(a))
  }
}

///|
fn EditNode::build(self : EditNode) -> @graph.DspNode {
  match self {
    Osc(freq) => @graph.DspNode::oscillator(Saw, freq)
    Noise => @graph.DspNode::noise(9)
    Amp(a, v) => @graph.DspNode::gain(a, v)
    Limit(a, v) => @graph.DspNode::clip(a, v)
    Filter(a, v) =>
      @graph.DspNode::biquad(input=a, mode=LowPass, cutoff_hz=v, q=0.8)
    Echo(a, v) =>
      @graph.DspNode::delay(input=a, max_delay=0.004, delay=v, feedback=0.4)
    Sum(a, b) => @graph.DspNode::mix(a, b)
    Product(a, b) => @graph.DspNode::mul(a, b)
    Out(a) => @graph.DspNode::output(a)
  }
}

///|
/// A random node reading names drawn from `names`; an output only when
/// `outputs` holds.
fn edit_node(
  gen : ChannelsGen,
  names : Array[String],
  outputs~ : Bool,
) -> EditNode {
  let pick = () => names[gen.next(names.length())]
  match gen.next(if outputs { 9 } else { 8 }) {
    0 => Osc(gen.between(50.0, 800.0))
    1 => Noise
    2 => Amp(pick(), gen.between(0.1, 1.5))
    3 => Limit(pick(), gen.between(0.2, 2.0))
    4 => Filter(pick(), gen.between(200.0, 6000.0))
    5 => Echo(pick(), gen.between(0.0, 0.004))
    6 => Sum(pick(), pick())
    7 => Product(pick(), pick())
    _ => Out(pick())
  }
}

///|
fn edit_entries(
  entries : Array[(String, EditNode)],
) -> Array[(String, @graph.DspNode)] {
  entries.map(entry => (entry.0, entry.1.build()))
}

///|
/// The edits applied by the rules, or the index and error of the first edit
/// that cannot apply.
fn model_edits(
  start : Array[(String, EditNode)],
  edits : Array[(Int32, String, EditNode)],
) -> Result[Array[(String, EditNode)], (Int32, @graph.GraphTopologyEditError)] {
  let entries = start.copy()
  let retired : Array[String] = []
  let position = name => entries.search_by(entry => entry.0 == name)
  for index, edit in edits {
    let (op, name, node) = edit
    let error : @graph.GraphTopologyEditError? = match op {
      0 =>
        if position(name) is Some(_) {
          Some(DuplicateNode(name))
        } else if retired.contains(name) {
          Some(RetiredNode(name))
        } else {
          entries.push((name, node))
          None
        }
      1 =>
        match position(name) {
          None => Some(UnknownNode(name))
          Some(at) => {
            entries[at] = (name, node)
            None
          }
        }
      _ =>
        match position(name) {
          None => Some(UnknownNode(name))
          Some(at) => {
            let read = entries
              .iter()
              .any(entry => entry.0 != name && entry.1.inputs().contains(name))
            match entries[at].1.inputs() {
              [] if read => Some(DeletedNodeHasNoInput(name))
              inputs => {
                let source = if inputs.length() > 0 { inputs[0] } else { name }
                entries.remove(at) |> ignore
                for i in 0..<entries.length() {
                  entries[i] = (
                    entries[i].0,
                    entries[i].1.rewired(name, source),
                  )
                }
                retired.push(name)
                None
              }
            }
          }
        }
    }
    if error is Some(error) {
      return Err((index, error))
    }
    if op != 2 {
      for input in node.inputs() {
        if position(input) is None {
          return Err((index, UnknownInput(name, input)))
        }
      }
    }
  }
  Ok(entries)
}

///|
fn edit_samples(dsp : @graph.Dsp[Ctl], ctx : DspContext) -> Array[Double] {
  let out = AudioBuffer::filled(64)
  let samples = []
  for _ in 0..<4 {
    dsp.process(ctx, out)
    samples.push_iter(Array::makei(64, i => out.get(i)).iter())
  }
  samples
}

///|
/// An acyclic document: each node reads earlier ones, and `out` the last.
fn edit_start(gen : ChannelsGen) -> Array[(String, EditNode)] {
  let start : Array[(String, EditNode)] = [("a0", Osc(220.0))]
  for index in 1..<(2 + gen.next(5)) {
    let names = start.map(entry => entry.0)
    start.push(("a\{index}", edit_node(gen, names, outputs=false)))
  }
  start.push(("out", Out(start[start.length() - 1].0)))
  start
}

///|
fn edits_match_model(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let start = edit_start(gen)
  // Edits over existing, new, retired and missing names; inputs are drawn
  // from names the document has or will have, and sometimes none.
  let edits : Array[(Int32, String, EditNode)] = []
  let mut fresh = 0
  let known = start.map(entry => entry.0)
  for _ in 0..<(1 + gen.next(4)) {
    let op = gen.next(3)
    let name = match (op, gen.next(4)) {
      (0, 0) | (_, 1) => known[gen.next(known.length())]
      (_, 2) => "ghost"
      (0, _) => {
        fresh += 1
        "x\{fresh}"
      }
      _ => known[gen.next(known.length())]
    }
    let candidates = known.filter(other => other != name)
    candidates.push("ghost")
    let node = edit_node(gen, candidates, outputs=true)
    if op == 0 && !known.contains(name) {
      known.push(name)
    }
    edits.push((op, name, node))
  }
  let ctx = channels_context()
  // A control written before the edits is part of the document they edit;
  // a node the optimizer removed takes none.
  let amp = start.search_by(entry => entry.1 is Amp(_, _))
  let bindings : Array[@graph.ControlBinding[Ctl]] = match amp {
    Some(at) =>
      [
        @graph.ControlBinding::graph(
          key=Ctl::Param(start[at].0, Amount),
          node=start[at].0,
          param=Amount,
        ),
      ]
    None => []
  }
  let initial = @graph.GraphDocument::of(edit_entries(start))
  let (controller, bindings) = try
    @graph.DspTopologyController::from_document(initial, bindings, ctx)
  catch {
    _ =>
      try @graph.DspTopologyController::from_document(initial, [], ctx) catch {
        _ => return false
      } noraise {
        controller => (controller, [])
      }
  } noraise {
    controller => (controller, bindings)
  }
  if amp is Some(at) && bindings.length() > 0 {
    guard start[at] is (name, Amp(input, _)) else { abort("not a gain") }
    let amount = gen.between(0.1, 1.5)
    match controller.set(Ctl::Param(name, Amount), amount) {
      None => start[at] = (name, Amp(input, amount))
      Some(_) => return false
    }
  }
  let topology = edits.map(edit => {
    let (op, name, node) = edit
    match op {
      0 => @graph.GraphTopologyEdit::Insert(name, node.build())
      1 => Replace(name, node.build())
      _ => Delete(name)
    }
  })
  let model = model_edits(start, edits)
  let document = @graph.GraphDocument::of(edit_entries(start)).edit(topology) catch {
    Topology(index, error) =>
      return model is Err((wanted, expected)) &&
        index == wanted &&
        @debug.to_string(error) == @debug.to_string(expected)
    _ => return false
  }
  guard model is Ok(entries) else { return false }
  guard document.entries().map(entry => entry.0) ==
    entries.map(entry => entry.0) else {
    return false
  }
  let expected_template = controlled(
    @graph.GraphDocument::of(edit_entries(entries)),
  )
  let expected = try @graph.Dsp::compile(expected_template, ctx) catch {
    _ => None
  } noraise {
    rebuilt => Some(rebuilt)
  }
  let rebinds = try
    @graph.BoundTemplate::of(@graph.AnalyzedGraph::analyze(document), bindings)
  catch {
    _ => false
  } noraise {
    _ => true
  }
  match (controller.queue_topology_edits(topology), expected) {
    (Ok(_), Some(rebuilt)) => {
      let out = AudioBuffer::filled(64)
      let samples = []
      for _ in 0..<4 {
        controller.process(ctx, out)
        samples.push_iter(Array::makei(64, i => out.get(i)).iter())
      }
      samples == edit_samples(rebuilt, ctx)
    }
    (Err(InvalidBindings(_)), _) => !rebinds
    (Err(RecompileRejected), None) => true
    _ => false
  }
}

///|
test "prop: a topology edit batch plays as the document the edit rules give" {
  @qc.quick_check_fn(
    seed => edits_match_model(seed) catch { _ => false },
    max_success=400,
  )
}

///|
/// After some blocks, a batch that changes nothing a surviving node hears:
/// an unread node inserted, a node replaced by the same node, and a node
/// inserted and deleted again.
fn inaudible_edits_keep_state(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  // A leading node nothing reads, so deleting it moves every other node.
  let start = [("lead", EditNode::Osc(99.0))] + edit_start(gen)
  let ctx = channels_context()
  let document = @graph.GraphDocument::of(edit_entries(start))
  let edited = @graph.DspTopologyController::from_document(
    document,
    no_bindings(),
    ctx,
  ) catch {
    _ => return false
  }
  let plain = @graph.DspTopologyController::from_document(
    document,
    no_bindings(),
    ctx,
  ) catch {
    _ => return false
  }
  let out = AudioBuffer::filled(64)
  let run = (controller : @graph.DspTopologyController[Unit], blocks : Int32) => {
    let samples = []
    for _ in 0..<blocks {
      controller.process(ctx, out)
      samples.push_iter(Array::makei(64, i => out.get(i)).iter())
    }
    samples
  }
  let warmup = 1 + gen.next(6)
  ignore(run(edited, warmup))
  ignore(run(plain, warmup))
  let names = start[1:].map(entry => entry.0)
  let edits : Array[@graph.GraphTopologyEdit] = []
  if gen.next(2) == 0 {
    edits.push(Delete("lead"))
  }
  if gen.next(2) == 0 {
    edits.push(Insert("unread", edit_node(gen, names, outputs=false).build()))
  }
  if gen.next(2) == 0 {
    let (name, node) = start[1 + gen.next(start.length() - 1)]
    edits.push(Replace(name, node.build()))
  }
  if gen.next(2) == 0 || edits.length() == 0 {
    edits.push(
      Insert("passing", Amp(names[gen.next(names.length())], 1.0).build()),
    )
    edits.push(Delete("passing"))
  }
  guard edited.queue_topology_edits(edits) is Ok(_) else { return false }
  run(edited, 4) == run(plain, 4)
}

///|
test "prop: edits a surviving node cannot hear leave its state and sound unchanged" {
  @qc.quick_check_fn(
    seed => inaudible_edits_keep_state(seed) catch { _ => false },
    max_success=300,
  )
}
