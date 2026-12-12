///|
/// A pitched, filtered, enveloped graph: key 0 is the pitch, 1 the cutoff,
/// 2 the gate, 3 the gain, and 4 the filter's Q.
fn restart_template() -> @graph.Patch[Int32] raise {
  @graph.Patch::build(p => {
    let freq = p.param(0, default=220.0, unit=MidiToHz)
    let osc = p.saw(freq)
    let filter = osc.lowpass(
      cutoff_hz=2000.0,
      q=0.7,
      cutoff_bind=@graph.ParamBind(1),
      q_bind=@graph.ParamBind(4),
    )
    let gate = p.gate(2)
    let env = p.adsr(
      gate~,
      attack=0.001,
      decay=0.002,
      sustain=0.5,
      release=0.004,
    )
    filter.apply_envelope(env, level=1.0, bind=@graph.ParamBind(3))
  })
}

///|
fn restart_value(gen : ChannelsGen, key : Int32) -> Double {
  if gen.next(4) == 0 {
    return gen.between(-3.0, 30000.0)
  }
  match key {
    0 => gen.between(30.0, 90.0)
    1 => gen.between(100.0, 8000.0)
    2 => gen.next(2).to_double()
    3 => gen.between(0.0, 1.0)
    _ => gen.between(0.1, 1.0)
  }
}

///|
fn restart_is_reset_then_apply(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let template = restart_template()
  let restarted = @graph.PatchRuntime(template, ctx)
  let model = @graph.PatchRuntime(template, ctx)
  let out = restarted.output().left()
  let expected = model.output().left()
  for _ in 0..<gen.next(6) {
    let key = gen.next(5)
    let value = restart_value(gen, key)
    if key == 2 {
      ignore(restarted.set_gate(key, value == 1.0))
      ignore(model.set_gate(key, value == 1.0))
    } else {
      ignore(restarted.set(key, value))
      ignore(model.set(key, value))
    }
    restarted.process()
    model.process()
  }
  let batch = @graph.ControlUpdate(capacity=4)
  for _ in 0..<(1 + gen.next(4)) {
    let key = gen.next(5)
    let value = restart_value(gen, key)
    if key == 2 {
      ignore(batch.set_gate(template.gate_control(key).unwrap(), value == 1.0))
    } else {
      ignore(batch.set(template.control(key).unwrap(), value))
    }
  }
  let refused = model.check(batch)
  match (restarted.restart(batch), refused) {
    (Applied, Applied) => {
      model.reset()
      guard model.apply(batch) is Applied else { return false }
    }
    (error, wanted) if !(error is Applied) && !(wanted is Applied) =>
      if error != wanted || restarted.last_rejection() != model.last_rejection() {
        return false
      }
    _ => return false
  }
  for _ in 0..<4 {
    restarted.process()
    model.process()
    for i in 0..<64 {
      guard out.get(i) == expected.get(i) else { return false }
    }
  }
  true
}

///|
test "prop: restart changes nothing or equals reset then apply" {
  @qc.quick_check_fn(
    seed => restart_is_reset_then_apply(seed) catch { _ => false },
    max_success=300,
  )
}
