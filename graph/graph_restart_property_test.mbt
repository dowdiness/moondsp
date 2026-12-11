///|
/// A pitched, filtered, enveloped graph: key 0 is the pitch, 1 the cutoff,
/// 2 the gate, 3 the cell "level", and 4 both the cell "pan" and the
/// filter's Q.
fn restart_template() -> @graph.Patch[Int32] raise {
  @graph.Patch([
    ("osc", @graph.Node::oscillator(Saw, 220.0)),
    (
      "filter",
      @graph.Node::biquad(input="osc", mode=LowPass, cutoff_hz=2000.0, q=0.7),
    ),
    (
      "env",
      @graph.Node::adsr(attack=0.001, decay=0.002, sustain=0.5, release=0.004),
    ),
    (
      "amp",
      @graph.Node::envelope_gain(input="filter", envelope="env", level=1.0),
    ),
    ("out", @graph.Node::output("amp")),
  ]).with_controls([
    @graph.Binding::param(key=0, node="osc", param=Frequency, unit=MidiToHz),
    @graph.Binding::param(key=1, node="filter", param=Cutoff),
    @graph.Binding::gate(key=2, node="env"),
    @graph.Binding::value(key=3, name="level", min=0.0, max=1.0, default=0.5),
    @graph.Binding::value(key=4, name="pan", min=-1.0, max=1.0, default=0.0),
    @graph.Binding::param(key=4, node="filter", param=Q),
  ])
}

