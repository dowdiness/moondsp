///|
const GATE_KEY : Int32 = 9

///|
/// A key bound to `param` through `unit` and `scale`.
priv struct KeyedTarget {
  key : Int32
  param : @graph.GraphParam
  unit : @graph.ControlUnit
  scale : Double
}

///|
fn keyed_dsp(
  case : ParamCase,
  value : (@graph.GraphParam) -> Double,
  targets : Array[KeyedTarget],
  ctx : DspContext,
) -> (() -> Array[Double], @graph.AudioPatch[Int32]) raise {
  let bindings : Array[@graph.ControlBinding[Int32]] = targets.map(target => {
    @graph.ControlBinding::graph(
      key=target.key,
      node="node",
      param=target.param,
      unit=target.unit,
      scale=target.scale,
    )
  })
  if case.gated {
    bindings.push(@graph.ControlBinding::gate(key=GATE_KEY, node="node"))
  }
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(param_document(case, plain_place, value)),
    bindings,
  )
  let dsp = @graph.AudioPatch::compile(
    template,
    ctx,
    channels=rig_channels(case.stereo),
  )
  (
    rig_block(
      ctx,
      dsp.channels(),
      () => dsp.process(ctx),
      dsp.left(),
      dsp.right(),
    ),
    dsp,
  )
}

///|
/// The code `keyed_set_all` returns, and the graph's `last_rejection`.
fn keyed_set_all(
  dsp : @graph.AudioPatch[Int32],
  controls : Array[(Int32, Double)],
) -> (@graph.ControlStatus, @graph.PatchRejection[Int32]?)? {
  if controls.length() == 1 {
    match dsp.set(controls[0].0, controls[0].1) {
      Applied => None
      error => Some((error, dsp.last_rejection()))
    }
  } else {
    keyed_staged(
      key => dsp.slot(key),
      batch => dsp.check(batch),
      batch => dsp.apply(batch),
      () => dsp.last_rejection(),
      controls,
    )
  }
}

///|
/// Stage `controls` by slot and `set_all` them. A key without a slot cannot
/// be staged: it is reported once the writes staged before it are checked.
fn keyed_staged(
  slot : (Int32) -> @graph.ControlSlot?,
  check_all : (@graph.ControlUpdate[Int32]) -> @graph.ControlStatus,
  set_all : (@graph.ControlUpdate[Int32]) -> @graph.ControlStatus,
  last_rejection : () -> @graph.PatchRejection[Int32]?,
  controls : Array[(Int32, Double)],
) -> (@graph.ControlStatus, @graph.PatchRejection[Int32]?)? {
  let batch = @graph.ControlUpdate(controls.length()) catch {
    NegativeCapacity(_) => abort("a length is not negative")
  }
  for control in controls {
    match slot(control.0) {
      Some(slot) => batch.set(slot, control.1)
      None =>
        return match check_all(batch) {
          Applied =>
            Some(
              (
                UnknownKey,
                Some(UnknownKey(control.0, entry=Some(batch.length()))),
              ),
            )
          error => Some((error, last_rejection()))
        }
    }
  }
  match set_all(batch) {
    Applied => None
    error => Some((error, last_rejection()))
  }
}

///|
/// The code a rejection reports.
fn rejection_code(
  rejection : @graph.PatchRejection[Int32],
) -> @graph.ControlStatus {
  match rejection {
    UnknownKey(_) => UnknownKey
    UnknownSlot(_) => UnknownSlot
    InvalidParamValue(_, _, _, _, ..) => InvalidParamValue
    InvalidGateValue(_, _, ..) => InvalidGateValue
    InvalidCellValue(_, _, _, ..) => InvalidValue
    BatchCapacityExceeded => CapacityExceeded
  }
}

