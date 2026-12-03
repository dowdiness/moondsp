///|
test "GraphDocument::of rejects a missing input reference" {
  let mut missing = ""
  try
    ignore(
      @graph.GraphDocument::of([
        ("unused", @graph.DspNode::constant(QUARTER_SAMPLE)),
        ("amp", @graph.DspNode::gain("missing", HALF_GAIN)),
      ]),
    )
  catch {
    @graph.GraphDocumentError::MissingNodeId(name) => missing = name
    _ => ()
  } noraise {
    _ => ()
  }
  @debug.assert_eq(missing, "missing")
}

///|
/// A chain with a random number of output nodes compiles only with exactly
/// one; with none it is missing its output, with more it has several.
fn output_count_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let source = if gen.next(2) == 0 {
    @graph.DspNode::oscillator(Saw, 220.0)
  } else {
    @graph.DspNode::constant(0.5)
  }
  let entries = [("src", source)]
  let mut previous = "src"
  for index in 0..<gen.next(4) {
    let name = "n\{index}"
    entries.push((name, channels_stage(gen, previous)))
    previous = name
  }
  let outputs = gen.next(4)
  for index in 0..<outputs {
    let read = entries[gen.next(entries.length() - index)].0
    entries.push(("out\{index}", @graph.DspNode::output(read)))
  }
  let bound = unbound(
    @graph.AnalyzedGraph::analyze(@graph.GraphDocument::of(entries)),
  )
  let ctx = channels_context()
  let compiled = try @graph.Dsp::compile(bound, ctx) catch {
    error => Err(error)
  } noraise {
    _ => Ok(())
  }
  match compiled {
    Ok(_) => outputs == 1
    Err(MissingOutput) => outputs == 0
    Err(MultipleOutputs) => outputs > 1
    Err(_) => false
  }
}

///|
test "prop: a graph compiles only with exactly one output node" {
  @qc.quick_check_fn(
    seed => output_count_holds(seed) catch { _ => false },
    max_success=200,
  )
}
