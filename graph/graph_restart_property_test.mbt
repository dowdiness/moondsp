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
test "restart and reset give cells their initial values; set_cell checks the range" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let template = restart_template()
  let graph = @graph.Dsp::compile(template, ctx)
  let level = template.cell("level").unwrap()
  assert_eq(template.cell("missing"), None)
  assert_eq(graph.cell(level), 0.5)
  assert_true(graph.set_cell(level, 0.25) is None)
  assert_eq(graph.cell(level), 0.25)
  assert_true(graph.set_cell(level, 1.5) is Some(InvalidCellValue))
  assert_eq(
    graph.last_rejection(),
    Some(InvalidCellValue(3, "level", 1.5, entry=None)),
  )
  assert_eq(graph.cell(level), 0.25)
  let batch = @graph.ControlBatch(2)
  batch.push(template.slot(0).unwrap(), 60.0)
  batch.push(template.slot(3).unwrap(), 2.0)
  // A refused batch names its entry, and changes no cell.
  assert_true(graph.restart(batch) is Some(InvalidCellValue))
  assert_eq(
    graph.last_rejection(),
    Some(InvalidCellValue(3, "level", 2.0, entry=Some(1))),
  )
  assert_eq(graph.refused_entry(), 1)
  assert_eq(graph.cell(level), 0.25)
  batch.clear()
  batch.push(template.slot(0).unwrap(), 60.0)
  assert_true(graph.restart(batch) is None)
  assert_eq(graph.cell(level), 0.5)
  assert_true(graph.set(3, 0.75) is None)
  graph.reset_runtime_state()
  assert_eq(graph.cell(level), 0.5)
}

///|
test "a template rejects a cell bound twice by one key and an invalid range" {
  let graph = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("src", @graph.DspNode::constant(1.0)),
      ("out", @graph.DspNode::output("src")),
    ]),
  )
  let cell = (key : Int32, least : Double, greatest : Double, initial : Double) => {
    @graph.ControlBinding::cell(key~, name="c", least~, greatest~, initial~)
  }
  let rejection = (bindings : Array[@graph.ControlBinding[Int32]]) => {
    try @graph.BoundTemplate::of(graph, bindings) catch {
      error => Some(error)
    } noraise {
      _ => None
    }
  }
  assert_eq(
    rejection([cell(0, 0.0, 1.0, 0.0), cell(0, 0.0, 1.0, 0.0)]),
    Some(DuplicateCellBinding(1, "c")),
  )
  // Two keys may bind one cell, with the one range.
  assert_eq(rejection([cell(0, 0.0, 1.0, 0.0), cell(1, 0.0, 1.0, 0.0)]), None)
  assert_eq(
    rejection([cell(0, 0.0, 1.0, 0.0), cell(1, 0.0, 2.0, 0.0)]),
    Some(InvalidCellRange(1, "c")),
  )
  assert_eq(rejection([cell(0, 1.0, 0.0, 0.5)]), Some(InvalidCellRange(0, "c")))
  assert_eq(rejection([cell(0, 0.0, 1.0, 2.0)]), Some(InvalidCellRange(0, "c")))
  assert_eq(
    rejection([cell(0, 0.0 / 0.0, 1.0, 0.5)]),
    Some(InvalidCellRange(0, "c")),
  )
}
