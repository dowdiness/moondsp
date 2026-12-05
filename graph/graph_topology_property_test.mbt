///|
/// A node described by its inputs, so a model can rewire it.
priv enum EditNode {
  Osc(Double)
  OscFrom(String)
  Noise
  Amp(String, Double)
  Limit(String, Double)
  Filter(String, Double)
  Echo(String, Double)
  Sum(String, String)
  Product(String, String)
  Pan(String, Double)
  Out(String)
}

///|
fn EditNode::inputs(self : EditNode) -> Array[String] {
  match self {
    Osc(_) | Noise => []
    OscFrom(a)
    | Amp(a, _)
    | Limit(a, _)
    | Filter(a, _)
    | Echo(a, _)
    | Pan(a, _)
    | Out(a) => [a]
    Sum(a, b) | Product(a, b) => [a, b]
  }
}

///|
fn EditNode::rewired(self : EditNode, from : String, to : String) -> EditNode {
  let swap = name => if name == from { to } else { name }
  match self {
    Osc(_) | Noise => self
    OscFrom(a) => OscFrom(swap(a))
    Amp(a, v) => Amp(swap(a), v)
    Limit(a, v) => Limit(swap(a), v)
    Filter(a, v) => Filter(swap(a), v)
    Echo(a, v) => Echo(swap(a), v)
    Sum(a, b) => Sum(swap(a), swap(b))
    Product(a, b) => Product(swap(a), swap(b))
    Pan(a, v) => Pan(swap(a), v)
    Out(a) => Out(swap(a))
  }
}

///|
fn EditNode::build(self : EditNode) -> @graph.DspNode {
  match self {
    Osc(freq) => @graph.DspNode::oscillator(Saw, freq)
    OscFrom(a) => @graph.DspNode::oscillator_from(a, Sine)
    Noise => @graph.DspNode::noise(9)
    Amp(a, v) => @graph.DspNode::gain(a, v)
    Limit(a, v) => @graph.DspNode::clip(a, v)
    Filter(a, v) =>
      @graph.DspNode::biquad(input=a, mode=LowPass, cutoff_hz=v, q=0.8)
    Echo(a, v) =>
      @graph.DspNode::delay(input=a, max_delay=0.004, delay=v, feedback=0.4)
    Sum(a, b) => @graph.DspNode::mix(a, b)
    Product(a, b) => @graph.DspNode::mul(a, b)
    Pan(a, v) => @graph.DspNode::pan(a, v)
    Out(a) => @graph.DspNode::output(a)
  }
}

