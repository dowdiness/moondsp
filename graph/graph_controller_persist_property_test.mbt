///|
/// A stateless node, described by its inputs and its one parameter.
priv enum PersistNode {
  PConst(Double)
  PGain(String, Double)
  PClip(String, Double)
  PMix(String, String)
  PMul(String, String)
  PPan(String, Double)
  POut(String)
}

///|
fn PersistNode::inputs(self : PersistNode) -> Array[String] {
  match self {
    PConst(_) => []
    PGain(a, _) | PClip(a, _) | PPan(a, _) | POut(a) => [a]
    PMix(a, b) | PMul(a, b) => [a, b]
  }
}

///|
fn PersistNode::rewired(
  self : PersistNode,
  from : String,
  to : String,
) -> PersistNode {
  let swap = name => if name == from { to } else { name }
  match self {
    PConst(_) => self
    PGain(a, v) => PGain(swap(a), v)
    PClip(a, v) => PClip(swap(a), v)
    PMix(a, b) => PMix(swap(a), swap(b))
    PMul(a, b) => PMul(swap(a), swap(b))
    PPan(a, v) => PPan(swap(a), v)
    POut(a) => POut(swap(a))
  }
}

///|
fn PersistNode::param(self : PersistNode) -> @graph.GraphParam? {
  match self {
    PConst(_) => Some(Value)
    PGain(_, _) => Some(Amount)
    PClip(_, _) => Some(Threshold)
    PPan(_, _) => Some(Position)
    PMix(_, _) | PMul(_, _) | POut(_) => None
  }
}

///|
fn PersistNode::value(self : PersistNode) -> Double? {
  match self {
    PConst(v) | PGain(_, v) | PClip(_, v) | PPan(_, v) => Some(v)
    PMix(_, _) | PMul(_, _) | POut(_) => None
  }
}

///|
fn PersistNode::with_value(self : PersistNode, value : Double) -> PersistNode {
  match self {
    PConst(_) => PConst(value)
    PGain(a, _) => PGain(a, value)
    PClip(a, _) => PClip(a, value)
    PPan(a, _) => PPan(a, value)
    PMix(_, _) | PMul(_, _) | POut(_) => self
  }
}

///|
fn PersistNode::build(self : PersistNode) -> @graph.DspNode {
  match self {
    PConst(v) => @graph.DspNode::constant(v)
    PGain(a, v) => @graph.DspNode::gain(a, v)
    PClip(a, v) => @graph.DspNode::clip(a, v)
    PMix(a, b) => @graph.DspNode::mix(a, b)
    PMul(a, b) => @graph.DspNode::mul(a, b)
    PPan(a, v) => @graph.DspNode::pan(a, v)
    POut(a) => @graph.DspNode::output(a)
  }
}

///|
fn persist_document(
  entries : Array[(String, PersistNode)],
) -> @graph.GraphDocument raise {
  @graph.GraphDocument::of(entries.map(entry => (entry.0, entry.1.build())))
}

///|
fn persist_value(gen : ChannelsGen, param : @graph.GraphParam) -> Double {
  match param {
    Threshold => gen.between(0.05, 2.0)
    Position => gen.between(-1.0, 1.0)
    _ => gen.between(-1.5, 1.5)
  }
}

///|
fn persist_pass(gen : ChannelsGen, input : String) -> PersistNode {
  if gen.next(2) == 0 {
    PGain(input, persist_value(gen, Amount))
  } else {
    PClip(input, persist_value(gen, Threshold))
  }
}

///|
/// A chain from a constant through a gain or clip, then gains, clips, sums
/// and products with earlier nodes or fresh constants, a pan and stereo
/// gains or clips when `stereo`, and an output. Every sum and product reads
/// the chain, so none folds away a node a binding could name.
fn persist_start(
  gen : ChannelsGen,
  stereo~ : Bool,
) -> Array[(String, PersistNode)] {
  let entries : Array[(String, PersistNode)] = [
    ("a0", PConst(persist_value(gen, Value))),
    ("a1", persist_pass(gen, "a0")),
  ]
  let mut last = "a1"
  for index in 2..<(2 + gen.next(4)) {
    let node = match gen.next(4) {
      0 | 1 => persist_pass(gen, last)
      kind => {
        let other = if gen.next(2) == 0 {
          let constant = "b\{index}"
          entries.push((constant, PConst(persist_value(gen, Value))))
          constant
        } else {
          entries[gen.next(entries.length())].0
        }
        if kind == 2 {
          PMix(last, other)
        } else {
          PMul(last, other)
        }
      }
    }
    entries.push(("a\{index}", node))
    last = "a\{index}"
  }
  if stereo {
    entries.push(("pan", PPan(last, persist_value(gen, Position))))
    last = "pan"
    for index in 0..<gen.next(3) {
      entries.push(("s\{index}", persist_pass(gen, last)))
      last = "s\{index}"
    }
  }
  entries.push(("out", POut(last)))
  entries
}

