///|
const GATE_KEY : Int32 = 9

///|
/// A key bound to `param` through `unit` and `scale`.
priv struct KeyedTarget {
  key : Int32
  param : @graph.NodeParam
  unit : @graph.ControlUnit
  scale : Double
}

///|
fn keyed_dsp(
  case : ParamCase,
  value : (@graph.NodeParam) -> Double,
  targets : Array[KeyedTarget],
  ctx : DspContext,
) -> (() -> Array[Double], @graph.PatchRuntime[Int32]) raise {
  let bindings = targets.map(t => (t.key, t.param, t.unit, t.scale))
  let patch = if case.gated {
    param_patch(case, plain_place, value, bindings, gate_key=GATE_KEY)
  } else {
    param_patch(case, plain_place, value, bindings)
  }
  let dsp = @graph.PatchRuntime(patch, ctx, channels=rig_channels(case.stereo))
  (
    rig_block(
      ctx,
      dsp.channels(),
      () => dsp.process(),
      () => dsp.output().left(),
      () => dsp.output().right(),
    ),
    dsp,
  )
}

///|
fn keyed_set_all(
  dsp : @graph.PatchRuntime[Int32],
  controls : Array[(Int32, Double)],
) -> (@graph.ControlStatus, @graph.PatchRejection[Int32]?)? {
  if controls.length() == 1 {
    match dsp.set(controls[0].0, controls[0].1) {
      Applied => None
      error => Some((error, dsp.last_rejection()))
    }
  } else {
    keyed_staged(
      key => dsp.control(key),
      batch => dsp.check(batch),
      batch => dsp.apply(batch),
      () => dsp.last_rejection(),
      controls,
    )
  }
}

///|
fn keyed_staged(
  slot : (Int32) -> @graph.ParamHandle[Int32]?,
  check_all : (@graph.ControlBatch[Int32]) -> @graph.ControlStatus,
  set_all : (@graph.ControlBatch[Int32]) -> @graph.ControlStatus,
  last_rejection : () -> @graph.PatchRejection[Int32]?,
  controls : Array[(Int32, Double)],
) -> (@graph.ControlStatus, @graph.PatchRejection[Int32]?)? {
  let batch = @graph.ControlBatch(capacity=controls.length()) catch {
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
                Some(UnknownKey(key=control.0, entry=Some(batch.length()))),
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
fn rejection_code(
  rejection : @graph.PatchRejection[Int32],
) -> @graph.ControlStatus {
  match rejection {
    UnknownKey(..) => UnknownKey
    UnknownHandle(_) => UnknownHandle
    InvalidParamValue(..) => InvalidParamValue
    CapacityExceeded => CapacityExceeded
  }
}

///|
fn keyed_runs(
  process : () -> Array[Double],
  dsp : @graph.PatchRuntime[Int32],
  gated : Bool,
) -> Array[Double] {
  let samples = []
  if gated {
    ignore(dsp.set_gate(GATE_KEY, true))
  }
  for block in 0..<6 {
    if gated && block == 3 {
      ignore(dsp.set_gate(GATE_KEY, false))
    }
    samples.push_iter(process().iter())
  }
  samples
}

///|
fn keyed_controls_match_authoring(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = param_context()
  let settable = param_cases().filter(case => case.params.length() > 0)
  let case = settable[gen.next(settable.length())]
  let targets : Array[KeyedTarget] = []
  for entry in case.params {
    if gen.next(3) != 0 {
      let (param, _, _) = entry
      let unit : @graph.ControlUnit = if param is Value && gen.next(2) == 0 {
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
  let value_of = (param : @graph.NodeParam) => {
    values[params.search(param).unwrap()]
  }
  let (process, dsp) = keyed_dsp(case, value_of, targets, ctx)
  for _ in 0..<(1 + gen.next(5)) {
    let controls = Array::makei(1 + gen.next(3), _ => {
      let key = gen.next(4)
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
    let mut expected : @graph.PatchRejection[Int32]? = None
    let writes : Array[(@graph.NodeParam, Double)] = []
    for index, control in controls {
      let entry = if controls.length() == 1 { None } else { Some(index) }
      let (key, value) = control
      let of_key = targets.filter(target => target.key == key)
      if of_key.length() == 0 {
        expected = Some(UnknownKey(key~, entry~))
        break
      }
      for target in of_key {
        let converted = target.unit.convert(value) * target.scale
        if !in_domain(
            case.kind,
            target.param,
            converted,
            false,
            case_max_delay(case),
          ) {
          expected = Some(
            InvalidParamValue(
              key~,
              node=0,
              param=target.param,
              value=converted,
              entry~,
            ),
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
      (Some((error, Some(rejection))), Some(wanted)) => {
        if error != rejection_code(wanted) {
          return false
        }
        match (rejection, wanted) {
          (
            InvalidParamValue(key=k1, param=p1, value=v1, entry=e1, ..),
            InvalidParamValue(key=k2, param=p2, value=v2, entry=e2, ..),
          ) =>
            if k1 != k2 || p1 != p2 || !same_value(v1, v2) || e1 != e2 {
              return false
            }
          _ =>
            if @debug.to_string(rejection) != @debug.to_string(wanted) {
              return false
            }
        }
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