///|
/// A value for `key`, inside every target's range or, one time in four,
/// anywhere.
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
/// Random writes, then a random batch: `restart` either refuses it, as
/// `check_all` would, changing nothing, cells included, or sounds and reads
/// as `reset_runtime_state` followed by `set_all`.
fn restart_is_reset_then_apply(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let template = restart_template()
  let restarted = @graph.AudioPatch(template, ctx)
  let model = @graph.AudioPatch(template, ctx)
  let cells = [template.value("level").unwrap(), template.value("pan").unwrap()]
  let out = restarted.left()
  let expected = model.left()
  // Both graphs get the same history, so they hold the same state.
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
  for cell in cells {
    guard restarted.value(cell) == model.value(cell) else { return false }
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

///|
/// A cell bound or initial value, on a grid so drawn ranges collide, and
/// now and then `NaN`.
fn cell_value(gen : ChannelsGen) -> Double {
  match gen.next(9) {
    0 => 0.0 / 0.0
    n => [-1.0, 0.0, 0.5, 1.0][n % 4]
  }
}

///|
/// Random cell bindings: names "a" and "b" under keys 0 to 2, ranges ordered
/// or not, initial values inside or not. `BoundTemplate::of` refuses the
/// first binding naming a cell an earlier binding of its key names, then the
/// first whose initial value lies outside its range or whose range and
/// initial value differ from its cell's first binding, by index; otherwise
/// each name is its own cell, holding its initial value in a compiled graph.
fn cell_bindings_validate_as_modelled(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let graph = @graph.Patch([
    ("src", @graph.Node::constant(1.0)),
    ("out", @graph.Node::output("src")),
  ])
  let drawn = Array::makei(1 + gen.next(5), _ => {
    let (least, greatest, initial) = match gen.next(4) {
      0 | 1 => (-1.0, 1.0, 0.0)
      2 => [(-1.0, 1.0, 0.5), (0.0, 1.0, 0.0)][gen.next(2)]
      _ => (cell_value(gen), cell_value(gen), cell_value(gen))
    }
    (gen.next(3), ["a", "b"][gen.next(2)], least, greatest, initial)
  })
  let mut wanted : @graph.PatchError? = None
  let firsts : Map[String, (Double, Double, Double)] = Map([])
  for index, entry in drawn {
    let (key, name, least, greatest, initial) = entry
    for earlier in 0..<index {
      if drawn[earlier].0 == key && drawn[earlier].1 == name {
        wanted = Some(DuplicateValueBinding(index, name))
        break
      }
    }
    if wanted is Some(_) {
      break
    }
    let range = (least, greatest, initial)
    if !(least <= initial && initial <= greatest) ||
      firsts.get(name).unwrap_or(range) != range {
      wanted = Some(InvalidValueRange(index, name))
      break
    }
    firsts[name] = range
  }
  let bindings = drawn.map(entry => {
    @graph.Binding::value(
      key=entry.0,
      name=entry.1,
      min=entry.2,
      max=entry.3,
      default=entry.4,
    )
  })
  let template = graph.with_controls(bindings) catch {
    error => return wanted == Some(error)
  }
  guard wanted is None && template.value("c") is None else { return false }
  let dsp = @graph.AudioPatch(template, ctx)
  let cells = []
  for name, range in firsts {
    guard template.value(name) is Some(cell) &&
      !cells.contains(cell) &&
      dsp.value(cell) == range.2 else {
      return false
    }
    cells.push(cell)
  }
  true
}

///|
test "prop: a template takes cell bindings with one range per cell holding its initial value" {
  @qc.quick_check_fn(
    seed => cell_bindings_validate_as_modelled(seed) catch { _ => false },
    max_success=400,
  )
}

///|
/// A target of a key in the cell model: cell `index`, or the filter's Q.
priv enum CellModelTarget {
  CellAt(Int32)
  FilterQ
}

///|
/// The restart template's graph with keys 0 to 2 its pitch, cutoff and gate,
/// and one to three cells "c0".. with random ranges, bound under keys 3 to
/// 5, some under two, with key 5 maybe also binding the filter's Q, in a
/// random order: the template, each cell's range and initial value, and
/// each binding of keys 3 to 5 in binding order.
fn cell_model_case(
  gen : ChannelsGen,
) -> (
  @graph.Patch[Int32],
  Array[(String, Double, Double, Double)],
  Array[(Int32, CellModelTarget)],
) raise {
  let specs = Array::makei(1 + gen.next(3), index => {
    let least = gen.between(-2.0, 0.0)
    let greatest = gen.between(0.0, 2.0)
    ("c\{index}", least, greatest, gen.between(least, greatest))
  })
  let keyed : Array[(Int32, CellModelTarget)] = []
  let place = (entry : (Int32, CellModelTarget)) => {
    keyed.insert(gen.next(keyed.length() + 1), entry)
  }
  for index in 0..<specs.length() {
    let first = 3 + gen.next(3)
    place((first, CellAt(index)))
    if gen.next(2) == 0 {
      place((3 + (first - 3 + 1 + gen.next(2)) % 3, CellAt(index)))
    }
  }
  if gen.next(2) == 0 {
    place((5, FilterQ))
  }
  let bindings = [
    @graph.Binding::param(key=0, node="osc", param=Frequency, unit=MidiToHz),
    @graph.Binding::param(key=1, node="filter", param=Cutoff),
    @graph.Binding::gate(key=2, node="env"),
  ]
  for entry in keyed {
    bindings.push(
      match entry.1 {
        CellAt(index) => {
          let (name, min, max, default) = specs[index]
          @graph.Binding::value(key=entry.0, name~, min~, max~, default~)
        }
        FilterQ => @graph.Binding::param(key=5, node="filter", param=Q)
      },
    )
  }
  (restart_template().with_controls(bindings), specs, keyed)
}

///|
/// Random keyed writes, batches set, checked or restarted from, and resets,
/// against a model of the cells.
fn cells_follow_model(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let (template, specs, keyed) = cell_model_case(gen)
  let dsp = @graph.AudioPatch(template, ctx)
  let refs = specs.map(spec => template.value(spec.0).unwrap())
  let model = specs.map(spec => spec.3)
  let refusal = (key : Int32, value : Double, entry : Int32?) => {
    let mut found : @graph.PatchRejection[Int32]? = None
    for target in keyed {
      guard target.0 == key && found is None else { continue }
      match target.1 {
        CellAt(index) => {
          let (name, least, greatest, _) = specs[index]
          if value < least || value > greatest {
            found = Some(InvalidValue(key, name, value, entry~))
          }
        }
        FilterQ =>
          if !(value > 0.0) {
            found = Some(InvalidParamValue(key, "filter", Q, value, entry~))
          }
      }
    }
    found
  }
  let apply = (key : Int32, value : Double) => {
    for target in keyed {
      if target is (bound, CellAt(index)) && bound == key {
        model[index] = value
      }
    }
  }
  let draw = (key : Int32) => {
    match key {
      0 => gen.between(30.0, 90.0)
      1 => gen.between(100.0, 8000.0)
      2 => gen.next(2).to_double()
      _ => gen.between(-3.0, 3.0)
    }
  }
  let bound = [0, 1, 2]
  for target in keyed {
    if !bound.contains(target.0) {
      bound.push(target.0)
    }
  }
  let batch = @graph.ControlUpdate(capacity=4)
  for _ in 0..<(1 + gen.next(12)) {
    match gen.next(5) {
      0 => {
        let key = gen.next(7)
        let value = draw(key)
        let wanted = if bound.contains(key) {
          refusal(key, value, None)
        } else {
          Some(@graph.PatchRejection::UnknownKey(key, entry=None))
        }
        let result = if key == 2 {
          dsp.set_gate(key, value == 1.0)
        } else {
          dsp.set(key, value)
        }
        guard (result is Applied) == (wanted is None) else { return false }
        if wanted is None {
          apply(key, value)
        } else {
          guard dsp.last_rejection() == wanted && dsp.refused_entry() is None else {
            return false
          }
        }
      }
      1 | 2 | 3 as op => {
        batch.clear()
        let writes = Array::makei(1 + gen.next(4), _ => {
          let key = bound[gen.next(bound.length())]
          (key, draw(key))
        })
        let mut wanted : (Int32, @graph.PatchRejection[Int32])? = None
        for index, write in writes {
          if write.0 == 2 {
            ignore(
              batch.set_gate(
                template.gate_control(write.0).unwrap(),
                write.1 == 1.0,
              ),
            )
          } else {
            ignore(batch.set(template.control(write.0).unwrap(), write.1))
          }
          if wanted is None &&
            refusal(write.0, write.1, Some(index)) is Some(rejection) {
            wanted = Some((index, rejection))
          }
        }
        let result = match op {
          1 => dsp.apply(batch)
          2 => dsp.check(batch)
          _ => dsp.restart(batch)
        }
        match wanted {
          Some((index, rejection)) => {
            guard !(result is Applied) &&
              dsp.last_rejection() == Some(rejection) &&
              dsp.refused_entry() == Some(index) else {
              return false
            }
          }
          None => {
            guard result is Applied else { return false }
            if op == 3 {
              for index, spec in specs {
                model[index] = spec.3
              }
            }
            if op != 2 {
              for write in writes {
                apply(write.0, write.1)
              }
            }
          }
        }
      }
      _ => {
        dsp.reset()
        for index, spec in specs {
          model[index] = spec.3
        }
      }
    }
    for index, cell in refs {
      guard dsp.value(cell) == model[index] else { return false }
    }
  }
  true
}

///|
test "prop: cells hold their initial value after a reset or restart, else their last accepted value" {
  @qc.quick_check_fn(
    seed => cells_follow_model(seed) catch { _ => false },
    max_success=400,
  )
}