///|
/// A random node reading names drawn from `names`; an output only when
/// `outputs` holds, a pan only when `stereo` does.
fn edit_node(
  gen : ChannelsGen,
  names : Array[String],
  outputs~ : Bool,
  stereo~ : Bool,
) -> EditNode {
  let pick = () => names[gen.next(names.length())]
  let kinds = if stereo { 10 } else { 9 }
  match gen.next(if outputs { kinds + 1 } else { kinds }) {
    0 => Osc(gen.between(50.0, 800.0))
    1 => Noise
    2 => Amp(pick(), gen.between(0.1, 1.5))
    3 => Limit(pick(), gen.between(0.2, 2.0))
    4 => Filter(pick(), gen.between(200.0, 6000.0))
    5 => Echo(pick(), gen.between(0.0, 0.004))
    6 => Sum(pick(), pick())
    7 => Product(pick(), pick())
    8 => OscFrom(pick())
    9 if stereo => Pan(pick(), gen.between(-1.0, 1.0))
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
fn edit_document(
  entries : Array[(String, EditNode)],
) -> @graph.GraphDocument raise {
  @graph.GraphDocument::of(edit_entries(entries))
}

///|
fn edit_topology(
  edits : Array[(Int32, String, EditNode)],
) -> Array[@graph.GraphTopologyEdit] {
  edits.map(edit => {
    let (op, name, node) = edit
    match op {
      0 => @graph.GraphTopologyEdit::Insert(name, node.build())
      1 => Replace(name, node.build())
      _ => Delete(name)
    }
  })
}

///|
/// The entries and retired names the rules give after `edits`, from `start`
/// having retired `retired`, or the index and error of the first edit that
/// cannot apply.
fn model_edits(
  start : Array[(String, EditNode)],
  retired : Array[String],
  edits : Array[(Int32, String, EditNode)],
) -> Result[
  (Array[(String, EditNode)], Array[String]),
  (Int32, @graph.GraphTopologyEditError),
] {
  let entries = start.copy()
  let retired = retired.copy()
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
            let inputs = entries[at].1.inputs()
            let has_source = inputs.length() > 0 && inputs[0] != name
            match (has_source, read) {
              (false, true) => Some(DeletedNodeHasNoInput(name))
              _ => {
                let source = if has_source { inputs[0] } else { name }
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
  Ok((entries, retired))
}

///|
/// An acyclic document: each node reads earlier ones, a terminal pan when
/// `stereo` reads the last, and `out` reads the last.
fn edit_start(gen : ChannelsGen, stereo~ : Bool) -> Array[(String, EditNode)] {
  let start : Array[(String, EditNode)] = [("a0", Osc(220.0))]
  for index in 1..<(2 + gen.next(5)) {
    let names = start.map(entry => entry.0)
    start.push(
      ("a\{index}", edit_node(gen, names, outputs=false, stereo=false)),
    )
  }
  if stereo {
    start.push(
      ("pan", Pan(start[start.length() - 1].0, gen.between(-1.0, 1.0))),
    )
  }
  start.push(("out", Out(start[start.length() - 1].0)))
  start
}

///|
/// Edits over `names`, new names starting `fresh`, and a missing name;
/// inputs are drawn from names the document has or will have, and sometimes
/// none.
fn edit_batch(
  gen : ChannelsGen,
  names : Array[String],
  fresh : String,
  stereo : Bool,
) -> Array[(Int32, String, EditNode)] {
  let edits = []
  let known = names.copy()
  let mut count = 0
  for _ in 0..<(1 + gen.next(4)) {
    let op = gen.next(3)
    let name = match (op, gen.next(4)) {
      (0, 0) | (_, 1) => known[gen.next(known.length())]
      (_, 2) => "ghost"
      (0, _) => {
        count += 1
        "\{fresh}\{count}"
      }
      _ => known[gen.next(known.length())]
    }
    let candidates = known.filter(other => other != name)
    candidates.push("ghost")
    if gen.next(4) == 0 {
      candidates.push(name)
    }
    let node = edit_node(gen, candidates, outputs=true, stereo~)
    if op == 0 && !known.contains(name) {
      known.push(name)
    }
    edits.push((op, name, node))
  }
  edits
}

///|
/// `blocks` blocks of a fresh compile of `entries`, or `None` when it does
/// not compile.
fn edit_samples(
  entries : Array[(String, EditNode)],
  stereo : Bool,
  ctx : DspContext,
  blocks : Int32,
) -> Array[Double]? raise {
  let document = edit_document(entries)
  let rig = graph_rig(document, stereo, ctx) catch { _ => return None }
  Some(blocks_of(rig.block, blocks))
}

///|
/// What queueing `edits` returns on a controller playing `entries`, having
/// retired `retired`, with `bindings`, while a swap is `pending` or not.
fn queue_model(
  entries : Array[(String, EditNode)],
  retired : Array[String],
  edits : Array[(Int32, String, EditNode)],
  bindings : Array[@graph.ControlBinding[Ctl]],
  stereo : Bool,
  ctx : DspContext,
  pending~ : Bool,
) -> @graph.GraphTopologyQueueError? raise {
  match model_edits(entries, retired, edits) {
    Err((index, error)) =>
      Some(InvalidEdit(@graph.GraphDocumentError::Topology(index, error)))
    Ok((after, _)) => {
      let graph = @graph.AnalyzedGraph::analyze(edit_document(after))
      ignore(@graph.BoundTemplate::of(graph, bindings)) catch {
        error => return Some(InvalidBindings(error))
      }
      if pending {
        Some(PendingSwap)
      } else {
        let template = controlled(edit_document(after))
        ignore(
          @graph.Dsp::compile(template, ctx, channels=rig_channels(stereo)),
        ) catch {
          error => return Some(RecompileRejected(error))
        }
        None
      }
    }
  }
}

///|
/// Whether `document` holds exactly `entries` and has retired exactly
/// `retired`, as its accessors tell.
fn document_holds(
  document : @graph.GraphDocument,
  entries : Array[(String, EditNode)],
  retired : Array[String],
) -> Bool {
  document.length() == entries.length() &&
  document.entries().map(entry => entry.0) == entries.map(entry => entry.0) &&
  entries
  .iter()
  .all(entry => {
    document.node(entry.0) == Some(entry.1.build()) &&
    document.contains_node(entry.0) &&
    !document.contains_retired_node(entry.0)
  }) &&
  retired
  .iter()
  .all(name => {
    !document.contains_node(name) && document.contains_retired_node(name)
  }) &&
  document.node("absent") is None &&
  !document.contains_retired_node("absent")
}

///|
/// `before`, the document of `entries` having retired `retired`, edited by
/// `edits`, or `None` when it rejects them; raises unless it agrees with the
/// model.
fn document_edit(
  before : @graph.GraphDocument,
  entries : Array[(String, EditNode)],
  retired : Array[String],
  edits : Array[(Int32, String, EditNode)],
) -> @graph.GraphDocument? raise {
  let model = model_edits(entries, retired, edits)
  let after = before.edit(edit_topology(edits)) catch {
    Topology(index, error) => {
      guard model is Err(wanted) && same(wanted, (index, error)) else {
        fail("document rejected edit \{index}: \{error}")
      }
      return None
    }
    error => fail("document raised \{error}")
  }
  guard model is Ok((entries, retired)) &&
    after.revision().value() == before.revision().value() + 1L &&
    document_holds(after, entries, retired) else {
    fail("document disagrees with the model")
  }
  Some(after)
}

///|
fn[T : Debug] same(a : T, b : T) -> Bool {
  @debug.to_string(a) == @debug.to_string(b)
}

///|
/// Set the gain named `name` in `entries` to `amount`, returning the amount
/// it had.
fn amplify(
  entries : Array[(String, EditNode)],
  name : String,
  amount : Double,
) -> Double raise {
  guard entries.search_by(entry => entry.0 == name) is Some(at) &&
    entries[at].1 is Amp(input, previous) else {
    fail("no gain named \{name}")
  }
  entries[at] = (name, Amp(input, amount))
  previous
}

///|
fn edits_match_model(seed : Int32, stereo : Bool) -> Bool raise {
  let gen = ChannelsGen(seed)
  let start = edit_start(gen, stereo~)
  let fade = if gen.next(4) == 0 { 0 } else { gen.next(301) }
  let edits = edit_batch(gen, start.map(entry => entry.0), "x", stereo)
  let ctx = channels_context()
  let amp = start.search_by(entry => entry.1 is Amp(_, _))
  let wanted : Array[@graph.ControlBinding[Ctl]] = match amp {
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
  let ((rig, queue), bindings) = try
    controller_rig(edit_document(start), wanted, stereo, fade, ctx)
  catch {
    _ => (controller_rig(edit_document(start), [], stereo, fade, ctx), [])
  } noraise {
    controller => (controller, wanted)
  }
  let bound = if bindings.length() > 0 {
    amp.map(at => start[at].0)
  } else {
    None
  }
  if bound is Some(name) {
    let key = Ctl::Param(name, Amount)
    let values = Array::makei(1 + gen.next(3), _ => {
      if gen.next(4) == 0 {
        0.0 / 0.0
      } else {
        gen.between(0.1, 1.5)
      }
    })
    let error = (rig.set_all)(values.map(value => (key, value)))
    match values.search_by(value => value.is_nan()) {
      None => {
        guard error is None else { fail("refused a valid batch") }
        ignore(amplify(start, name, values[values.length() - 1]))
      }
      Some(first) => {
        guard error is Some(InvalidParamValue) &&
          (rig.last_rejection)()
          is Some(InvalidParamValue(refused, node, Amount, value, entry~)) &&
          refused == key &&
          node == name &&
          value.is_nan() &&
          entry == Some(first) else {
          fail("took a batch with NaN")
        }
      }
    }
  }
  let blocks = (fade + 63) / 64 + 2
  let channels = if stereo { 2 } else { 1 }
  let before = edit_document(start)
  guard before.revision().value() == 0L && document_holds(before, start, []) else {
    fail("a fresh document")
  }
  let after = document_edit(before, start, [], edits)
  let queued = queue(edit_topology(edits))
  guard same(
    queued,
    match queue_model(start, [], edits, bindings, stereo, ctx, pending=false) {
      None => Ok(())
      Some(error) => Err(error)
    },
  ) else {
    fail("queued \{@debug.to_string(queued)}")
  }
  guard queued is Ok(_) else {
    guard Some(blocks_of(rig.block, blocks)) ==
      edit_samples(start, stereo, ctx, blocks) else {
      fail("a rejected batch changed the sound")
    }
    let next = edit_batch(gen, start.map(entry => entry.0), "y", stereo)
    ignore(document_edit(before, start, [], next))
    return plays_on(
      gen,
      rig,
      queue,
      bound,
      start,
      [],
      next,
      bindings,
      stereo,
      fade,
      ctx,
      blocks,
    )
  }
  guard after is Some(after) &&
    model_edits(start, [], edits) is Ok((entries, retired)) else {
    fail("accepted a batch the document rejects")
  }
  let next = edit_batch(
    gen,
    entries.map(entry => entry.0) + retired,
    "y",
    stereo,
  )
  ignore(document_edit(after, entries, retired, next))
  let early = queue(edit_topology(next))
  guard same(
    early,
    match
      queue_model(entries, retired, next, bindings, stereo, ctx, pending=true) {
      None => Ok(())
      Some(error) => Err(error)
    },
  ) else {
    fail("queued \{@debug.to_string(early)} during a swap")
  }
  ignore(random_write(gen, rig, bound, [start, entries]))
  guard edit_samples(start, stereo, ctx, blocks) is Some(old) &&
    edit_samples(entries, stereo, ctx, blocks) is Some(new) &&
    crossfaded(blocks_of(rig.block, blocks), old, new, fade, 64, channels) else {
    fail("crossfade")
  }
  plays_on(
    gen, rig, queue, bound, entries, retired, next, bindings, stereo, fade, ctx,
    blocks,
  )
}

///|
/// Write a random value to the gain named `bound`, or to a key nothing
/// binds; raises unless `rig` takes exactly a finite value for `bound`,
/// which then lands in each of `models`. Returns the key, the amount the
/// first model had, and the value, when taken.
fn random_write(
  gen : ChannelsGen,
  rig : GraphRig,
  bound : String?,
  models : Array[Array[(String, EditNode)]],
) -> (Ctl, Double, Double)? raise {
  let target = match bound {
    Some(name) if gen.next(4) != 0 => Some(name)
    _ => None
  }
  let key = Ctl::Param(target.unwrap_or("unbound"), Amount)
  let value = if gen.next(4) == 0 { 0.0 / 0.0 } else { gen.between(0.1, 1.5) }
  let written = (rig.set)(key, value)
  match target {
    None => {
      guard written is Some(UnknownKey) &&
        (rig.last_rejection)() == Some(UnknownKey(key, entry=None)) else {
        fail("wrote an unbound key")
      }
      None
    }
    Some(name) if value.is_nan() => {
      guard written is Some(InvalidParamValue) &&
        (rig.last_rejection)()
        is Some(InvalidParamValue(refused, node, Amount, got, entry~)) &&
        refused == key &&
        node == name &&
        got.is_nan() &&
        entry is None else {
        fail("took NaN")
      }
      None
    }
    Some(name) => {
      guard written is None else { fail("refused a valid write") }
      let previous = models.map(model => amplify(model, name, value))
      Some((key, previous[0], value))
    }
  }
}

///|
/// Whether `rig`, having played `blocks` blocks since a controller playing
/// `entries` with `bindings` would have started, takes a random write, then
/// queues `next` and plays on as that controller does, which authors the
/// write's value and plays the amount before it until the write.
fn plays_on(
  gen : ChannelsGen,
  rig : GraphRig,
  queue : (Array[@graph.GraphTopologyEdit]) -> Result[
    Unit,
    @graph.GraphTopologyQueueError,
  ],
  bound : String?,
  entries : Array[(String, EditNode)],
  retired : Array[String],
  next : Array[(Int32, String, EditNode)],
  bindings : Array[@graph.ControlBinding[Ctl]],
  stereo : Bool,
  fade : Int32,
  ctx : DspContext,
  blocks : Int32,
) -> Bool raise {
  let written = random_write(gen, rig, bound, [entries])
  let (reference, reference_queue) = controller_rig(
    edit_document(entries),
    bindings,
    stereo,
    fade,
    ctx,
  )
  if written is Some((key, previous, _)) {
    ignore((reference.set)(key, previous))
  }
  ignore(blocks_of(reference.block, blocks))
  if written is Some((key, _, value)) {
    ignore((reference.set)(key, value))
  }
  let queued = queue(edit_topology(next))
  same(
    queued,
    match
      queue_model(entries, retired, next, bindings, stereo, ctx, pending=false) {
      None => Ok(())
      Some(error) => Err(error)
    },
  ) &&
  same(queued, reference_queue(edit_topology(next))) &&
  blocks_of(rig.block, blocks) == blocks_of(reference.block, blocks)
}

///|
test "prop: a topology edit batch plays as the document the edit rules give" {
  @qc.quick_check_fn(
    seed => {
      (edits_match_model(seed, false) && edits_match_model(seed, true)) catch {
        _ => false
      }
    },
    max_success=300,
  )
}

///|
/// After some blocks, a batch that changes nothing a surviving node hears:
/// a pass-through on the signal path inserted or deleted, an unread node
/// inserted, a node replaced by the same node, and a node inserted and
/// deleted again.
fn inaudible_edits_keep_state(seed : Int32, stereo : Bool) -> Bool raise {
  let gen = ChannelsGen(seed)
  let body = edit_start(gen, stereo~)
  let read = body.filter(entry => {
    body.iter().any(other => other.1.inputs().contains(entry.0))
  })
  let source = read[gen.next(read.length())].0
  // A leading node nothing reads, so deleting it moves every other node.
  let start = [("lead", EditNode::Osc(99.0))]
  for entry in body {
    start.push((entry.0, entry.1.rewired(source, "unit")))
    if entry.0 == source {
      start.push(("unit", Amp(source, 1.0)))
    }
  }
  let ctx = channels_context()
  let (edited, queue) = controller_rig(edit_document(start), [], stereo, 0, ctx)
  let (plain, _) = controller_rig(edit_document(start), [], stereo, 0, ctx)
  let warmup = 1 + gen.next(6)
  ignore(blocks_of(edited.block, warmup))
  ignore(blocks_of(plain.block, warmup))
  let names = start[1:].map(entry => entry.0)
  let edits : Array[@graph.GraphTopologyEdit] = []
  if gen.next(2) == 0 {
    let target = names[gen.next(names.length())]
    edits.push(Insert("pass", Amp(target, 1.0).build()))
    for entry in start {
      if entry.1.inputs().contains(target) {
        edits.push(Replace(entry.0, entry.1.rewired(target, "pass").build()))
      }
    }
  }
  if gen.next(2) == 0 {
    edits.push(Delete("lead"))
  }
  if gen.next(2) == 0 {
    edits.push(
      Insert(
        "unread",
        edit_node(gen, names, outputs=false, stereo=false).build(),
      ),
    )
  }
  if gen.next(2) == 0 {
    let (name, node) = start[1 + gen.next(start.length() - 1)]
    edits.push(Replace(name, node.build()))
  }
  let unit = gen.next(2) == 0
  if gen.next(2) == 0 || (edits.length() == 0 && !unit) {
    edits.push(
      Insert("passing", Amp(names[gen.next(names.length())], 1.0).build()),
    )
    edits.push(Delete("passing"))
  }
  if unit {
    edits.push(Delete("unit"))
  }
  guard queue(edits) is Ok(_) else { return false }
  blocks_of(edited.block, 4) == blocks_of(plain.block, 4)
}

///|
test "prop: edits a surviving node cannot hear leave its state and sound unchanged" {
  @qc.quick_check_fn(
    seed => {
      (inaudible_edits_keep_state(seed, false) &&
      inaudible_edits_keep_state(seed, true)) catch {
        _ => false
      }
    },
    max_success=300,
  )
}

///|
/// A node of an acyclic document replaced by one whose first input is
/// itself, then deleted in the same batch: the batch is refused with
/// `DeletedNodeHasNoInput` exactly when another entry reads the node, and
/// otherwise leaves every other entry as it was.
fn self_reading_delete(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let start = edit_start(gen, stereo=false)
  let at = gen.next(start.length() - 1)
  let name = start[at].0
  let read = start.iter().any(entry => entry.1.inputs().contains(name))
  let document = edit_document(start)
  let edits : Array[@graph.GraphTopologyEdit] = [
    Replace(name, Amp(name, 0.5).build()),
    Delete(name),
  ]
  let edited = document.edit(edits) catch {
    Topology(1, DeletedNodeHasNoInput(refused)) =>
      return read && refused == name
    _ => return false
  }
  let kept = start.filter(entry => entry.0 != name)
  !read &&
  edited.entries().length() == kept.length() &&
  kept.iter().all(entry => edited.node(entry.0) == Some(entry.1.build()))
}

///|
test "prop: deleting a node that reads itself rewires nothing to it" {
  @qc.quick_check_fn(
    seed => self_reading_delete(seed) catch { _ => false },
    max_success=300,
  )
}

///|
test "a batch whose graph does not compile is rejected with the compile error" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let controller = @graph.DspTopologyController::from_document(
    @graph.GraphDocument::of([
      ("src", @graph.DspNode::oscillator(Sine, 220.0)),
      ("node", @graph.DspNode::gain("src", 1.0)),
      ("out", @graph.DspNode::output("node")),
    ]),
    no_bindings(),
    ctx,
    channels=Mono,
  )
  let queued = Ok(
    controller.queue_topology_edit(
      Replace("node", @graph.DspNode::pan("src", 0.0)),
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(
    queued is Err(RecompileRejected(WrongChannels("out", Mono, Stereo))),
  )
}
