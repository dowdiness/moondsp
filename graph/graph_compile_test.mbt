///|
/// A document whose nodes read names drawn from its own and one absent
/// name: `of` accepts it exactly when every input names an entry, and
/// otherwise names the first entry reading an absent name, and that name.
fn unknown_input_names_reader(seed : Int32) -> Bool {
  let gen = ChannelsGen(seed)
  let names = Array::makei(1 + gen.next(6), i => "n\{i}")
  let candidates = names.copy()
  candidates.push("ghost")
  let entries = names.map(name => {
    (name, edit_node(gen, candidates, outputs=true, stereo=true))
  })
  let mut wanted = None
  for entry in entries {
    if entry.1.inputs().iter().find_first(input => !names.contains(input))
      is Some(input) {
      wanted = Some((entry.0, input))
      break
    }
  }
  try @graph.GraphDocument::of(edit_entries(entries)) catch {
    UnknownInput(reader, input) => wanted == Some((reader, input))
    _ => false
  } noraise {
    _ => wanted is None
  }
}

///|
test "prop: an input naming no entry is rejected naming the node reading it" {
  @qc.quick_check_fn(unknown_input_names_reader, max_success=500)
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
  let compiled = try @graph.AudioPatch::compile(bound, ctx) catch {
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
