///|
let retired_probe : Array[String] = [
  "node", "src", "wide", "fb", "x1", "x2", "x3", "y1", "y2", "y3",
]

///|
/// A document with what its accessors and a fresh analysis told when it
/// was taken, and an analysis of it to compile from.
priv struct DocumentView {
  document : @graph.GraphDocument
  entries : Array[(String, @graph.DspNode)]
  revision : Int64
  retired : Array[Bool]
  analysis : @graph.AnalyzedGraph
  used : @graph.AnalyzedGraph
}

///|
fn DocumentView::of(document : @graph.GraphDocument) -> DocumentView {
  {
    document,
    entries: document.entries(),
    revision: document.revision().value(),
    retired: retired_probe.map(name => document.contains_retired_node(name)),
    analysis: @graph.AnalyzedGraph::analyze(document),
    used: @graph.AnalyzedGraph::analyze(document),
  }
}

///|
fn DocumentView::holds(self : DocumentView) -> Bool {
  self.document.entries() == self.entries &&
  self.document.length() == self.entries.length() &&
  self.document.revision().value() == self.revision &&
  retired_probe.map(name => self.document.contains_retired_node(name)) ==
  self.retired &&
  @graph.AnalyzedGraph::analyze(self.document) == self.analysis &&
  self.used == self.analysis
}

///|
fn case_values(
  gen : ChannelsGen,
  case : ParamCase,
) -> (@graph.GraphParam) -> Double {
  let values = case.params.map(entry => gen.between(entry.1, entry.2))
  param => values[case.params.search_by(entry => entry.0 == param).unwrap()]
}

///|
/// The range a write to `param` of the node named `name` lands in, when
/// known.
fn control_range(
  case : ParamCase,
  name : String,
  param : @graph.GraphParam,
) -> (Double, Double)? {
  if name == "node" {
    case.params
    .iter()
    .find_first(entry => entry.0 == param)
    .map(entry => (entry.1, entry.2))
  } else {
    match param {
      Value | Amount => Some((-2.0, 2.0))
      Frequency => Some((20.0, 2000.0))
      Position => Some((-1.0, 1.0))
      _ => None
    }
  }
}

///|
fn control_value(
  gen : ChannelsGen,
  case : ParamCase,
  key : Ctl,
  valid~ : Bool,
) -> Double {
  match key {
    Gate(_) => gen.next(2).to_double()
    Param(name, param) =>
      match control_range(case, name, param) {
        Some((low, high)) if valid => gen.between(low, high)
        _ => if gen.next(2) == 0 { 0.0 / 0.0 } else { gen.between(-3.0, 3.0) }
      }
  }
}

///|
fn random_controls(
  gen : ChannelsGen,
  case : ParamCase,
  keys : Array[Ctl],
) -> Array[(Ctl, Double)] {
  guard keys.length() > 0 else { return [] }
  Array::makei(1 + gen.next(3), _ => {
    let key = keys[gen.next(keys.length())]
    (key, control_value(gen, case, key, valid=gen.next(4) != 0))
  })
}

///|
/// Replacements of "node" by another node of its case, inserts of unread
/// oscillators named `prefix` and a count, deletes of names `inserted` holds,
/// and deletes of a missing node.
fn topology_edits(
  gen : ChannelsGen,
  case : ParamCase,
  prefix : String,
  inserted : Array[String],
  count : Ref[Int32],
) -> Array[@graph.GraphTopologyEdit] {
  let edits : Array[@graph.GraphTopologyEdit] = []
  for _ in 0..<(1 + gen.next(3)) {
    match gen.next(8) {
      0 | 1 | 2 =>
        edits.push(Replace("node", (case.make)(case_values(gen, case))))
      3 | 4 => {
        count.val += 1
        let name = "\{prefix}\{count.val}"
        inserted.push(name)
        edits.push(
          Insert(
            name,
            @graph.DspNode::oscillator(Sine, gen.between(50.0, 800.0)),
          ),
        )
      }
      5 | 6 if inserted.length() > 0 =>
        edits.push(Delete(inserted[gen.next(inserted.length())]))
      _ => edits.push(Delete("ghost"))
    }
  }
  edits
}

///|
/// An accepted write when `keys` binds a parameter, then random writes,
/// batches, blocks and calls of `other`.
fn drive_rig(
  gen : ChannelsGen,
  case : ParamCase,
  rig : GraphRig,
  keys : Array[Ctl],
  other : () -> Unit,
) -> Unit {
  let params = keys.filter(key => key is Param(_, _))
  if params.length() > 0 {
    let key = params[gen.next(params.length())]
    ignore((rig.set)(key, control_value(gen, case, key, valid=true)))
  }
  for _ in 0..<(2 + gen.next(8)) {
    match gen.next(4) {
      0 if keys.length() > 0 => {
        let key = keys[gen.next(keys.length())]
        ignore(
          (rig.set)(key, control_value(gen, case, key, valid=gen.next(4) != 0)),
        )
      }
      1 => ignore((rig.set_all)(random_controls(gen, case, keys)))
      2 => other()
      _ => ignore((rig.block)())
    }
  }
}

///|
/// Compile `view`'s analysis and play and control it, then play, control
/// and edit a topology controller of its document.
fn use_document(
  gen : ChannelsGen,
  case : ParamCase,
  view : DocumentView,
  stereo : Bool,
  ctx : DspContext,
) -> Unit raise {
  let bindings = ctl_bindings(view.document)
  let keys = bindings.map(binding => binding.key)
  let template = @graph.BoundTemplate::of(view.used, bindings)
  if stereo {
    let rig = stereo_rig(@graph.StereoDsp::compile(template, ctx), ctx)
    drive_rig(gen, case, rig, keys, () => ignore((rig.block)()))
  } else {
    let dsp = @graph.Dsp::compile(template, ctx)
    drive_rig(gen, case, mono_rig(dsp, ctx), keys, () => {
      if gen.next(2) == 0 {
        ignore(
          dsp.restart(
            staged(key => dsp.slot(key), random_controls(gen, case, keys)),
          ),
        )
      } else {
        dsp.reset_runtime_state()
      }
    })
  }
  let fade = if gen.next(2) == 0 { 0 } else { gen.next(129) }
  let (controller, queue) = controller_rig(
    view.document,
    bindings,
    stereo,
    fade,
    ctx,
  )
  let inserted = []
  let count = Ref(0)
  drive_rig(gen, case, controller, keys, () => {
    ignore(queue(topology_edits(gen, case, "x", inserted, count)))
  })
}

///|
fn documents_survive_use(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let cases = param_cases()
  let case = cases[gen.next(cases.length())]
  let place = ParamPlace::random(gen)
  let stereo = param_stereo(case, place)
  let ctx = param_context()
  let document = param_document(case, place, case_values(gen, case))
  let documents = [document]
  let edits = topology_edits(gen, case, "y", [], Ref(0))
  if (Some(document.edit(edits)) catch { _ => None }) is Some(edited) {
    documents.push(edited)
  }
  let views = documents.map(DocumentView::of)
  for view in views {
    use_document(gen, case, view, stereo, ctx)
  }
  views.iter().all(view => view.holds())
}

///|
test "prop: compiling, controlling and editing leave a document and its analysis unchanged" {
  @qc.quick_check_fn(
    seed => documents_survive_use(seed) catch { _ => false },
    max_success=200,
  )
}
