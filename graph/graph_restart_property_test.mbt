///|
/// A pitched, filtered, enveloped graph: key 0 is the pitch, 1 the cutoff,
/// 2 the gate, 3 the cell "level", and 4 both the cell "pan" and the
/// filter's Q.
fn restart_template() -> @graph.BoundTemplate[Int32] raise {
  @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(
      @graph.GraphDocument::of([
        ("osc", @graph.DspNode::oscillator(Saw, 220.0)),
        (
          "filter",
          @graph.DspNode::biquad(
            input="osc",
            mode=LowPass,
            cutoff_hz=2000.0,
            q=0.7,
          ),
        ),
        (
          "env",
          @graph.DspNode::adsr(
            attack=0.001,
            decay=0.002,
            sustain=0.5,
            release=0.004,
          ),
        ),
        (
          "amp",
          @graph.DspNode::envelope_gain(
            input="filter",
            envelope="env",
            amount=1.0,
          ),
        ),
        ("out", @graph.DspNode::output("amp")),
      ]),
    ),
    [
      @graph.ControlBinding::graph(
        key=0,
        node="osc",
        param=Frequency,
        unit=MidiToHz,
      ),
      @graph.ControlBinding::graph(key=1, node="filter", param=Cutoff),
      @graph.ControlBinding::gate(key=2, node="env"),
      @graph.ControlBinding::cell(
        key=3,
        name="level",
        least=0.0,
        greatest=1.0,
        initial=0.5,
      ),
      @graph.ControlBinding::cell(
        key=4,
        name="pan",
        least=-1.0,
        greatest=1.0,
        initial=0.0,
      ),
      @graph.ControlBinding::graph(key=4, node="filter", param=Q),
    ],
  )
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
  let restarted = @graph.Dsp::compile(template, ctx)
  let model = @graph.Dsp::compile(template, ctx)
  let cells = [template.cell("level").unwrap(), template.cell("pan").unwrap()]
  let out = AudioBuffer::filled(64)
  let expected = AudioBuffer::filled(64)
  // Both graphs get the same history, so they hold the same state.
  for _ in 0..<gen.next(6) {
    let key = gen.next(5)
    let value = restart_value(gen, key)
    ignore(restarted.set(key, value))
    ignore(model.set(key, value))
    restarted.process(ctx, out)
    model.process(ctx, expected)
  }
  let batch = @graph.ControlBatch(4)
  for _ in 0..<(1 + gen.next(4)) {
    let key = gen.next(5)
    batch.push(template.slot(key).unwrap(), restart_value(gen, key))
  }
  let refused = model.check_all(batch)
  match (restarted.restart(batch), refused) {
    (None, None) => {
      model.reset_runtime_state()
      guard model.set_all(batch) is None else { return false }
    }
    (Some(error), Some(wanted)) =>
      if error != wanted || restarted.last_rejection() != model.last_rejection() {
        return false
      }
    _ => return false
  }
  for cell in cells {
    guard restarted.cell(cell) == model.cell(cell) else { return false }
  }
  for _ in 0..<4 {
    restarted.process(ctx, out)
    model.process(ctx, expected)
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
  let graph = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("src", @graph.DspNode::constant(1.0)),
      ("out", @graph.DspNode::output("src")),
    ]),
  )
  let drawn = Array::makei(1 + gen.next(5), _ => {
    let (least, greatest, initial) = match gen.next(4) {
      0 | 1 => (-1.0, 1.0, 0.0)
      2 => [(-1.0, 1.0, 0.5), (0.0, 1.0, 0.0)][gen.next(2)]
      _ => (cell_value(gen), cell_value(gen), cell_value(gen))
    }
    (gen.next(3), ["a", "b"][gen.next(2)], least, greatest, initial)
  })
  let mut wanted : @graph.ControlBindingError? = None
  let firsts : Map[String, (Double, Double, Double)] = Map([])
  for index, entry in drawn {
    let (key, name, least, greatest, initial) = entry
    for earlier in 0..<index {
      if drawn[earlier].0 == key && drawn[earlier].1 == name {
        wanted = Some(DuplicateCellBinding(index, name))
        break
      }
    }
    if wanted is Some(_) {
      break
    }
    let range = (least, greatest, initial)
    if !(least <= initial && initial <= greatest) ||
      firsts.get(name).unwrap_or(range) != range {
      wanted = Some(InvalidCellRange(index, name))
      break
    }
    firsts[name] = range
  }
  let bindings = drawn.map(entry => {
    @graph.ControlBinding::cell(
      key=entry.0,
      name=entry.1,
      least=entry.2,
      greatest=entry.3,
      initial=entry.4,
    )
  })
  let template = @graph.BoundTemplate::of(graph, bindings) catch {
    error => return wanted == Some(error)
  }
  guard wanted is None && template.cell("c") is None else { return false }
  let dsp = @graph.Dsp::compile(template, ctx)
  let cells = []
  for name, range in firsts {
    guard template.cell(name) is Some(cell) &&
      !cells.contains(cell) &&
      dsp.cell(cell) == range.2 else {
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
  @graph.BoundTemplate[Int32],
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
    @graph.ControlBinding::graph(
      key=0,
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
    @graph.ControlBinding::graph(key=1, node="filter", param=Cutoff),
    @graph.ControlBinding::gate(key=2, node="env"),
  ]
  for entry in keyed {
    bindings.push(
      match entry.1 {
        CellAt(index) => {
          let (name, least, greatest, initial) = specs[index]
          @graph.ControlBinding::cell(
            key=entry.0,
            name~,
            least~,
            greatest~,
            initial~,
          )
        }
        FilterQ => @graph.ControlBinding::graph(key=5, node="filter", param=Q)
      },
    )
  }
  (@graph.BoundTemplate::of(restart_template().graph(), bindings), specs, keyed)
}

///|
/// Random keyed writes, cell writes, batches set, checked or restarted
/// from, and resets, against a model of the cells. A write is refused when
/// a target of its key refuses it, the first in binding order naming the
/// rejection: a cell outside its range, the Q not above 0. `set_cell` takes
/// a value inside the cell's range and names its first binding's key
/// otherwise. A batch is refused whole at its first refused write, which
/// `refused_entry` and the rejection's `entry` name. Each cell holds its
/// initial value after a reset or restart, and its last accepted value
/// otherwise.
fn cells_follow_model(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let (template, specs, keyed) = cell_model_case(gen)
  let dsp = @graph.Dsp::compile(template, ctx)
  let refs = specs.map(spec => template.cell(spec.0).unwrap())
  let model = specs.map(spec => spec.3)
  let refusal = (key : Int32, value : Double, entry : Int32?) => {
    let mut found : @graph.GraphRejection[Int32]? = None
    for target in keyed {
      guard target.0 == key && found is None else { continue }
      match target.1 {
        CellAt(index) => {
          let (name, least, greatest, _) = specs[index]
          if value < least || value > greatest {
            found = Some(InvalidCellValue(key, name, value, entry~))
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
  let batch = @graph.ControlBatch(4)
  for _ in 0..<(1 + gen.next(12)) {
    match gen.next(6) {
      0 => {
        let key = gen.next(7)
        let value = draw(key)
        let wanted = if bound.contains(key) {
          refusal(key, value, None)
        } else {
          Some(@graph.GraphRejection::UnknownKey(key, entry=None))
        }
        let result = dsp.set(key, value)
        guard (result is None) == (wanted is None) else { return false }
        if wanted is None {
          apply(key, value)
        } else {
          guard dsp.last_rejection() == wanted && dsp.refused_entry() == -1 else {
            return false
          }
        }
      }
      1 => {
        let index = gen.next(specs.length())
        let (name, least, greatest, _) = specs[index]
        let value = gen.between(-3.0, 3.0)
        let result = dsp.set_cell(refs[index], value)
        if value < least || value > greatest {
          let key = keyed
            .iter()
            .find_first(target => target.1 is CellAt(cell) && cell == index)
            .unwrap().0
          guard result is Some(InvalidCellValue) &&
            dsp.last_rejection() ==
            Some(InvalidCellValue(key, name, value, entry=None)) &&
            dsp.refused_entry() == -1 else {
            return false
          }
        } else {
          guard result is None else { return false }
          model[index] = value
        }
      }
      2 | 3 | 4 as op => {
        batch.clear()
        let writes = Array::makei(1 + gen.next(4), _ => {
          let key = bound[gen.next(bound.length())]
          (key, draw(key))
        })
        let mut wanted : (Int32, @graph.GraphRejection[Int32])? = None
        for index, write in writes {
          batch.push(template.slot(write.0).unwrap(), write.1)
          if wanted is None &&
            refusal(write.0, write.1, Some(index)) is Some(rejection) {
            wanted = Some((index, rejection))
          }
        }
        let result = match op {
          2 => dsp.set_all(batch)
          3 => dsp.check_all(batch)
          _ => dsp.restart(batch)
        }
        match wanted {
          Some((index, rejection)) => {
            guard result is Some(_) &&
              dsp.last_rejection() == Some(rejection) &&
              dsp.refused_entry() == index else {
              return false
            }
          }
          None => {
            guard result is None else { return false }
            if op == 4 {
              for index, spec in specs {
                model[index] = spec.3
              }
            }
            if op != 3 {
              for write in writes {
                apply(write.0, write.1)
              }
            }
          }
        }
      }
      _ => {
        dsp.reset_runtime_state()
        for index, spec in specs {
          model[index] = spec.3
        }
      }
    }
    for index, cell in refs {
      guard dsp.cell(cell) == model[index] else { return false }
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