///|
/// A key binding the parameter of a node at a scale.
priv struct PersistBinding {
  key : Int32
  node : String
  param : @graph.GraphParam
  scale : Double
}

///|
fn persist_admits(
  bound : Array[PersistBinding],
  key : Int32,
  value : Double,
) -> Bool {
  let targets = bound.filter(binding => binding.key == key)
  targets.length() > 0 &&
  targets
  .iter()
  .all(binding => {
    let target = value * binding.scale
    !target.is_nan() &&
    !target.is_inf() &&
    (!(binding.param is Threshold) || target > 0.0)
  })
}

///|
fn persist_apply(
  entries : Array[(String, PersistNode)],
  bound : Array[PersistBinding],
  key : Int32,
  value : Double,
) -> Unit {
  for binding in bound {
    if binding.key == key {
      let at = entries.search_by(entry => entry.0 == binding.node).unwrap()
      entries[at] = (
        binding.node,
        entries[at].1.with_value(value * binding.scale),
      )
    }
  }
}

///|
fn persist_draw(gen : ChannelsGen) -> Double {
  match gen.next(8) {
    0 => 0.0 / 0.0
    1 => 1.0 / 0.0
    _ => gen.between(-1.5, 2.0)
  }
}

///|
/// A topology controller behind one surface; `block` returns the left
/// channel before the right.
priv struct PersistRig {
  block : () -> Array[Double]
  set : (Int32, Double) -> @graph.GraphControlError?
  set_all : (Array[(Int32, Double)]) -> @graph.GraphControlError?
  queue : (Array[@graph.GraphTopologyEdit]) -> Result[
    Unit,
    @graph.GraphTopologyQueueError,
  ]
}

///|
fn persist_rig(
  document : @graph.GraphDocument,
  bindings : Array[@graph.ControlBinding[Int32]],
  stereo : Bool,
  ctx : DspContext,
) -> PersistRig raise {
  let block = rig_block(ctx, stereo)
  if stereo {
    let controller = @graph.StereoDspTopologyController::from_document(
      document,
      bindings,
      ctx,
      crossfade_samples=0,
    )
    {
      block: block(buffers => controller.process(ctx, buffers[0], buffers[1])),
      set: (key, value) => controller.set(key, value),
      set_all: writes => {
        controller.set_all(staged(key => controller.slot(key), writes))
      },
      queue: edits => controller.queue_topology_edits(edits),
    }
  } else {
    let controller = @graph.DspTopologyController::from_document(
      document,
      bindings,
      ctx,
      crossfade_samples=0,
    )
    {
      block: block(buffers => controller.process(ctx, buffers[0])),
      set: (key, value) => controller.set(key, value),
      set_all: writes => {
        controller.set_all(staged(key => controller.slot(key), writes))
      },
      queue: edits => controller.queue_topology_edits(edits),
    }
  }
}

///|
/// One block of a fresh compile of `entries`.
fn persist_fresh(
  entries : Array[(String, PersistNode)],
  stereo : Bool,
  ctx : DspContext,
) -> Array[Double] raise {
  let template = unbound(
    @graph.AnalyzedGraph::analyze(persist_document(entries)),
  )
  let block = rig_block(ctx, stereo)
  if stereo {
    let dsp = @graph.StereoDsp::compile(template, ctx)
    block(buffers => dsp.process(ctx, buffers[0], buffers[1]))()
  } else {
    let dsp = @graph.Dsp::compile(template, ctx)
    block(buffers => dsp.process(ctx, buffers[0]))()
  }
}

///|
/// Random writes and batches, some refused, landing in `entries` exactly
/// when `rig` takes them; false when `rig` takes a refused one or refuses
/// an admitted one.
fn persist_writes(
  gen : ChannelsGen,
  rig : PersistRig,
  entries : Array[(String, PersistNode)],
  bound : Array[PersistBinding],
) -> Bool {
  for _ in 0..<gen.next(4) {
    if bound.length() > 0 && gen.next(3) == 0 {
      let writes = Array::makei(1 + gen.next(3), _ => {
        (bound[gen.next(bound.length())].key, persist_draw(gen))
      })
      let admitted = writes
        .iter()
        .all(write => persist_admits(bound, write.0, write.1))
      guard ((rig.set_all)(writes) is None) == admitted else { return false }
      if admitted {
        for write in writes {
          persist_apply(entries, bound, write.0, write.1)
        }
      }
    } else {
      let key = gen.next(4)
      let value = persist_draw(gen)
      let admitted = persist_admits(bound, key, value)
      guard ((rig.set)(key, value) is None) == admitted else { return false }
      if admitted {
        persist_apply(entries, bound, key, value)
      }
    }
  }
  true
}