///|
fn keyed_runs(
  process : () -> Array[Double],
  dsp : @graph.AudioPatch[Int32],
  gated : Bool,
) -> Array[Double] {
  let samples = []
  if gated {
    ignore(dsp.set(GATE_KEY, 1.0))
  }
  for block in 0..<6 {
    if gated && block == 3 {
      ignore(dsp.set(GATE_KEY, 0.0))
    }
    samples.push_iter(process().iter())
  }
  samples
}

///|
/// Random keyed writes against a model: each accepted batch sets every
/// target of its keys to `unit.convert(value) * scale`; a batch with an
/// unknown key or a converted value outside its domain changes nothing. The
/// graph then sounds as one authored with the model's values.
fn keyed_controls_match_authoring(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = param_context()
  let settable = param_cases().filter(case => case.params.length() > 0)
  let case = settable[gen.next(settable.length())]
  let targets : Array[KeyedTarget] = []
  for entry in case.params {
    if gen.next(3) != 0 {
      let (param, _, _) = entry
      let unit : @graph.ControlUnit = if (param is Frequency || param is Cutoff) &&
        gen.next(2) == 0 {
        MidiToHz
      } else {
        Linear
      }
      targets.push({
        key: gen.next(3),
        param,
        unit,
        scale: [1.0, 0.5, 2.0, -1.0][gen.next(4)],
      })
    }
  }
  let params = case.params.map(entry => entry.0)
  let values = params.map(param => param_default(case, param))
  let value_of = (param : @graph.GraphParam) => {
    values[params.search(param).unwrap()]
  }
  let (process, dsp) = keyed_dsp(case, value_of, targets, ctx)
  for _ in 0..<(1 + gen.next(5)) {
    let controls = Array::makei(1 + gen.next(3), _ => {
      let key = gen.next(4)
      // A value that lands inside the first target's range, or anywhere.
      let value = match targets.iter().find_first(target => target.key == key) {
        Some(target) if gen.next(4) != 0 => {
          let (_, low, high) = case.params
            .iter()
            .find_first(entry => entry.0 == target.param)
            .unwrap()
          let wanted = gen.param_between(target.param, low, high) / target.scale
          match target.unit {
            MidiToHz => 69.0 + 12.0 * @math.log2(wanted / 440.0)
            Linear => wanted
          }
        }
        _ => gen.between(-3.0, 3.0)
      }
      (key, value)
    })
    // The model: check the whole batch, then apply it.
    let mut expected : @graph.PatchRejection[Int32]? = None
    let writes : Array[(@graph.GraphParam, Double)] = []
    for index, control in controls {
      // A single control is `set`; several are staged as one batch.
      let entry = if controls.length() == 1 { None } else { Some(index) }
      let (key, value) = control
      let of_key = targets.filter(target => target.key == key)
      if of_key.length() == 0 {
        expected = Some(UnknownKey(key, entry~))
        break
      }
      for target in of_key {
        let converted = target.unit.convert(value) * target.scale
        if !in_domain(target.param, converted, false, case_max_delay(case)) {
          expected = Some(
            InvalidParamValue(key, "node", target.param, converted, entry~),
          )
          break
        }
        writes.push((target.param, converted))
      }
      if expected is Some(_) {
        break
      }
    }
    match (keyed_set_all(dsp, controls), expected) {
      (None, None) =>
        for write in writes {
          values[params.search(write.0).unwrap()] = write.1
        }
      (Some((error, Some(rejection))), Some(wanted)) =>
        if error != rejection_code(wanted) ||
          @debug.to_string(rejection) != @debug.to_string(wanted) {
          return false
        }
      _ => return false
    }
  }
  let (authored, authored_dsp) = keyed_dsp(case, value_of, [], ctx)
  keyed_runs(process, dsp, case.gated) ==
  keyed_runs(authored, authored_dsp, case.gated)
}

///|
test "prop: keyed writes sound as the graph authored with their converted values" {
  @qc.quick_check_fn(
    seed => keyed_controls_match_authoring(seed) catch { _ => false },
    max_success=400,
  )
}