///|
/// A batch of edits to `entries` in round `round` and the entries it gives,
/// or `None` when it ends with an edit of a missing node. Parameters are
/// replaced with new or authored values; unbound gains and clips swap kind
/// or, unless they read a constant, are deleted; gains and clips are
/// inserted after a node its readers then read through; unread constants
/// are inserted.
fn persist_edits(
  gen : ChannelsGen,
  start : Array[(String, PersistNode)],
  entries : Array[(String, PersistNode)],
  bound : Array[PersistBinding],
  round : Int32,
) -> (Array[@graph.GraphTopologyEdit], Array[(String, PersistNode)]?) {
  let after = entries.copy()
  let edits : Array[@graph.GraphTopologyEdit] = []
  let at = name => after.search_by(entry => entry.0 == name).unwrap()
  let free = name => !bound.iter().any(binding => binding.node == name)
  for step in 0..<(1 + gen.next(3)) {
    match gen.next(5) {
      0 => {
        let params = after.filter(entry => entry.1.param() is Some(_))
        let (name, node) = params[gen.next(params.length())]
        let param = node.param().unwrap()
        let authored = match start.search_by(entry => entry.0 == name) {
          Some(index) if start[index].1.param() == Some(param) =>
            start[index].1.value()
          _ => None
        }
        let value = match authored {
          Some(value) if gen.next(2) == 0 => value
          _ => persist_value(gen, param)
        }
        let replaced = node.with_value(value)
        after[at(name)] = (name, replaced)
        edits.push(Replace(name, replaced.build()))
      }
      1 => {
        let passes = after.filter(entry => {
          free(entry.0) && entry.1 is (PGain(_, _) | PClip(_, _))
        })
        if passes.length() > 0 {
          let (name, node) = passes[gen.next(passes.length())]
          let swapped : PersistNode = match node {
            PGain(input, _) => PClip(input, persist_value(gen, Threshold))
            _ => PGain(node.inputs()[0], persist_value(gen, Amount))
          }
          after[at(name)] = (name, swapped)
          edits.push(Replace(name, swapped.build()))
        }
      }
      2 => {
        let sources = after.filter(entry => !(entry.1 is POut(_)))
        let source = sources[gen.next(sources.length())].0
        let name = "p\{round}_\{step}"
        let pass = persist_pass(gen, source)
        edits.push(Insert(name, pass.build()))
        for index in 0..<after.length() {
          let (reader, node) = after[index]
          if node.inputs().contains(source) {
            let rewired = node.rewired(source, name)
            after[index] = (reader, rewired)
            edits.push(Replace(reader, rewired.build()))
          }
        }
        after.push((name, pass))
      }
      3 => {
        let deletable = after.filter(entry => {
          free(entry.0) &&
          entry.1 is (PGain(input, _) | PClip(input, _)) &&
          !(after[at(input)].1 is PConst(_))
        })
        if deletable.length() > 0 {
          let (name, node) = deletable[gen.next(deletable.length())]
          let input = node.inputs()[0]
          after.remove(at(name)) |> ignore
          for index in 0..<after.length() {
            after[index] = (after[index].0, after[index].1.rewired(name, input))
          }
          edits.push(Delete(name))
        }
      }
      _ => {
        let name = "u\{round}_\{step}"
        let constant = PersistNode::PConst(persist_value(gen, Value))
        after.push((name, constant))
        edits.push(Insert(name, constant.build()))
      }
    }
  }
  if gen.next(5) == 0 {
    edits.push(Replace("ghost", @graph.DspNode::constant(0.0)))
    return (edits, None)
  }
  (edits, Some(after))
}

///|
/// Through rounds of writes and edit batches, a crossfade-free controller
/// plays each block as a fresh compile of its document with every taken
/// write folded in, unless a later edit replaced the written node.
fn controller_writes_persist(seed : Int32, stereo : Bool) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = channels_context()
  let start = persist_start(gen, stereo~)
  let bound = []
  for entry in start {
    if entry.1.param() is Some(param) && gen.next(3) != 0 {
      bound.push({
        key: gen.next(3),
        node: entry.0,
        param,
        scale: [0.5, 1.0, 2.0][gen.next(3)],
      })
    }
  }
  let bindings = bound.map(binding => {
    @graph.ControlBinding::graph(
      key=binding.key,
      node=binding.node,
      param=binding.param,
      scale=binding.scale,
    )
  })
  let rig = persist_rig(persist_document(start), bindings, stereo, ctx)
  let mut entries = start.copy()
  for round in 0..<(1 + gen.next(4)) {
    guard persist_writes(gen, rig, entries, bound) &&
      (rig.block)() == persist_fresh(entries, stereo, ctx) else {
      return false
    }
    let (edits, after) = persist_edits(gen, start, entries, bound, round)
    let queued = (rig.queue)(edits)
    match (after, queued) {
      (Some(after), Ok(_)) => entries = after
      (None, Err(InvalidEdit(Topology(_, UnknownNode(_))))) => ()
      _ => return false
    }
    guard persist_writes(gen, rig, entries, bound) &&
      (rig.block)() == persist_fresh(entries, stereo, ctx) else {
      return false
    }
  }
  true
}

///|
test "prop: a controller write survives later edits unless they replace its node" {
  @qc.quick_check_fn(
    seed => {
      (controller_writes_persist(seed, false) &&
      controller_writes_persist(seed, true)) catch {
        _ => false
      }
    },
    max_success=300,
  )
}
